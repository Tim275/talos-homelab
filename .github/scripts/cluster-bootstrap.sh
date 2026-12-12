#!/bin/sh
# ohne "apply" ein Server-Trockenlauf
set -eu
d=--dry-run=server
[ "${1:-}" = apply ] && d=
"$(dirname "$0")/bootstrap-secrets.sh" "$@"
# nur auf leerem Cluster, danach verwaltet Argo CD sich selbst
if [ -z "$(kubectl -n argocd get deploy argocd-server -o name --ignore-not-found)" ]; then
  kustomize build --enable-helm --load-restrictor LoadRestrictionsNone kubernetes/argocd/bootstrap/argocd/minimal | kubectl apply --server-side ${d:+"$d"} -f -
  [ -n "$d" ] || kubectl -n argocd rollout status deploy/argocd-server --timeout=300s
fi
kubectl apply --server-side --force-conflicts ${d:+"$d"} -k kubernetes/argocd/projects
kubectl apply --server-side --force-conflicts ${d:+"$d"} -k kubernetes/argocd/bootstrap/prod
kubectl -n argocd get application root
