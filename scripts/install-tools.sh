#!/usr/bin/env bash
# Install pinned CLI tools into ~/.local/bin (CI and local use, no sudo).
set -euo pipefail
BIN="${HOME}/.local/bin"
mkdir -p "$BIN"
KUSTOMIZE_VERSION=5.8.0
KUBECONFORM_VERSION=0.8.0
KYVERNO_VERSION=1.20.0
KUBESEAL_VERSION=0.41.2
PROMETHEUS_VERSION=3.17.0
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
want() { [[ " ${TOOLS:-kustomize kubeconform kyverno kubeseal promtool} " == *" $1 "* ]] && ! command -v "$1" >/dev/null; }

if want kustomize; then
  curl -fsSL "https://github.com/kubernetes-sigs/kustomize/releases/download/kustomize%2Fv${KUSTOMIZE_VERSION}/kustomize_v${KUSTOMIZE_VERSION}_linux_amd64.tar.gz" | tar xz -C "$tmp"
  install "$tmp/kustomize" "$BIN/"
fi
if want kubeconform; then
  curl -fsSL "https://github.com/yannh/kubeconform/releases/download/v${KUBECONFORM_VERSION}/kubeconform-linux-amd64.tar.gz" | tar xz -C "$tmp"
  install "$tmp/kubeconform" "$BIN/"
fi
if want kyverno; then
  curl -fsSL "https://github.com/kyverno/kyverno/releases/download/v${KYVERNO_VERSION}/kyverno-cli_v${KYVERNO_VERSION}_linux_x86_64.tar.gz" | tar xz -C "$tmp"
  install "$tmp/kyverno" "$BIN/"
fi
if want kubeseal; then
  curl -fsSL "https://github.com/bitnami-labs/sealed-secrets/releases/download/v${KUBESEAL_VERSION}/kubeseal-${KUBESEAL_VERSION}-linux-amd64.tar.gz" | tar xz -C "$tmp"
  install "$tmp/kubeseal" "$BIN/"
fi
if want promtool; then
  curl -fsSL "https://github.com/prometheus/prometheus/releases/download/v${PROMETHEUS_VERSION}/prometheus-${PROMETHEUS_VERSION}.linux-amd64.tar.gz" | tar xz -C "$tmp"
  install "$tmp/prometheus-${PROMETHEUS_VERSION}.linux-amd64/promtool" "$BIN/"
fi
echo "$BIN" >> "${GITHUB_PATH:-/dev/null}"
