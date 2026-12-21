#!/usr/bin/env bash
# Executes the existing tested-syntax benchmark driver and exports ONLY run logs/CSVs.
# Runtime results and all private keys live on the named result volume.
set -u -o pipefail
mkdir -p /results/exports /results/runs

bash /source/docker/run_all.sh
rc=$?

now="$(date -u +%Y%m%dT%H%M%SZ)"
name="RESULTADOS_KAONASHI_${now}.tar.gz"
latest=''
if [[ -f /results/latest-run.txt ]]; then
  latest="$(cat /results/latest-run.txt)"
fi
case "$latest" in
  /results/runs/*)
    run_id="${latest##*/}"
    if [[ -d "/results/runs/$run_id" && "$run_id" != *'..'* && "$run_id" != *'/'* ]]; then
      if tar -czf "/results/exports/$name.tmp" -C /results/runs "$run_id"; then
        mv "/results/exports/$name.tmp" "/results/exports/$name"
        (cd /results/exports && sha256sum "$name" > "$name.sha256")
        echo "[PORTAINER] Resultado exportado: $name"
      else
        rm -f "/results/exports/$name.tmp"
        echo "[PORTAINER] AVISO: falha a compactar resultados; veja /results/runs/$run_id"
      fi
    fi
    ;;
esac
printf 'Exit code do benchmark: %s\nData UTC: %s\n' "$rc" "$now" > "/results/exports/ULTIMO_ESTADO.txt"
echo "[PORTAINER] Resultado final da execução: $rc"
echo '[PORTAINER] Descarregue o arquivo pelo serviço kaonashi-resultados (com palavra-passe).'
exit "$rc"
