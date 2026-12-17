#!/usr/bin/env bash
# Generate random DB passwords and seal them against the cluster's Sealed Secrets
# controller, writing envs/<env>/db-secret.sealed.yaml and adding it to the overlay.
# The plaintext only ever exists in this process's memory.
#   scripts/seal-secrets.sh dev prod
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONTROLLER_NS="${SEALED_SECRETS_NAMESPACE:-kube-system}"
CONTROLLER_NAME="${SEALED_SECRETS_CONTROLLER:-sealed-secrets-controller}"
[[ $# -gt 0 ]] || set -- dev prod

cert=$(mktemp)
trap 'rm -f "$cert"' EXIT
kubeseal --controller-namespace "$CONTROLLER_NS" --controller-name "$CONTROLLER_NAME" --fetch-cert > "$cert"

for env in "$@"; do
  ns="ib-status-$env"
  out="$ROOT/envs/$env/db-secret.sealed.yaml"
  app_pw=$(openssl rand -hex 24)
  admin_pw=$(openssl rand -hex 24)
  kubectl create secret generic ib-status-db --namespace "$ns" --dry-run=client -o yaml \
    --from-literal=password="$app_pw" --from-literal=postgres-password="$admin_pw" \
    | kubeseal --cert "$cert" --format yaml --scope strict > "$out"
  unset app_pw admin_pw
  (cd "$ROOT/envs/$env" && kustomize edit add resource db-secret.sealed.yaml)
  echo "sealed $ns/ib-status-db -> ${out#"$ROOT"/}"
done
