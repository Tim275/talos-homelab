#!/bin/sh
# ohne "apply" ein Server-Trockenlauf
set -eu
d=--dry-run=server
[ "${1:-}" = apply ] && d=
"$(dirname "$0")/bootstrap-secrets.sh" "$@"
kustomize build --enable-helm kubernetes/argocd/crds | kubectl apply --server-side --force-conflicts ${d:+"$d"} -f -
kubectl apply ${d:+"$d"} -f kubernetes/argocd/bootstrap/base/priority-classes.yaml
kustomize build --enable-helm --load-restrictor LoadRestrictionsNone kubernetes/argocd/bootstrap/argocd/overlays/prod | kubectl apply --server-side --force-conflicts ${d:+"$d"} -f -
kubectl -n argocd rollout status deploy/argocd-server --timeout=300s
kubectl apply --server-side --force-conflicts ${d:+"$d"} -k kubernetes/argocd/projects
kubectl apply --server-side --force-conflicts ${d:+"$d"} -k kubernetes/argocd/bootstrap/prod
kubectl -n argocd get application root
