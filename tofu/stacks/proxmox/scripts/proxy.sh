#!/usr/bin/env bash
# nginx auf jedem Host: WebGUI auf 443 statt 8006 (Proxmox-Wiki: Web Interface Via Nginx Proxy)
set -euo pipefail
for ip in 192.168.0.59 192.168.0.57 192.168.0.50; do
ssh root@$ip bash -s <<'EOF'
set -euo pipefail
command -v nginx >/dev/null || { apt-get update -qq; DEBIAN_FRONTEND=noninteractive apt-get install -y -qq nginx; }
rm -f /etc/nginx/sites-enabled/default
cat >/etc/nginx/conf.d/proxmox.conf <<'CONF'
server {
    listen 80 default_server;
    listen [::]:80 default_server;
    return 301 https://$host$request_uri;
}

server {
    listen 443 ssl default_server;
    listen [::]:443 ssl default_server;
    ssl_certificate /etc/pve/local/pveproxy-ssl.pem;
    ssl_certificate_key /etc/pve/local/pveproxy-ssl.key;
    proxy_redirect off;

    location / {
        proxy_http_version 1.1;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_pass https://localhost:8006;
        proxy_buffering off;
        client_max_body_size 0;
        proxy_connect_timeout 3600s;
        proxy_read_timeout 3600s;
        proxy_send_timeout 3600s;
        send_timeout 3600s;
    }
}
CONF
mkdir -p /etc/systemd/system/nginx.service.d
printf '[Unit]
Requires=pve-cluster.service
After=pve-cluster.service
' >/etc/systemd/system/nginx.service.d/pve.conf
printf '[Service]
Type=oneshot
ExecStart=/usr/bin/systemctl reload nginx
' >/etc/systemd/system/nginx-reload.service
printf '[Timer]
OnCalendar=daily
Persistent=true

[Install]
WantedBy=timers.target
' >/etc/systemd/system/nginx-reload.timer
nginx -t -q
systemctl daemon-reload
systemctl enable -q --now nginx nginx-reload.timer
systemctl reload nginx
EOF
done
