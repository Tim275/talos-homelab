#!/bin/sh
# ohne "apply" ein Server-Trockenlauf
set -eu
d=--dry-run=server
[ "${1:-}" = apply ] && d=
sha() { if command -v sha256sum >/dev/null 2>&1; then sha256sum; else shasum -a 256; fi | cut -d' ' -f1; }
ns() { [ -n "$(kubectl get namespace "$1" -o name --ignore-not-found)" ] || kubectl create namespace "$1" ${d:+"$d"}; }
have() { [ -n "$(kubectl -n "$1" get secret "$2" -o name --ignore-not-found)" ]; }
same() { if [ "$1" = "$2" ]; then echo "$3: vorhanden, gleich"; else echo "$3: vorhanden, UNGLEICH zum uebergebenen Wert" >&2; exit 1; fi; }
ceph() {
  jq -n --arg n "$1" 'env.ROOK_CEPH_EXTERNAL | fromjson | {
    "rook-ceph-mon": {"cluster-name": "rook-ceph", fsid: .fsid, "admin-secret": "admin-secret", "mon-secret": "mon-secret", "ceph-username": "client.healthchecker", "ceph-secret": .["healthchecker-key"]},
    "rook-csi-rbd-node": {userID: "csi-rbd-node", userKey: .["csi-rbd-node-key"]},
    "rook-csi-rbd-provisioner": {userID: "csi-rbd-provisioner", userKey: .["csi-rbd-provisioner-key"]},
    "rgw-admin-ops-user": {accessKey: .["rgw-admin-access-key"], secretKey: .["rgw-admin-secret-key"]}
  }[$n] | {apiVersion: "v1", kind: "Secret", type: "kubernetes.io/rook", metadata: {name: $n, namespace: "rook-ceph"}, stringData: .}'
}

ns openbao
if have openbao openbao-seal-key; then
  if [ -n "${OPENBAO_SEAL_KEY:-}" ]; then
    same "$(kubectl -n openbao get secret openbao-seal-key -o jsonpath='{.data.key}' | sha)" "$(printf %s "$OPENBAO_SEAL_KEY" | sha)" openbao-seal-key
  else
    echo "openbao-seal-key: vorhanden"
  fi
else
  : "${OPENBAO_SEAL_KEY:?openbao-seal-key fehlt im Cluster und OPENBAO_SEAL_KEY ist nicht gesetzt}"
  jq -n '{apiVersion: "v1", kind: "Secret", metadata: {name: "openbao-seal-key", namespace: "openbao", labels: {"velero.io/exclude-from-backup": "true"}}, data: {key: env.OPENBAO_SEAL_KEY}}' | kubectl create ${d:+"$d"} -f -
fi

ns rook-ceph
for n in rook-ceph-mon rook-csi-rbd-node rook-csi-rbd-provisioner rgw-admin-ops-user; do
  if have rook-ceph "$n"; then
    if [ -n "${ROOK_CEPH_EXTERNAL:-}" ]; then
      same "$(kubectl -n rook-ceph get secret "$n" -o json | jq -S -c '.data | map_values(@base64d)' | sha)" "$(ceph "$n" | jq -S -c .stringData | sha)" "$n"
    else
      echo "$n: vorhanden"
    fi
  else
    : "${ROOK_CEPH_EXTERNAL:?$n fehlt im Cluster und ROOK_CEPH_EXTERNAL ist nicht gesetzt}"
    ceph "$n" | kubectl create ${d:+"$d"} -f -
  fi
done
