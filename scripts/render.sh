#!/usr/bin/env bash
# Render everything Argo CD would apply into rendered/<name>.yaml for kubeconform.
#   IB_STATUS_DIR: checkout of israelb014/ib-status at the pinned tag (default ./ib-status)
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
IBS="${IB_STATUS_DIR:-$ROOT/ib-status}"
OUT="$ROOT/rendered"
rm -rf "$OUT" && mkdir -p "$OUT"

helm dependency build "$IBS/deploy/helm/ib-status" >/dev/null
for env in dev prod; do
  ns="ib-status-$env"
  helm template ib-status "$IBS/deploy/helm/ib-status" -n "$ns" -f "$ROOT/envs/$env/values.yaml" > "$OUT/ib-status-$env.yaml"
  helm template ib-status oci://registry-1.docker.io/bitnamicharts/postgresql --version 15.5.38 \
    -n "$ns" -f "$ROOT/envs/$env/postgresql-values.yaml" > "$OUT/postgresql-$env.yaml"
  kustomize build "$ROOT/envs/$env" > "$OUT/overlay-$env.yaml"
done
kustomize build "$ROOT/policies" > "$OUT/policies.yaml"
kustomize build "$ROOT/platform/manifests" > "$OUT/platform.yaml"
cat "$ROOT"/argocd/root.yaml "$ROOT"/argocd/apps/*.yaml | sed 's/^apiVersion: argoproj/---\napiVersion: argoproj/' > "$OUT/argocd-apps.yaml"
ls -1 "$OUT"
