#!/usr/bin/env bash
# Ceph: Mon und Mgr auf allen Hosts, auf aoostar 990 PRO und HDD als je 2 OSDs
set -euo pipefail
for ip in 192.168.0.59 192.168.0.57 192.168.0.50; do
ssh root@$ip bash -s <<'EOF'
set -euo pipefail
command -v ceph-mon >/dev/null || pveceph install --repository no-subscription --version tentacle < <(yes)
[ -f /etc/pve/ceph.conf ] || pveceph init --network 192.168.0.0/24 --size 2 --min_size 1
[ -d /var/lib/ceph/mon/ceph-$(hostname) ] || pveceph mon create
[ -d /var/lib/ceph/mgr/ceph-$(hostname) ] || pveceph mgr create
# Leistungszähler der Daemons, der mgr liefert sie ab Ceph 18 nicht mehr
dpkg -s ceph-exporter >/dev/null 2>&1 || DEBIAN_FRONTEND=noninteractive apt-get install -y ceph-exporter
id=ceph-exporter.$(hostname); k=/etc/ceph/ceph.client.$id.keyring
[ -f $k ] || ceph auth get-or-create client.$id mon 'profile ceph-exporter' mgr 'allow r' osd 'allow r' -o $k
chown ceph:ceph $k; chmod 600 $k
install -D -m 644 /dev/stdin /etc/systemd/system/ceph-exporter@.service.d/keyring.conf <<'UNIT'
[Service]
ExecStart=
ExecStart=/usr/bin/ceph-exporter -f --id %i --keyring /etc/ceph/ceph.client.%i.keyring --setuser ceph --setgroup ceph
UNIT
systemctl daemon-reload
systemctl enable --now ceph-exporter@$id
EOF
done
ssh root@192.168.0.59 bash -s <<'EOF'
set -euo pipefail
ceph config set osd osd_memory_target 2147483648
k=/var/lib/ceph/bootstrap-osd/ceph.keyring
[ -f $k ] || { install -d /var/lib/ceph/bootstrap-osd; ceph auth get client.bootstrap-osd -o $k; }
disk() { lsblk -dnpo NAME,MODEL | awk -v m="$1" 'index($0, m) {print $1}'; }
ssd=$(disk "990 PRO"); hdd=$(disk ST4000DM004)
[ -n "$ssd" ] && [ -n "$hdd" ] || { echo "990 PRO oder ST4000DM004 fehlt" >&2; exit 1; }
# 2 OSDs je Platte, damit size 2 je Geräteklasse geht
# block.db der HDD-OSDs auf der SSD, Ceph empfiehlt ab 2,5 % der HDD
if ! vgs ceph-ssd >/dev/null 2>&1; then
  vgcreate ceph-ssd "$ssd"
  vgcreate ceph-hdd "$hdd"
  for i in 0 1; do lvcreate -y -L 50G -n db-$i ceph-ssd; done
  n=$(vgs --noheadings -o vg_free_count ceph-ssd | tr -d ' ')
  for i in 0 1; do lvcreate -y -l $((n / 2)) -n osd-$i ceph-ssd; done
  n=$(vgs --noheadings -o vg_free_count ceph-hdd | tr -d ' ')
  for i in 0 1; do lvcreate -y -l $((n / 2)) -n osd-$i ceph-hdd; done
fi
for i in 0 1; do
  ceph-volume lvm list ceph-ssd/osd-$i >/dev/null 2>&1 || ceph-volume lvm create --bluestore --dmcrypt --data ceph-ssd/osd-$i --crush-device-class ssd
done
for i in 0 1; do
  ceph-volume lvm list ceph-hdd/osd-$i >/dev/null 2>&1 || ceph-volume lvm create --bluestore --dmcrypt --data ceph-hdd/osd-$i --block.db ceph-ssd/db-$i --crush-device-class hdd
done
for c in ssd hdd; do
  ceph osd crush rule ls | grep -qx "$c-osd" || ceph osd crush rule create-replicated "$c-osd" default osd "$c"
done
# frisches Ceph: .mgr legt erst der aktive mgr an, ceph osd pool create verweigert Namen mit Punkt
ceph osd pool ls | grep -Fxq .mgr || ceph mgr fail
timeout 120 bash -c 'until ceph osd pool ls | grep -Fxq .mgr; do sleep 2; done'
ceph osd pool set .mgr crush_rule ssd-osd
ceph osd pool set .mgr size 2
ceph osd pool set .mgr min_size 1
ceph mgr module ls -f json | jq -e '.enabled_modules | index("prometheus")' >/dev/null || ceph mgr module enable prometheus
h=/usr/share/pve-manager/migrations/pve-cephx-rotate-service-keys
ceph mon dump -f json | jq -e '.auth_service_cipher.name == "aes256k"' >/dev/null || $h --apply --confirm-all-clients-refreshed --assume-yes
# krbd unter Kernel 7.0 kann nur aes
ceph mon dump -f json | jq -e '[.auth_allowed_ciphers[].name] | index("aes")' >/dev/null || ceph mon set auth_allowed_ciphers aes256k,aes
for c in AUTH_INSECURE_CLIENT_KEY_TYPE AUTH_INSECURE_KEYS_ALLOWED AUTH_INSECURE_KEYS_CREATABLE; do ceph health mute $c --sticky; done
ceph osd tree
EOF
