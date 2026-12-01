
# Kaonashi API

Run API commands from this directory.

## Off-chain benchmarks

Run the standalone Merkle suite:

```sh
cargo bench --bench merkle
```

Run the combined off-chain suite or filter it to one benchmark group:

```sh
cargo bench --bench offchain
cargo bench --bench offchain -- merkle
cargo bench --bench offchain -- groth16
```

The Groth16 suite supports batch sizes `2, 10, 25, 50, 75, 100, 150`.
To run one Groth16 batch size in its own benchmark process, set
`KAONASHI_BENCH_BATCH`. For example:

```sh
KAONASHI_BENCH_BATCH=150 cargo bench --bench offchain -- groth16
```

To run each supported size in a separate process:

```sh
for size in 2 10 25 50 75 100 150; do
  KAONASHI_BENCH_BATCH="$size" cargo bench --bench offchain -- groth16
done
```

Without `KAONASHI_BENCH_BATCH`, the Groth16 benchmark runs every supported
size in sequence. The variable limits Groth16 setup to the selected size;
Criterion filters select which benchmark group is measured. Each command above
starts a separate benchmark process, so the operating system can reclaim its
memory when that process exits. Batch 150 may still require substantial memory
on its own.

The proving key is loaded and a verification proof is prepared outside the
timed measurement. Trusted setup is not benchmarked. Results are saved under
`target/criterion/`.

To generate any missing proving keys before benchmarking, run:

```sh
python3 benchmark_groth16.py
```

## API batch size

Set `KAONASHI_BATCH_SIZE` when running the API, for example:

```sh
KAONASHI_BATCH_SIZE=2 cargo run --bin main
```
