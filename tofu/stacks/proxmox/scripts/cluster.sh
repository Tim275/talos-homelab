#!/usr/bin/env bash
# Proxmox-Cluster homelab auf aoostar anlegen, nipogi und msa2 beitreten lassen
set -euo pipefail
main=192.168.0.59
ssh root@$main "pvecm status >/dev/null 2>&1 || pvecm create homelab --link0 $main"
ssh root@$main "until pvecm status 2>/dev/null | grep -qE 'Quorate: +Yes'; do sleep 1; done"
for ip in 192.168.0.57 192.168.0.50; do
  if ssh root@$ip "pvecm status >/dev/null 2>&1"; then continue; fi
  key=$(ssh root@$ip cat /root/.ssh/id_rsa.pub)
  ssh root@$main "grep -qxF '$key' /root/.ssh/authorized_keys || echo '$key' >>/root/.ssh/authorized_keys"
  ssh root@$ip "ssh -o StrictHostKeyChecking=accept-new root@$main true && pvecm add $main --use_ssh 1 --link0 $ip"
done
ssh root@$main pvecm status
