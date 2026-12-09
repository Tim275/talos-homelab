#!/usr/bin/env bash
# Proxmox-ISO mit Antwortdatei bauen (tofu/stacks/proxmox/install/<host>.toml)
set -euo pipefail
host=${1:?Host: msa2proxmox, nipogi oder aoostar}
cd "$(git -C "$(dirname "$0")" rev-parse --show-toplevel)"
dir=tofu/stacks/proxmox/install
iso=proxmox-ve_9.2-1.iso
[ -f "$dir/$iso" ] || curl -fL -o "$dir/$iso" "https://enterprise.proxmox.com/iso/$iso"
echo "4e88fe416df9b527624a175f24c9aa07c714d3332afb1ee3dbf3879573ef2c6c  $dir/$iso" | shasum -a 256 -c
tmp=$(mktemp -d "$PWD/$dir/.build.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
sed "s|__ROOT_HASH__|$(cat "$dir/root-password.hash")|" "$dir/${host}.toml" > "$tmp/answer.toml"
docker run --rm --platform linux/amd64 -v "$PWD/$dir:/in:ro" -v "$tmp:/w" -w /w debian:trixie bash -euc "
  apt-get update -qq && apt-get install -y -qq curl ca-certificates xorriso >/dev/null
  curl -fsSL -o /usr/share/keyrings/proxmox-archive-keyring.gpg https://enterprise.proxmox.com/debian/proxmox-archive-keyring-trixie.gpg
  echo 'deb [signed-by=/usr/share/keyrings/proxmox-archive-keyring.gpg] http://download.proxmox.com/debian/pve trixie pve-no-subscription' > /etc/apt/sources.list.d/pve.list
  apt-get update -qq && apt-get install -y -qq proxmox-auto-install-assistant >/dev/null
  proxmox-auto-install-assistant validate-answer answer.toml
  proxmox-auto-install-assistant prepare-iso /in/$iso --fetch-from iso --answer-file answer.toml --on-first-boot /in/first-boot.sh --tmp /w --output /w/out.iso
"
mv "$tmp/out.iso" "$dir/${host}.iso"
echo "$dir/${host}.iso"
