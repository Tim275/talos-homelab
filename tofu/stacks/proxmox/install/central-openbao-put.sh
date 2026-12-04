#!/bin/bash
set -euo pipefail

path="$1"
id=1062
umask 077
f=$(mktemp)
trap 'rm -f "$f"' EXIT
cat >"$f"
jq -e 'type == "object" and all(.[]; . != null and . != "")' "$f" >/dev/null
pct push "$id" "$f" /root/kv-put.json --perms 600

pct exec "$id" -- env KV_PATH="$path" bash -s <<'INNER'
set -euo pipefail
trap 'rm -f /root/kv-put.json' EXIT
export BAO_ADDR=https://127.0.0.1:8200 BAO_CACERT=/opt/openbao/tls/ca.crt BAO_TLS_SERVER_NAME=bao.timourhomelab.org
BAO_TOKEN=$(bao write -field=token auth/userpass/login/timour password=@/root/admin-password)
export BAO_TOKEN
bao kv put -mount=kv "$KV_PATH" @/root/kv-put.json >/dev/null
bao token revoke -self >/dev/null
INNER
echo "kv/$path written"
