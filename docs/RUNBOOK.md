# ib-gitops runbook

Argo CD owns the cluster. **Fix things in Git, not with `kubectl edit`.** selfHeal reverts manual
changes within about a minute.

```bash
kubectl -n argocd get applications            # overview: SYNC STATUS / HEALTH STATUS
```

The Argo CD UI is available with `kubectl -n argocd port-forward svc/argocd-server 8080:80`. Get the
admin password with
`kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d`.

## 1. Roll back via Git revert

Every deployment is a commit, so a rollback is a commit too.

1. Find the change:
   ```bash
   git log --oneline -- argocd/apps/21-ib-status-prod.yaml envs/prod
   ```
2. Revert it on a branch and open a PR:
   ```bash
   git switch -c revert-prod-<sha>
   git revert <sha>
   git push -u origin HEAD
   gh pr create --fill
   ```
   For a bad promotion you can also run the promote workflow with the previous tag
   (`gh workflow run promote.yml -f tag=v1.0.0 -f environment=prod`).
3. Merge it. Argo CD syncs within `timeout.reconciliation` (60s). To sync immediately:
   ```bash
   kubectl -n argocd annotate application ib-status-prod argocd.argoproj.io/refresh=hard --overwrite
   ```
4. Watch it: `kubectl -n argocd get application ib-status-prod -w` should show `Synced Healthy`.

Database schema changes are not reverted by a Git revert. Migrations must be backward compatible.
To downgrade a schema, see the ib-status runbook.

**Emergency only:** to stop Argo CD from fighting a manual hotfix, disable auto-sync on the one app:
```bash
kubectl -n argocd patch application ib-status-prod --type merge -p '{"spec":{"syncPolicy":{"automated":null}}}'
```
The root app restores auto-sync on its next sync, so put the fix in Git right away.

## 2. Debug an OutOfSync (or Degraded) app

```bash
kubectl -n argocd get application <app> -o jsonpath='{.status.conditions}' | jq
kubectl -n argocd get application <app> -o jsonpath='{.status.operationState.message}'
kubectl -n argocd get application <app> -o json | jq '.status.resources[] | select(.status!="Synced")'
```

| Symptom | Likely cause | Fix |
|---|---|---|
| `ComparisonError` / manifest generation failed | Bad YAML or values, a missing chart version, or an OCI repo not declared | `scripts/render.sh` locally; check `argocd-repo-server` logs |
| OutOfSync forever on one field | Something else mutates it (a webhook caBundle, an HPA owning `replicas`, a defaulted field) | Add `ignoreDifferences` for that field, or use `ServerSideApply=true` |
| OutOfSync after a manual `kubectl` change | selfHeal is about to revert it | Put the change in Git |
| Sync failed: `admission webhook ... denied` | A Kyverno policy rejected a resource | Read the message (it names the policy), then fix the manifest. Only add an exception through Git (`PolicyException`) |
| Stuck in `Progressing`, wave never advances | A child app in an earlier wave isn't Healthy | `kubectl -n argocd get applications`, then fix the lowest unhealthy wave first |
| Pods `CreateContainerConfigError`: secret not found | The SealedSecret was not decrypted (sealed for another cluster or namespace) | `kubectl -n <ns> get sealedsecret ib-status-db -o yaml` (status), `kubectl -n kube-system logs deploy/sealed-secrets-controller`. Re-seal (section 3) |
| PreSync hook (migration Job) failing | The DB isn't up or the password doesn't match | `kubectl -n <ns> logs job/ib-status-migrate`, then check the `*-db` app is Healthy |

To force a full re-render and re-sync:
```bash
kubectl -n argocd annotate application <app> argocd.argoproj.io/refresh=hard --overwrite
```

## 3. Rotate a sealed secret

The DB secret `ib-status-db` has the keys `password` (user `ibstatus`) and `postgres-password`
(admin).

1. **Change the password in PostgreSQL** (the old Secret still holds the admin password):
   ```bash
   NS=ib-status-prod
   NEW=$(openssl rand -hex 24)
   ADMIN=$(kubectl -n $NS get secret ib-status-db -o jsonpath='{.data.postgres-password}' | base64 -d)
   kubectl -n $NS exec -i ib-status-postgresql-0 -- env PGPASSWORD="$ADMIN" \
     psql -U postgres -c "ALTER USER ibstatus WITH PASSWORD '$NEW';"
   ```
2. **Seal the new value** against the cluster's controller and commit only the sealed file:
   ```bash
   kubectl create secret generic ib-status-db -n $NS --dry-run=client -o yaml \
     --from-literal=password="$NEW" --from-literal=postgres-password="$ADMIN" \
     | kubeseal --controller-namespace kube-system --controller-name sealed-secrets-controller \
       --format yaml --scope strict > envs/prod/db-secret.sealed.yaml
   unset NEW ADMIN
   git switch -c rotate-prod-db && git commit -am "rotate prod DB password" && git push -u origin HEAD
   gh pr create --fill
   ```
   `scripts/seal-secrets.sh prod` does steps 1–2 with fresh random values for a **new** database.
   Don't use it on a live one, because it would change the password without step 1.
3. Once merged, Argo CD applies the SealedSecret and the controller updates the Secret. Then restart
   the consumers:
   ```bash
   kubectl -n $NS rollout restart deploy/ib-status-api deploy/ib-status-worker
   curl -H "Host: ib-status.localtest.me" http://localhost/readyz   # {"database":"up"}
   ```
4. **The controller's own key** rotates automatically every 30 days. Old keys stay, so existing
   SealedSecrets keep working. Back them up:
   `kubectl -n kube-system get secret -l sealedsecrets.bitnami.com/sealed-secrets-key -o yaml`.

## 4. Silence an alert

Alerts arrive in ntfy (`ntfy.sh/ib-gitops-alerts-x9q4`). To silence one temporarily, for example
during maintenance:

```bash
AM="kubectl -n monitoring exec alertmanager-kps-alertmanager-0 -c alertmanager -- amtool --alertmanager.url=http://127.0.0.1:9093"
$AM alert query                                             # what is firing
$AM silence add alertname=TargetDown target=tokan-israel \
  --duration=2h --author="$USER" --comment="known outage, ticket #123"
$AM silence query                                           # list silences (IDs)
$AM silence expire <silence-id>                             # end it early
```

Silences live in Alertmanager memory/storage, not in Git, which makes them right for temporary
muting. To mute an alert **permanently**, change the rule or the route in Git:
`platform/manifests/prometheusrules.yaml`, or `alertmanager.config.route` in
`platform/values/kube-prometheus-stack.yaml`.

<a id="alerts"></a>
### Alert reference

| Alert | Meaning | First steps |
|---|---|---|
| `TargetDown` | A monitored site failed every check for 5 minutes | Open the site; check `ibstatus` worker logs in Grafana (dashboard "IB Status - logs and metrics") |
| `ApiHighLatency` | p95 of `/api*` through ingress-nginx above 2s for 10 minutes | Check DB pod CPU/memory, API pod count/HPA, and slow queries in the API logs |
| `PodCrashLooping` | A container in an ib-status namespace has been in CrashLoopBackOff for 5 minutes | `kubectl -n <ns> logs <pod> --previous`; section 2 |
