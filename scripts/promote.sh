#!/usr/bin/env bash
# Promote an ib-status release to an environment by bumping the pinned chart tag.
#   scripts/promote.sh v1.1.0          # prod (default)
#   scripts/promote.sh v1.1.0 dev
# Only edits the file; the promote workflow commits it on a branch and opens a PR.
set -euo pipefail

usage() { echo "usage: $0 <tag vX.Y.Z> [dev|prod]" >&2; exit 2; }

TAG="${1:-}"
ENV="${2:-prod}"
REPO_URL="${IB_STATUS_REPO:-https://github.com/israelb014/ib-status.git}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

[[ -n "$TAG" ]] || usage
[[ "$TAG" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "error: tag must look like v1.2.3, got '$TAG'" >&2; exit 2; }
case "$ENV" in
  dev) FILE="$ROOT/argocd/apps/11-ib-status-dev.yaml" ;;
  prod) FILE="$ROOT/argocd/apps/21-ib-status-prod.yaml" ;;
  *) usage ;;
esac

if [[ "${SKIP_REMOTE_CHECK:-false}" != "true" ]]; then
  if ! git ls-remote --exit-code --tags "$REPO_URL" "refs/tags/$TAG" >/dev/null; then
    echo "error: tag $TAG does not exist in $REPO_URL" >&2
    exit 1
  fi
fi

current=$(sed -n 's/^ *targetRevision: \(v[^ ]*\) # ib-status-version$/\1/p' "$FILE")
[[ -n "$current" ]] || { echo "error: no '# ib-status-version' marker in $FILE" >&2; exit 1; }

if [[ "$current" == "$TAG" ]]; then
  echo "$ENV is already on $TAG - nothing to do"
  exit 0
fi

sed -i "s/^\( *targetRevision: \)v[^ ]* # ib-status-version$/\1${TAG} # ib-status-version/" "$FILE"
echo "promoted $ENV: $current -> $TAG ($FILE)"
