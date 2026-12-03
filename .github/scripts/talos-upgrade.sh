#!/bin/bash
set -euo pipefail

v=$(sed -n 's/^ *version *= *"\(v[0-9.]*\)".*/\1/p' tofu/stacks/cluster/talos_image.auto.tfvars)
[ -n "$v" ] || { echo "keine Talos-Version in talos_image.auto.tfvars" >&2; exit 1; }
id=$(curl -fsS -X POST --data-binary @tofu/modules/talos/image/schematic.yaml https://factory.talos.dev/schematics | jq -r .id)
image="factory.talos.dev/metal-installer/$id:$v"
echo "Ziel: $image"

kubectl get nodes -o json | jq -r '.items
  | sort_by(.metadata.labels | has("node-role.kubernetes.io/control-plane"))
  | .[] | [.metadata.name, (.status.addresses[] | select(.type == "InternalIP") | .address), (.status.nodeInfo.osImage | capture("\\((?<v>v[0-9.]+)\\)").v)] | @tsv' >"$RUNNER_TEMP/nodes.tsv"

while IFS=$'\t' read -r name ip have; do
  if [ "$have" = "$v" ]; then
    echo "$name: $have, nichts zu tun"
    continue
  fi
  if [ "$(printf '%s\n%s\n' "$have" "$v" | sort -V | tail -1)" = "$have" ]; then
    echo "$name: $have ist neuer als $v, uebersprungen"
    continue
  fi
  echo "$name: $have -> $v"
  [ -n "${APPLY:-}" ] || continue
  talosctl -n "$ip" upgrade --image "$image" --wait --timeout 20m
  kubectl wait node "$name" --for=condition=Ready --timeout=10m
  now=$(kubectl get node "$name" -o jsonpath='{.status.nodeInfo.osImage}')
  case "$now" in
    *"($v)"*) echo "$name: $now" ;;
    *) echo "$name meldet $now statt $v" >&2; exit 1 ;;
  esac
done <"$RUNNER_TEMP/nodes.tsv"
