#!/usr/bin/env bash
# Rook external: Ceph-User fuer CSI und RGW anlegen, Zugaenge als Secrets in den Cluster
set -euo pipefail
cd "$(git -C "$(dirname "$0")" rev-parse --show-toplevel)"
ssh root@192.168.0.59 bash -s <<'EOF'
ceph auth get client.csi-rbd-node >/dev/null 2>&1 || ceph auth get-or-create client.csi-rbd-node mon "profile rbd, allow command 'osd blocklist'" osd "profile rbd" --key_type aes >/dev/null
EOF
eval "$(ssh root@192.168.0.59 'set -e; f=/root/rook-external.py; [ -f $f ] || curl -fsSL -o $f https://raw.githubusercontent.com/rook/rook/v1.20.7/deploy/examples/create-external-cluster-resources.py; python3 $f --namespace rook-ceph --rbd-data-pool-name replicapool-enterprise --rgw-endpoint 192.168.0.59:7480 --skip-monitoring-endpoint --format bash')"
[ "$ROOK_EXTERNAL_USERNAME $CSI_RBD_NODE_SECRET_NAME $CSI_RBD_PROVISIONER_SECRET_NAME" = "client.healthchecker csi-rbd-node csi-rbd-provisioner" ] || { echo "unerwartete Ceph-User" >&2; exit 1; }
[ "$(ssh root@192.168.0.59 'ceph auth get-key client.csi-rbd-node | base64 -d | od -An -tu2 -N2' | tr -d ' ')" = 1 ] || { echo "csi-rbd-node braucht einen aes-Key" >&2; exit 1; }
export ROOK_EXTERNAL_FSID ROOK_EXTERNAL_USER_SECRET CSI_RBD_NODE_SECRET CSI_RBD_PROVISIONER_SECRET RGW_ADMIN_OPS_USER_ACCESS_KEY RGW_ADMIN_OPS_USER_SECRET_KEY
ROOK_CEPH_EXTERNAL=$(jq -n -c 'env | {
  fsid: .ROOK_EXTERNAL_FSID,
  "healthchecker-key": .ROOK_EXTERNAL_USER_SECRET,
  "csi-rbd-node-key": .CSI_RBD_NODE_SECRET,
  "csi-rbd-provisioner-key": .CSI_RBD_PROVISIONER_SECRET,
  "rgw-admin-access-key": .RGW_ADMIN_OPS_USER_ACCESS_KEY,
  "rgw-admin-secret-key": .RGW_ADMIN_OPS_USER_SECRET_KEY}')
export ROOK_CEPH_EXTERNAL
.github/scripts/bootstrap-secrets.sh apply
