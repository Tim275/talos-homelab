#!/bin/sh
# dry run without "apply"
set -eu
d=--dry-run=server
[ "${1:-}" = apply ] && d=
"$(dirname "$0")/bootstrap-secrets.sh" "$@"
# empty cluster only
if [ -z "$(kubectl -n argocd get deploy argocd-server -o name --ignore-not-found)" ]; then
  kustomize build --enable-helm kubernetes/argocd/bootstrap/argocd | kubectl apply --server-side ${d:+"$d"} -f -
  [ -n "$d" ] || kubectl -n argocd rollout status deploy/argocd-server --timeout=300s
fi
kubectl apply --server-side --force-conflicts ${d:+"$d"} -k kubernetes/argocd/bootstrap
kubectl -n argocd get applications.argoproj.io root
