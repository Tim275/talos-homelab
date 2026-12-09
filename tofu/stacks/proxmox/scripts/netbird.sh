#!/usr/bin/env bash
# NetBird-Client als Routing-Peer, Einmal-Key aus dem Dashboard in NB_SETUP_KEY
set -euo pipefail
ip=${1:?IP des Proxmox-Hosts}
ssh root@${ip} bash -s <<'EOF'
set -euo pipefail
k=/usr/share/keyrings/netbird-archive-keyring.gpg
[ -f $k ] || curl -fsSL https://pkgs.netbird.io/debian/public.key | gpg --dearmor -o $k
echo "deb [signed-by=$k] https://pkgs.netbird.io/debian stable main" >/etc/apt/sources.list.d/netbird.list
command -v netbird >/dev/null || { apt-get update -qq; apt-get install -y -qq netbird; }
systemctl is-enabled netbird >/dev/null 2>&1 || { netbird service install; netbird service start; }
EOF
if [ -n "${NB_SETUP_KEY:-}" ]; then
  printf '%s\n' "$NB_SETUP_KEY" | ssh root@${ip} 'read -r k; netbird up --setup-key "$k"'
fi
ssh root@${ip} netbird status | head -6
