#!/usr/bin/env bash
# Nach tofu apply: Admin-kubeconfig (system:masters, break-glass) und OIDC-kubeconfig (Keycloak) schreiben
set -euo pipefail
dir=${1:-$(dirname "$0")/..}
src="${dir}/output/kube-config.yaml"
[ -s "$src" ] || { echo "$src fehlt, erst tofu apply im Cluster-Stack" >&2; exit 1; }
umask 077
install -m 600 "$src" "$HOME/.kube/homelab-admin.yaml"
install -m 600 "$src" "$HOME/.kube/config"
ca=$(mktemp); trap 'rm -f "$ca"' EXIT
kubectl --kubeconfig "$src" config view --raw -o jsonpath='{.clusters[0].cluster.certificate-authority-data}' | base64 -d >"$ca"
server=$(kubectl --kubeconfig "$src" config view -o jsonpath='{.clusters[0].cluster.server}')
out="$HOME/.kube/config-oidc"
rm -f "$out"
kubectl --kubeconfig "$out" config set-cluster talos-homelab --server="$server" --certificate-authority="$ca" --embed-certs >/dev/null
kubectl --kubeconfig "$out" config set-credentials timour-oidc --exec-api-version=client.authentication.k8s.io/v1 --exec-command=kubectl --exec-interactive-mode=IfAvailable --exec-arg=oidc-login --exec-arg=get-token --exec-arg=--oidc-issuer-url=https://iam.timourhomelab.org/realms/plattform --exec-arg=--oidc-client-id=kubernetes --exec-arg=--oidc-extra-scope=email --exec-arg=--oidc-extra-scope=groups --exec-arg=--oidc-extra-scope=profile --exec-arg=--listen-address=127.0.0.1:18000 >/dev/null
kubectl --kubeconfig "$out" config set-context talos-homelab-oidc --cluster=talos-homelab --user=timour-oidc >/dev/null
kubectl --kubeconfig "$out" config use-context talos-homelab-oidc >/dev/null
chmod 600 "$out"
echo "admin (break-glass): ~/.kube/homelab-admin.yaml und ~/.kube/config"
echo "oidc  (taeglich):    ~/.kube/config-oidc"
KUBECONFIG="$HOME/.kube/homelab-admin.yaml" kubectl auth whoami
