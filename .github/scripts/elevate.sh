#!/usr/bin/env bash
# Befristetes Schreibrecht vergeben, Kyverno loescht die Bindung nach Ablauf
set -euo pipefail
usage() { echo "elevate.sh <nutzer|gruppe> <edit|admin|cluster-admin> <namespace|cluster> [--group] [--ttl 2h] [--reason text]" >&2; exit 1; }
[ $# -ge 3 ] || usage
subject=$1 role=$2 namespace=$3 group='' ttl=2h reason=-
shift 3
while [ $# -gt 0 ]; do
  case $1 in
    --group) group=1 ;;
    --ttl) ttl=${2:?}; shift ;;
    --reason) reason=${2:?}; shift ;;
    *) usage ;;
  esac
  shift
done
case "$subject" in *[!a-zA-Z0-9._-]*) echo "ungueltiger Name" >&2; exit 1;; esac
if [ -n "$group" ]; then sub="oidc-grp:$subject"; kind=Group; else sub="oidc:$subject"; kind=User; fi
name="elevate-$subject-$(date +%s)"
if [ "$namespace" = cluster ]; then
  head="kind: ClusterRoleBinding"; meta="  name: $name"
else
  head="kind: RoleBinding"; meta="  name: $name
  namespace: $namespace"
fi
printf 'apiVersion: rbac.authorization.k8s.io/v1
%s
metadata:
%b
  labels:
    cleanup.kyverno.io/ttl: "%s"
  annotations:
    elevation/granted-by: "%s"
    elevation/reason: "%s"
roleRef:
  apiGroup: rbac.authorization.k8s.io
  kind: ClusterRole
  name: %s
subjects:
  - apiGroup: rbac.authorization.k8s.io
    kind: %s
    name: "%s"
' "$head" "$meta" "$ttl" "$(whoami)" "$reason" "$role" "$kind" "$sub" | kubectl apply -f -
echo "$sub: $role in $namespace fuer $ttl"
