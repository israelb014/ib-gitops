#!/usr/bin/env bash
# Wait until every Argo CD Application is Synced and Healthy.
set -euo pipefail
TIMEOUT="${1:-1500}"
start=$(date +%s)
while true; do
  status=$(kubectl -n argocd get applications.argoproj.io \
    -o jsonpath='{range .items[*]}{.metadata.name}{" "}{.status.sync.status}{" "}{.status.health.status}{"\n"}{end}' 2>/dev/null || true)
  total=$(grep -c . <<<"$status" || true)
  ready=$(grep -c " Synced Healthy$" <<<"$status" || true)
  echo "[$(( $(date +%s) - start ))s] $ready/$total applications Synced+Healthy"
  if [[ "$total" -ge 13 && "$ready" -eq "$total" ]]; then
    echo "$status" | column -t
    exit 0
  fi
  if (( $(date +%s) - start > TIMEOUT )); then
    echo "$status" | column -t
    echo "timed out waiting for applications" >&2
    exit 1
  fi
  sleep 20
done
