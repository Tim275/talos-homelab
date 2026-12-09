#!/usr/bin/env bash
# Regenerate rendered/<env>/manifests.yaml for one component
set -eu
cd "$(git -C "$(dirname "$0")" rev-parse --show-toplevel)"
dir=${1:?Komponente, z. B. kubernetes/infrastructure/cluster/reloader}
for d in "${dir}"/rendered/*/; do kustomize build "${dir}/overlays/$(basename "$d")" --enable-helm --load-restrictor=LoadRestrictionsNone > "${d}manifests.yaml"; done
