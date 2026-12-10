#!/usr/bin/env bash
# RGW (S3) auf aoostar, TLS auf 7443 per nginx, intern 7480
set -euo pipefail
ssh root@192.168.0.59 bash -s <<'EOF'
set -euo pipefail
h=$(hostname)
ceph osd pool ls | grep -Fxq default.rgw.buckets.data || { echo "RGW-Pools fehlen, erst tofu apply im Proxmox-Stack" >&2; exit 1; }
d=/var/lib/ceph/radosgw/ceph-rgw.$h
command -v radosgw >/dev/null || { apt-get update -qq; apt-get install -y -qq radosgw; }
[ -f $d/keyring ] || { install -d -o ceph -g ceph $d; ceph auth get-or-create client.rgw.$h mon 'allow rw' mgr 'allow rw' osd 'allow rwx' -o $d/keyring; chown ceph:ceph $d/keyring; }
grep -q "^\\[client.rgw.$h\\]" /etc/pve/ceph.conf || printf '\n[client.rgw.%s]\n\tkeyring = %s/keyring\n\trgw_frontends = beast port=7480\n' "$h" "$d" >>/etc/pve/ceph.conf
systemctl enable --now ceph-radosgw@rgw.$h
timeout 30 bash -c 'until curl -fsS -o /dev/null http://127.0.0.1:7480; do sleep 1; done' && echo "RGW antwortet auf 7480"
timeout 30 bash -c 'until ceph osd pool ls | grep -Fxq .rgw.root; do sleep 1; done'
ceph osd pool set .rgw.root size 2
ceph osd pool set .rgw.root min_size 1
cat >/etc/nginx/conf.d/s3.conf <<'CONF'
server {
    listen 7443 ssl;
    listen [::]:7443 ssl;
    ssl_certificate /etc/pve/local/pveproxy-ssl.pem;
    ssl_certificate_key /etc/pve/local/pveproxy-ssl.key;
    client_max_body_size 0;
    proxy_buffering off;
    proxy_request_buffering off;

    location / {
        proxy_http_version 1.1;
        proxy_set_header Host $http_host;
        proxy_pass http://127.0.0.1:7480;
        proxy_read_timeout 3600s;
        proxy_send_timeout 3600s;
    }
}
CONF
nginx -t && systemctl reload nginx
timeout 30 bash -c 'until curl -fsS -o /dev/null https://aoostar.timourhomelab.org:7443; do sleep 1; done' && echo "RGW antwortet auf 7443 (TLS)"
EOF
