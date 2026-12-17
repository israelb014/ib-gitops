#!/usr/bin/env bash
# Inject a test alert with amtool and assert it reaches Alertmanager and is routed
# to the ntfy bridge (which runs in DRY_RUN mode in CI).
set -euo pipefail
NS=monitoring
POD=alertmanager-kps-alertmanager-0
NAME="E2ETestAlert"

kubectl -n $NS exec "$POD" -c alertmanager -- amtool alert add "$NAME" \
  severity=info namespace=ib-status-dev \
  --annotation=summary="ib-gitops e2e test alert" \
  --alertmanager.url=http://127.0.0.1:9093
echo "injected $NAME"

kubectl -n $NS exec "$POD" -c alertmanager -- amtool alert query alertname="$NAME" \
  --alertmanager.url=http://127.0.0.1:9093 | tee /tmp/amtool.txt
grep -q "$NAME" /tmp/amtool.txt || { echo "alert not found in Alertmanager" >&2; exit 1; }

for _ in $(seq 1 18); do
  logs=$(kubectl -n $NS logs deploy/ntfy-bridge --since=10m || true)
  if grep -q "$NAME" <<<"$logs"; then
    grep "$NAME" <<<"$logs" | tail -3
    echo "alert routed Alertmanager -> ntfy bridge"
    exit 0
  fi
  sleep 10
done
echo "bridge never received $NAME" >&2
kubectl -n $NS logs deploy/ntfy-bridge --tail=50 >&2 || true
exit 1
