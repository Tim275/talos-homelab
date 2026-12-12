# Manual bootstrap

## Cilium
Comes with the Talos machine config, see `tofu/stacks/cluster`.

## Argo CD
A minimal Argo CD without route, secrets and monitoring. The root app then brings CRDs, priority classes and projects in sync waves, and the `argocd` app replaces this install with `overlays/prod`.
```bash
kustomize build --enable-helm --load-restrictor LoadRestrictionsNone kubernetes/argocd/bootstrap/argocd/minimal | kubectl apply --server-side -f -
kubectl -n argocd rollout status deploy/argocd-server
kubectl -n argocd get secret argocd-initial-admin-secret -ojson | jq -r '.data.password | @base64d'
```

## Root app
```bash
kubectl apply --server-side --force-conflicts -k kubernetes/argocd/projects
kubectl apply --server-side --force-conflicts -k kubernetes/argocd/bootstrap/prod
```

## Staging
Same steps with `bootstrap/staging` for the root app.

The `clusters` app (synced by root) labels the in-cluster secret with its environment, the ApplicationSets deploy `overlays/<environment>`.

```bash
kubectl -n argocd get applications -l environment=staging
```

## Apps and tenants
```bash
kubectl config set-context --current --namespace=argocd
argocd app sync --core -l app.kubernetes.io/part-of=apps
argocd app sync --core -l app.kubernetes.io/part-of=tenants
```

`customers` is one of the apps. Its orders wait until Crossplane has pulled the `crossplane-apis` package from GHCR:
```bash
kubectl get configuration crossplane-apis
```
<!-- # -->
