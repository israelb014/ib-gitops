# ib-gitops

[![lint](https://github.com/israelb014/ib-gitops/actions/workflows/lint.yml/badge.svg)](https://github.com/israelb014/ib-gitops/actions/workflows/lint.yml)
[![e2e](https://github.com/israelb014/ib-gitops/actions/workflows/e2e.yml/badge.svg)](https://github.com/israelb014/ib-gitops/actions/workflows/e2e.yml)
[![bridge-image](https://github.com/israelb014/ib-gitops/actions/workflows/bridge.yml/badge.svg)](https://github.com/israelb014/ib-gitops/actions/workflows/bridge.yml)
[![release](https://github.com/israelb014/ib-gitops/actions/workflows/release.yml/badge.svg)](https://github.com/israelb014/ib-gitops/actions/workflows/release.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

**GitOps for [IB Status](https://github.com/israelb014/ib-status): Git is the only way anything
reaches the cluster.** A single Argo CD "app of apps" brings up the whole platform (ingress, Sealed
Secrets, Kyverno, Prometheus, Alertmanager, Grafana, Loki and Alloy) and then deploys IB Status into
two environments. dev auto-syncs whatever is merged. prod is pinned to a release tag and changes only
through a promotion pull request. Database passwords are sealed against the cluster's own key, so no
plaintext secret ever touches Git. Every push runs the whole thing for real on a kind cluster in
GitHub Actions. It installs Argo CD, waits for all 13 Applications to be Synced and Healthy, curls both
environments, checks that Loki holds the API's logs, and confirms that a test alert travels from
Alertmanager to the ntfy bridge. It needs no cloud account and no secrets beyond `GITHUB_TOKEN`.

## What this demonstrates

| Skill | Where |
|---|---|
| **GitOps / Argo CD** | App of apps ([`argocd/root.yaml`](argocd/root.yaml)), sync waves with a custom Application health check, multi-source Applications (chart from the ib-status repo at a tag, values from this repo), automated sync with prune and selfHeal |
| **Environments with Kustomize** | [`envs/dev`](envs/dev): 1 replica, debug logging. [`envs/prod`](envs/prod): api ×3 + HPA + PDB. Both overlay a shared [`envs/base`](envs/base) |
| **Release promotion** | [`scripts/promote.sh`](scripts/promote.sh) + [`promote.yml`](.github/workflows/promote.yml) open a PR that bumps the prod tag. Merging the PR is the deployment |
| **Secrets management** | Sealed Secrets. [`scripts/seal-secrets.sh`](scripts/seal-secrets.sh) generates passwords and seals them with the controller's public key, so the plaintext never leaves memory |
| **Policy as code** | Kyverno 1.20 CEL `ValidatingPolicy`/`MutatingPolicy`: no privileged pods, limits required, images only from `ghcr.io/israelb014` or the Bitnami PostgreSQL chart. CLI tests cover good and bad samples |
| **Observability** | kube-prometheus-stack, Loki + Grafana Alloy, and a provisioned Grafana dashboard that shows logs and metrics side by side |
| **Alerting** | `TargetDown`, `ApiHighLatency` (p95 > 2s for 10m) and `PodCrashLooping` PrometheusRules, unit-tested with `promtool`. Alertmanager sends them through a webhook bridge to ntfy |
| **CI/CD** | yamllint, kubeconform on everything Argo CD renders, kyverno tests, promtool tests, shellcheck, Trivy-scanned bridge image, and a full e2e on kind |

## Architecture

```mermaid
flowchart TB
    dev([Developer]) -->|PR / merge| git[(GitHub: ib-gitops)]
    rel([ib-status release vX.Y.Z]) -->|promote.yml opens PR| git
    subgraph kind["Kubernetes cluster (kind in CI)"]
      argo[Argo CD] -->|watches| git
      argo -->|"wave -3"| base["metrics-server<br/>Sealed Secrets · Kyverno"]
      argo -->|"wave -2"| kps["kube-prometheus-stack<br/>Prometheus · Alertmanager · Grafana"]
      argo -->|"wave -1"| obs["ingress-nginx · Loki · Alloy<br/>Kyverno policies · PrometheusRules<br/>ntfy bridge · dashboard"]
      argo -->|"wave 1"| db["PostgreSQL (Bitnami) +<br/>SealedSecret per env"]
      argo -->|"wave 2"| app["ib-status chart @ v1.0.0<br/>dev: 1 replica, debug<br/>prod: api x3, HPA, PDB"]
      alloy[Alloy] -->|pod logs| loki[(Loki)]
      prom[Prometheus] -->|ServiceMonitors| app
      prom --> am[Alertmanager] -->|webhook| bridge[ntfy bridge]
      graf[Grafana] --> loki & prom
    end
    bridge -->|HTTPS| ntfy([ntfy.sh topic])
    ib[(ib-status repo<br/>Helm chart @ tag)] -.->|multi-source| argo
```

### Sync waves

| Wave | Applications | Why this order |
|---|---|---|
| -3 | metrics-server, sealed-secrets, kyverno | CRDs, webhooks and controllers everything else relies on |
| -2 | kube-prometheus-stack | ServiceMonitor/PrometheusRule CRDs |
| -1 | ingress-nginx, loki, alloy, kyverno-policies, platform | Need the ServiceMonitor/PrometheusRule CRDs above |
| 1 | ib-status-dev-db, ib-status-prod-db | Namespace, SealedSecret, PostgreSQL |
| 2 | ib-status-dev, ib-status-prod | Need the DB: Argo CD runs the chart's Alembic Job as a PreSync hook |

PostgreSQL is a separate Application (same Helm release name, `postgresql.enabled=false` in the
app) because Argo CD maps the chart's `pre-upgrade` migration hook to PreSync. That hook must find
the database already running. For the same reason the `ib-status` ServiceAccount lives in the db Application
(`envs/base/serviceaccount.yaml`, chart `serviceAccount.create=false`): the PreSync Job runs before
the chart's own resources exist.

## Repository layout

```
argocd/values.yaml          Argo CD Helm values (bootstrap)
argocd/root.yaml            the root "app of apps"
argocd/apps/*.yaml          one Application per component, numbered by wave
platform/values/            Helm values for every platform chart
platform/manifests/         PrometheusRules, ntfy bridge, Grafana dashboard (Kustomize)
policies/                   Kyverno policies + CLI tests (policies/tests)
envs/{base,dev,prod}/       Kustomize overlays + ib-status and PostgreSQL values per env
bridge/                     Alertmanager -> ntfy webhook bridge (Python stdlib, tested)
scripts/                    promote, seal-secrets, render, e2e checks
kind/kind-config.yaml       one-node cluster with ports 80/443
```

## Run it yourself

Requirements: Docker, kind, kubectl, helm, kubeseal and kustomize (`scripts/install-tools.sh`
installs the last two into `~/.local/bin`).

```bash
kind create cluster --config kind/kind-config.yaml
helm repo add argo https://argoproj.github.io/argo-helm
helm repo add sealed-secrets https://bitnami.github.io/sealed-secrets
helm install argocd argo/argo-cd --version 10.20.12 -n argocd --create-namespace -f argocd/values.yaml --wait
helm install sealed-secrets sealed-secrets/sealed-secrets --version 2.22.0 -n kube-system \
  -f platform/values/sealed-secrets.yaml --wait

# On your fork: seal DB passwords for *this* cluster, commit, push
scripts/seal-secrets.sh dev prod && git add envs && git commit -m "seal db secrets" && git push

kubectl apply -n argocd -f argocd/root.yaml
scripts/wait-apps.sh
curl -H "Host: ib-status.localtest.me" http://localhost/healthz
```

The ib-status images are not public on GHCR. The e2e workflow builds them from the `v1.0.0` tag and
side-loads them with `kind load`, using the exact names the chart expects
(`ghcr.io/israelb014/ib-status-<svc>:1.0.0`).

## How CI proves it

| Workflow | Trigger | What it does |
|---|---|---|
| [`lint.yml`](.github/workflows/lint.yml) | push, PR | yamllint, shellcheck, `promote.sh` behaviour, **kubeconform** on the rendered dev/prod charts, overlays, policies and Applications, **kyverno test**, **promtool test rules**, bridge ruff + pytest + hadolint |
| [`e2e.yml`](.github/workflows/e2e.yml) | push to main, weekly | See the steps below |
| [`bridge.yml`](.github/workflows/bridge.yml) | main, tags | Builds the bridge image, runs a Trivy scan (fails on CRITICAL), pushes to GHCR |
| [`promote.yml`](.github/workflows/promote.yml) | manual (`tag`, `environment`) | Opens the promotion PR |
| [`release.yml`](.github/workflows/release.yml) | tag `v*` | GitHub Release with a changelog generated from commits |

The e2e workflow:

1. Builds the ib-status v1.0.0 images and the bridge image, then loads them into kind.
2. Bootstraps Argo CD and the Sealed Secrets controller with Helm.
3. Seals fresh DB passwords against that controller and pushes a throwaway `e2e/<run>` branch. The
   Applications point at that branch.
4. Applies the root app and waits for all 13 Applications to be Synced and Healthy.
5. Curls `/healthz` and `/readyz` on dev and prod through the ingress.
6. Asserts the shape of each environment: prod runs 3 API pods behind an HPA and a PDB, dev runs 1
   with `UVICORN_LOG_LEVEL=debug`.
7. Proves that Kyverno rejects an unapproved image.
8. Queries Loki for API logs from both namespaces.
9. Injects an alert with `amtool` and asserts that it reaches Alertmanager and then the bridge.
10. Deletes the branch and the cluster.

> **Why seal at test time?** A SealedSecret can only be decrypted by the controller whose key
> sealed it. CI clusters are new on every run, so CI seals against the fresh controller and keeps the
> result on a short-lived branch. A long-lived cluster would run `scripts/seal-secrets.sh` once and
> commit the sealed files to `main`.

> **Test alerts don't reach ntfy.** CI sets the bridge's `DRY_RUN=true` on the e2e branch, so test
> alerts are logged instead of published to `ntfy.sh/ib-gitops-alerts-x9q4`.

## Design notes

- **Debug logging in dev without forking the chart.** The ib-status v1.0.0 chart has no log-level
  value. A Kyverno `MutatingPolicy` adds `UVICORN_LOG_LEVEL=debug` to dev API *Pods* at admission.
  Argo CD tracks Deployments, not Pods, so nothing drifts.
- **The PDB's `minAvailable: 2` with 3 replicas in prod** lets a node drain proceed one pod at a time.
- **Annotation-based resource tracking** keeps Argo CD from overwriting Helm's
  `app.kubernetes.io/instance` labels, which the chart's NetworkPolicies select on.
- **Promtail is EOL**, so logs are shipped by Grafana Alloy using `loki.source.kubernetes`. That needs
  no hostPath mounts and no root.

See [docs/RUNBOOK.md](docs/RUNBOOK.md) for operations.

## Related projects

- [ib-status](https://github.com/israelb014/ib-status) — the application this repo deploys (FastAPI, worker, Postgres, Helm chart, Terraform)
- [ib-ansible](https://github.com/israelb014/ib-ansible) — Ansible collection for a hardened, monitored, backed-up Linux baseline
- [ib-aws](https://github.com/israelb014/ib-aws) — the same monitor as serverless AWS in Terraform, tested against an emulator

## License

[MIT](LICENSE)
