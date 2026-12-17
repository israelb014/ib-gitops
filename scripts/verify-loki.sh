#!/usr/bin/env bash
# Assert that Loki has received ib-status api logs for both environments.
set -euo pipefail
PORT=13100
kubectl -n logging port-forward svc/loki "$PORT:3100" >/tmp/pf-loki.log 2>&1 &
pf=$!
trap 'kill $pf 2>/dev/null || true' EXIT
sleep 3
for ns in ib-status-dev ib-status-prod; do
  ok=0
  for _ in $(seq 1 24); do
    resp=$(curl -fsS -G "http://127.0.0.1:$PORT/loki/api/v1/query_range" \
      --data-urlencode "query={namespace=\"$ns\", container=\"api\"}" \
      --data-urlencode "limit=5" --data-urlencode "since=1h" || echo '{}')
    n=$(python3 -c 'import json,sys; d=json.loads(sys.argv[1] or "{}"); print(sum(len(s["values"]) for s in d.get("data",{}).get("result",[])))' "$resp")
    if [[ "$n" -gt 0 ]]; then
      echo "Loki has $n+ api log lines for $ns, e.g.:"
      python3 -c 'import json,sys; d=json.loads(sys.argv[1]); print("  " + d["data"]["result"][0]["values"][0][1][:200])' "$resp"
      ok=1; break
    fi
    sleep 10
  done
  [[ $ok == 1 ]] || { echo "no api logs in Loki for $ns" >&2; exit 1; }
done
