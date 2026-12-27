#!/usr/bin/env bash
# Automated, isolated Kaonashi benchmarks: Groth16/Merkle off-chain + Solana on-chain.
# Intentionally operates on /workspace, never edits the Git checkout at /source.
set -Eeuo pipefail

ROOT=/workspace
SRC=/source
API="$ROOT/kaonashi-api"
CONTRACT="$ROOT/kaonashi-smart-contract"
KEY_DIR=/results/keys
PK_DIR=/results/proving-keys
VK_DIR=/results/verifying-keys
MANIFEST_DIR=/results/key-manifests
SOLANA_HOME=/root/.config/solana
PAYER="$SOLANA_HOME/id.json"
PROGRAM_KEY="$KEY_DIR/projeto_kaonashi-keypair.json"
PROGRAM_DEPLOY_KEY="$CONTRACT/target/deploy/projeto_kaonashi-keypair.json"
RPC=http://127.0.0.1:8899
API_URL=http://127.0.0.1:3000
RUN_ID="$(date -u +%Y%m%dT%H%M%SZ)-$$"
RUN_DIR="/results/runs/$RUN_ID"
LOG_DIR="$RUN_DIR/logs"
API_PID=''
VALIDATOR_PID=''
ERRORS=0

mkdir -p "$RUN_DIR" "$LOG_DIR" "$KEY_DIR" "$PK_DIR" "$VK_DIR" "$MANIFEST_DIR" \
  /results/criterion /results/benchmarks /results/wallets "$SOLANA_HOME"
printf 'step\tstatus\texit_code\n' > "$RUN_DIR/status.tsv"
chmod 700 "$KEY_DIR" "$SOLANA_HOME" /results/wallets
printf '%s\n' "$RUN_DIR" > /results/latest-run.txt

cleanup() {
  set +e
  if [[ -n "$API_PID" ]]; then kill "$API_PID" 2>/dev/null; wait "$API_PID" 2>/dev/null; API_PID=''; fi
  if [[ -n "$VALIDATOR_PID" ]]; then kill "$VALIDATOR_PID" 2>/dev/null; wait "$VALIDATOR_PID" 2>/dev/null; VALIDATOR_PID=''; fi
  set -e
}
trap cleanup EXIT INT TERM

say() { echo "[$(date -u +%H:%M:%S)] $*"; }
logrun() {
  local name="$1"; shift
  say "START: $name"
  set +e
  "$@" 2>&1 | tee "$LOG_DIR/${name}.log"
  local rc="${PIPESTATUS[0]}"
  set -e
  if [[ "$rc" -eq 0 ]]; then
    printf '%s\t%s\t%s\n' "$name" OK 0 >> "$RUN_DIR/status.tsv"
    say "OK: $name"
    return 0
  fi
  printf '%s\t%s\t%s\n' "$name" FAILED "$rc" >> "$RUN_DIR/status.tsv"
  say "FAILED: $name (exit $rc); see $LOG_DIR/${name}.log"
  return "$rc"
}
optional_step() {
  local name="$1"; shift
  if ! logrun "$name" "$@"; then
    ERRORS=$((ERRORS + 1))
    if [[ "${CONTINUE_ON_ERROR:-1}" != 1 ]]; then
      say "Stopping because CONTINUE_ON_ERROR=0"
      exit 1
    fi
  fi
}
require_size() {
  case "$1" in 2|10|25|50|75|100|150) ;; *) echo "Unsupported batch size: $1" >&2; exit 2 ;; esac
}
number_list() {
  local list="$1"; local size
  for size in $list; do require_size "$size"; echo "$size"; done
}

# Abort before changing anything when the wrong branch is checked out.
[[ -f "$SRC/kaonashi-api/src/bin/generate_groth16_setup.rs" ]] || {
  echo 'Missing Groth16 setup generator. Checkout branch groth16-and-benchmarks.' >&2; exit 2;
}
[[ -f "$SRC/kaonashi-api/benches/offchain.rs" && -f "$SRC/kaonashi-smart-contract/programs/projeto-kaonashi/src/rollups.rs" ]] || {
  echo 'Missing Groth16 benchmarks/on-chain rollup code in source checkout.' >&2; exit 2;
}
[[ -f "$SRC/docker/patch_runtime.py" ]] || { echo 'Missing Docker scripts at repository root' >&2; exit 2; }

# Verify declared sets before spending time building cryptographic dependencies.
OFFCHAIN_SIZES="${OFFCHAIN_SIZES:-2 10 25 50 75 100 150}"
ONCHAIN_SIZES="${ONCHAIN_SIZES:-10 50 100 150}"
for size in $OFFCHAIN_SIZES $ONCHAIN_SIZES; do require_size "$size"; done
mapfile -t OFFCHAIN_ARRAY < <(number_list "$OFFCHAIN_SIZES")
mapfile -t ONCHAIN_ARRAY < <(number_list "$ONCHAIN_SIZES")
for size in "${ONCHAIN_ARRAY[@]}"; do
  case "$size" in 10|50|100) ;; 150)
    [[ "${ENABLE_ONCHAIN_150:-1}" == 1 ]] || { echo 'Set ENABLE_ONCHAIN_150=1 for experimental on-chain 150' >&2; exit 2; }
    ;; *) echo "On-chain script supports 10, 50, 100, or experimental 150, not $size" >&2; exit 2 ;; esac
done
if [[ "${RUN_OFFCHAIN:-1}" != 1 && "${RUN_ONCHAIN:-1}" != 1 && "${RUN_MERKLE:-1}" != 1 ]]; then
  echo 'Nothing selected: set RUN_OFFCHAIN, RUN_ONCHAIN, or RUN_MERKLE to 1' >&2; exit 2
fi

say "Run ID: $RUN_ID"
say "This run writes generated keys/results only to docker-results/ and a Docker work volume."
say 'Source checkout at /source is read-only.'
command -v anchor; command -v solana-test-validator; command -v rustc
anchor --version | tee "$RUN_DIR/anchor_version.txt"
solana --version | tee "$RUN_DIR/solana_version.txt"
rustc --version | tee "$RUN_DIR/rust_version.txt"

# Workspace is persistent for expensive Cargo caches, but refreshed from the Git checkout.
# Never copy host secrets, ledgers or generated proving keys into the build workspace.
say 'Synchronizing source checkout to the isolated work volume'
rsync -a --delete \
  --exclude='/.git/' \
  --exclude='/docker-results/' \
  --exclude='**/target/' \
  --exclude='**/test-ledger/' \
  --exclude='**/test-wallets/' \
  --exclude='**/.env' \
  --exclude='**/.env.*' \
  --exclude='**/id.json' \
  --exclude='**/*-keypair.json' \
  --exclude='**/*_secret32.json' \
  --exclude='**/*_keypair64.json' \
  --exclude='**/*.pem' \
  --exclude='**/*.key' \
  --exclude='/kaonashi-api/data/groth16/' \
  --exclude='/kaonashi-api/data/benchmarks/' \
  "$SRC/" "$ROOT/"

# Persistent files appear at precisely the working paths hard-coded by the project.
mkdir -p "$API/data" "$API/target"
rm -rf "$API/data/groth16" "$API/data/benchmarks" "$API/test-wallets" "$API/target/criterion"
ln -s "$PK_DIR" "$API/data/groth16"
ln -s /results/benchmarks "$API/data/benchmarks"
ln -s /results/wallets "$API/test-wallets"
ln -s /results/criterion "$API/target/criterion"

# VK Rust modules must survive copying the repository on a subsequent Docker run.
vk_in_contract() {
  case "$1" in
    2) echo "$CONTRACT/programs/projeto-kaonashi/src/groth16_verifying_key_2.rs" ;;
    10) echo "$CONTRACT/programs/projeto-kaonashi/src/groth16_verifying_key.rs" ;;
    *) echo "$CONTRACT/programs/projeto-kaonashi/src/groth16_verifying_key_${1}.rs" ;;
  esac
}
for size in 2 10 25 50 75 100 150; do
  [[ ! -s "$VK_DIR/batch_${size}.rs" ]] || cp "$VK_DIR/batch_${size}.rs" "$(vk_in_contract "$size")"
done

# Isolated test wallets and a deploy keypair are generated exactly once, reused thereafter.
if [[ ! -s "$PAYER" ]]; then
  solana-keygen new --no-bip39-passphrase --outfile "$PAYER" --force >/dev/null
  chmod 600 "$PAYER"
  say 'Generated a new disposable chairperson/payer keypair (private key not printed).'
fi
if [[ ! -s "$PROGRAM_KEY" ]]; then
  solana-keygen new --no-bip39-passphrase --outfile "$PROGRAM_KEY" --force >/dev/null
  chmod 600 "$PROGRAM_KEY"
  say 'Generated and persisted the program-deployment keypair.'
fi
mkdir -p "$(dirname "$PROGRAM_DEPLOY_KEY")"
cp "$PROGRAM_KEY" "$PROGRAM_DEPLOY_KEY"
chmod 600 "$PROGRAM_DEPLOY_KEY"
PROGRAM_ID="$(solana-keygen pubkey "$PROGRAM_KEY")"
PAYER_ADDRESS="$(solana-keygen pubkey "$PAYER")"
printf '%s\n' "$PROGRAM_ID" > "$RUN_DIR/program_id.txt"
printf '%s\n' "$PAYER_ADDRESS" > "$RUN_DIR/payer_address.txt"
# Only patch the Program ID before compiling the setup generator. Adding the
# batch-150 module now would fail because its VK source does not exist yet.
python3 "$ROOT/docker/patch_runtime.py" "$PROGRAM_ID" 0
say "Program ID (generated deployment keypair): $PROGRAM_ID"
say "Localnet payer: $PAYER_ADDRESS"
solana config set --url "$RPC" --keypair "$PAYER" >/dev/null

pk_file() { echo "$PK_DIR/batch${1}_proving_key.bin"; }
manifest_file() { echo "$MANIFEST_DIR/batch_${1}.sha256"; }
check_keys() {
  local size="$1"; local pk vk_store vk_build manifest
  pk="$(pk_file "$size")"; vk_store="$VK_DIR/batch_${size}.rs"; vk_build="$(vk_in_contract "$size")"; manifest="$(manifest_file "$size")"
  [[ -s "$pk" && -s "$vk_store" && -s "$manifest" ]] || { echo "Missing PK/VK/manifest for batch $size" >&2; return 4; }
  sha256sum --status -c "$manifest" || { echo "PK/VK SHA256 mismatch for batch $size; refusing to deploy" >&2; return 5; }
  cmp -s "$vk_build" "$vk_store" || { echo "Build VK differs from manifest VK for batch $size" >&2; return 6; }
}
make_keys() {
  local size="$1"; local pk vk_store vk_build manifest
  pk="$(pk_file "$size")"; vk_store="$VK_DIR/batch_${size}.rs"; vk_build="$(vk_in_contract "$size")"; manifest="$(manifest_file "$size")"
  if [[ -s "$manifest" ]]; then
    say "Reusing protected PK/VK pair for batch $size"
    check_keys "$size"
    return
  fi
  if [[ -e "$pk" || -e "$vk_store" || -e "$manifest" ]]; then
    # No completed manifest exists: quarantine interrupted setup output and
    # regenerate both keys from the same new setup, never reusing one alone.
    local quarantine="/results/quarantine/incomplete_${size}_${RUN_ID}"
    mkdir -p "$quarantine"
    [[ ! -e "$pk" ]] || mv "$pk" "$quarantine/" || return $?
    [[ ! -e "$vk_store" ]] || mv "$vk_store" "$quarantine/" || return $?
    [[ ! -e "$manifest" ]] || mv "$manifest" "$quarantine/" || return $?
    say "Quarantined partial setup for batch $size in $quarantine"
  fi
  say "Generating linked PK + VK for batch $size (can require substantial RAM)."
  (cd "$API" && cargo run --locked --release --bin generate_groth16_setup -- "$size") || return $?
  [[ -s "$pk" && -s "$vk_build" ]] || { echo "Generator failed to write both keys for batch $size" >&2; return 8; }
  cp "$vk_build" "$vk_store" || return $?
  (cd / && sha256sum "$pk" "$vk_store" \
    "$API/src/groth16.rs" "$API/src/bin/generate_groth16_setup.rs" \
    "$API/src/zk_merkle.rs" "$API/Cargo.lock") > "${manifest}.tmp" || return $?
  mv "${manifest}.tmp" "$manifest" || return $?
  check_keys "$size"
}

# Generate each unique supported size once, then verify every pair before SBF build.
mapfile -t SETUP_SIZES < <(printf '%s\n' "${OFFCHAIN_ARRAY[@]}" "${ONCHAIN_ARRAY[@]}" | sed '/^$/d' | sort -n -u)
if [[ "${RUN_OFFCHAIN:-1}" != 1 ]]; then
  SETUP_SIZES=("${ONCHAIN_ARRAY[@]}")
fi
if [[ "${RUN_ONCHAIN:-1}" != 1 ]]; then
  SETUP_SIZES=("${OFFCHAIN_ARRAY[@]}")
fi
if [[ "${RUN_ONCHAIN:-1}" != 1 && "${RUN_OFFCHAIN:-1}" != 1 ]]; then
  SETUP_SIZES=()
fi
READY_SIZES=()
is_ready() {
  local target="$1" ready
  for ready in "${READY_SIZES[@]}"; do [[ "$ready" != "$target" ]] || return 0; done
  return 1
}
skip_step() {
  printf '%s\tSKIPPED\t-\n' "$1" >> "$RUN_DIR/status.tsv"
  say "SKIPPED $1: the corresponding trusted setup did not complete"
}
if (( ${#SETUP_SIZES[@]} > 0 )); then
  for size in "${SETUP_SIZES[@]}"; do
    if logrun "setup_${size}" make_keys "$size"; then
      READY_SIZES+=("$size")
    else
      ERRORS=$((ERRORS + 1))
      if [[ "${CONTINUE_ON_ERROR:-1}" != 1 ]]; then exit 1; fi
    fi
  done
fi

# Run off-chain benchmarks first so memory exhaustion at batch 150 or SBF build
# never discards measurements from earlier completed batches.
if [[ "${RUN_MERKLE:-1}" == 1 ]]; then
  optional_step 'merkle_standalone' bash -c 'cd /workspace/kaonashi-api && cargo bench --locked --bench merkle'
  optional_step 'merkle_combined' bash -c 'cd /workspace/kaonashi-api && cargo bench --locked --bench offchain -- merkle'
fi

if [[ "${RUN_OFFCHAIN:-1}" == 1 ]]; then
  for size in "${OFFCHAIN_ARRAY[@]}"; do
    if ! is_ready "$size"; then skip_step "groth16_offchain_${size}"; continue; fi
    check_keys "$size" || exit 1
    optional_step "groth16_offchain_${size}" bash -c \
      'cd /workspace/kaonashi-api && KAONASHI_BENCH_BATCH="$1" cargo bench --locked --bench offchain -- groth16' \
      _ "$size"
  done
fi


# The on-chain program is compiled only after available matching PK/VK setups.
# Source/build cannot be updated independently of persisted keys.
READY_ONCHAIN=()
for size in "${ONCHAIN_ARRAY[@]}"; do
  [[ "${RUN_ONCHAIN:-1}" != 1 ]] && continue
  if is_ready "$size"; then READY_ONCHAIN+=("$size"); else skip_step "onchain_${size}"; fi
done
if [[ "${RUN_ONCHAIN:-1}" == 1 && ${#READY_ONCHAIN[@]} -gt 0 ]]; then
  if [[ " ${ONCHAIN_ARRAY[*]} " == *" 150 " ]] && is_ready 150; then
    python3 "$ROOT/docker/patch_runtime.py" "$PROGRAM_ID" 1
  fi
  logrun 'anchor_build' bash -c 'cd /workspace/kaonashi-smart-contract && anchor build' || exit 1
  [[ -s "$CONTRACT/target/deploy/projeto_kaonashi.so" ]] || { echo 'Anchor build completed but .so not found' >&2; exit 1; }
  for size in "${ONCHAIN_ARRAY[@]}"; do
    if is_ready "$size"; then check_keys "$size" || exit 1; fi
  done
  [[ "$(solana-keygen pubkey "$PROGRAM_DEPLOY_KEY")" == "$PROGRAM_ID" ]] || { echo 'Program keypair changed during build!' >&2; exit 1; }
  for f in "$CONTRACT/Anchor.toml" "$CONTRACT/programs/projeto-kaonashi/src/lib.rs" "$CONTRACT/zk-client/src/solana_client.rs"; do
    grep -Fq "$PROGRAM_ID" "$f" || { echo "Program ID mismatch: $f" >&2; exit 1; }
  done
  logrun 'api_release_bins' bash -c 'cd /workspace/kaonashi-api && cargo build --locked --release --bins' || exit 1
  logrun 'wallet_generator' bash -c 'cd /workspace/kaonashi-smart-contract && cargo build --locked --release -p zk-client --bin generate_test_wallets' || exit 1
fi


# Fresh CSV for this run; past CSVs are archived in docker-results/runs/.
rm -f /results/benchmarks/onchain.csv

wait_rpc() {
  local tries
  for ((tries=0; tries<180; tries++)); do
    if solana cluster-version --url "$RPC" >/dev/null 2>&1; then return 0; fi
    if [[ -n "$VALIDATOR_PID" ]] && ! kill -0 "$VALIDATOR_PID" 2>/dev/null; then
      echo 'Solana validator exited unexpectedly' >&2; return 1
    fi
    sleep 2
  done
  echo 'Solana local validator did not become ready' >&2; return 1
}
wait_api() {
  local tries
  for ((tries=0; tries<180; tries++)); do
    if curl --silent --fail --max-time 2 "$API_URL/api/is_running" >/dev/null; then return 0; fi
    if [[ -n "$API_PID" ]] && ! kill -0 "$API_PID" 2>/dev/null; then
      echo 'API exited unexpectedly' >&2; return 1
    fi
    sleep 2
  done
  echo 'Kaonashi API did not become ready' >&2; return 1
}
start_localnet() {
  local size="$1"
  if solana cluster-version --url "$RPC" >/dev/null 2>&1; then
    echo "Port 8899 already hosts a Solana RPC. Stop the other validator before this run." >&2
    return 3
  fi
  (cd "$CONTRACT" && exec solana-test-validator --reset --ledger /results/ledger --rpc-port 8899 --bind-address 127.0.0.1) \
    >"$LOG_DIR/validator_${size}.log" 2>&1 &
  VALIDATOR_PID=$!
  wait_rpc || return $?
  solana airdrop 30 "$PAYER_ADDRESS" --url "$RPC" || return $?
  (cd "$CONTRACT" && anchor deploy) || return $?
  solana program show "$PROGRAM_ID" --url "$RPC" || return $?
}
start_api() {
  local size="$1"
  if curl --silent --fail --max-time 2 "$API_URL/api/is_running" >/dev/null; then
    echo "Port 3000 already serves an API. Stop the other Kaonashi instance." >&2
    return 3
  fi
  (cd "$API" && exec env KAONASHI_BATCH_SIZE="$size" KAONASHI_ONCHAIN_BENCHMARK=1 \
    KAONASHI_ONCHAIN_REPETITIONS="${ONCHAIN_REPETITIONS:-1}" \
    CHAIRPERSON_PUBLIC_KEY="$PAYER_ADDRESS" ./target/release/main) \
    >"$LOG_DIR/api_${size}.log" 2>&1 &
  API_PID=$!
  wait_api
}
run_onchain_size() {
  local size="$1" rc=0
  cleanup
  # Each size must start with an independent, fresh chain and new API state.
  start_localnet "$size" || rc=$?
  if [[ "$rc" -eq 0 ]]; then start_api "$size" || rc=$?; fi
  if [[ "$rc" -eq 0 ]]; then
    (cd "$API" && KAONASHI_BATCH_SIZE="$size" \
        CHAIRPERSON_PUBLIC_KEY="$PAYER_ADDRESS" \
        CHAIRPERSON_SECRET_KEY="$CHAIRPERSON_SECRET_KEY" \
        ./target/release/submit_test_vote "${DECADE_ID:-2}") || rc=$?
  fi
  cleanup
  if [[ "$rc" -eq 0 ]]; then
    # API currently logs errors from metrics collection as warnings rather than
    # failing a blockchain transaction. Do not silently claim a benchmark result.
    python3 - "$size" /results/benchmarks/onchain.csv <<'PY' || rc=$?
import csv, pathlib, sys
size, path = int(sys.argv[1]), pathlib.Path(sys.argv[2])
if not path.is_file():
    sys.exit(f'No on-chain CSV generated for batch {size}')
with path.open(newline='') as f:
    rows = [r for r in csv.DictReader(f) if int(r['batch_size']) == size]
if not rows:
    sys.exit(f'No on-chain metric row for batch {size}')
print(f'Validated {len(rows)} on-chain metric row(s) for batch {size}')
PY
  fi
  return "$rc"
}
if [[ "${RUN_ONCHAIN:-1}" == 1 && ${#READY_ONCHAIN[@]} -gt 0 ]]; then
  MAX_WALLETS=0
  for size in "${READY_ONCHAIN[@]}"; do ((size>MAX_WALLETS)) && MAX_WALLETS="$size"; done
  if [[ ! -s /results/wallets/wallets.json ]] || \
     ! python3 - "$MAX_WALLETS" <<'PY'
import json, sys
from pathlib import Path
p = Path('/results/wallets/wallets.json')
try:
    wallets = json.loads(p.read_text())
    ok = len(wallets) >= int(sys.argv[1]) and all(
        Path('/workspace/kaonashi-api', w['keypair_64_file']).exists()
        for w in wallets[:int(sys.argv[1])]
    )
except (OSError, KeyError, ValueError, TypeError):
    ok = False
sys.exit(0 if ok else 1)
PY
  then
    say "Generating $MAX_WALLETS disposable voter wallets, stored outside Git."
    (cd "$API" && "$CONTRACT/target/release/generate_test_wallets" "$MAX_WALLETS")
  fi
  # Localnet secret stays in process memory; never print it or include it in a log.
  export CHAIRPERSON_SECRET_KEY
  CHAIRPERSON_SECRET_KEY="$(cd "$API" && ./target/release/keypair_to_base58)"
  [[ -n "$CHAIRPERSON_SECRET_KEY" ]] || { echo 'Empty chairperson key' >&2; exit 1; }
  for size in "${READY_ONCHAIN[@]}"; do
    check_keys "$size" || exit 1
    optional_step "onchain_${size}" run_onchain_size "$size"
  done
  unset CHAIRPERSON_SECRET_KEY
fi

# Generate safe CSV summaries and plots even if one of the larger sizes failed.
optional_step 'summarize' python3 "$ROOT/docker/summarize.py" "$RUN_DIR"
if [[ -f /results/benchmarks/onchain.csv ]]; then
  cp /results/benchmarks/onchain.csv "$RUN_DIR/onchain.csv"
fi
say "Run directory: $RUN_DIR"
say 'See status.tsv and logs for every attempted batch; never assume a failed batch succeeded.'
if (( ERRORS > 0 )); then
  say "Finished with $ERRORS failed step(s). Successful results were retained."
  exit 1
fi
say 'All selected steps completed successfully.'
