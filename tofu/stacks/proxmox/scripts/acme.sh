#!/usr/bin/env bash
# ACME-Konto bei Let's Encrypt (nur root@pam, daher per SSH); Plugin und Zertifikate macht tofu
set -euo pipefail
ssh root@192.168.0.59 bash -s <<'EOF'
set -euo pipefail
pvesh get /cluster/acme/account --output-format json | jq -e 'any(.[]; .name == "default")' >/dev/null ||
  pvenode acme account register default sagichdirnicht259@outlook.de --directory https://acme-v02.api.letsencrypt.org/directory < <(yes)
pvesh get /cluster/acme/account --output-format json | jq -r '.[].name'
EOF
