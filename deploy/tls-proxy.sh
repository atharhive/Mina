#!/usr/bin/env bash
# HTTPS on the server itself, for an account that may not create CloudFront distributions yet:
# nginx terminates TLS with a Let's Encrypt certificate and forwards to MINA on loopback.
#
#   deploy/tls-proxy.sh <domain>          as root on the server, after server-setup.sh
#
# Before it: the domain's A record points at this server (and its AAAA record, if it has one:
# deploy/aws-ipv6.sh), and ports 80 and 443 are open to everyone. Safe to rerun. The
# certificate renews itself; no email address is given to the
# certificate authority.
set -euo pipefail
[ $# = 1 ] || { sed -n '2,11p' "$0"; exit 2; }
DOMAIN=$1
[[ $DOMAIN =~ ^[a-z0-9.-]+$ ]] || { echo "not a domain name: $DOMAIN" >&2; exit 2; }
export DEBIAN_FRONTEND=noninteractive
apt-get update -q && apt-get install -yq nginx certbot curl

# MINA moves to loopback, so that nginx can have port 80
install -d /etc/systemd/system/mina.service.d /var/www/acme
printf '[Service]\nEnvironment=MINA_HOST=127.0.0.1\nEnvironment=MINA_PORT=8080\n' >/etc/systemd/system/mina.service.d/tls.conf
systemctl daemon-reload
systemctl restart mina.service

plain() {
  cat <<EOF
upstream mina { server 127.0.0.1:8080; keepalive 32; }
# from the machine itself (health check, demonstration data) without TLS
server {
  listen 80;
  server_name 127.0.0.1 localhost;
  allow 127.0.0.1; deny all;
  client_max_body_size 16k;
  location / { proxy_pass http://mina; proxy_http_version 1.1; proxy_set_header Connection ""; }
}
server {
  listen 80 default_server;
  listen [::]:80 default_server;
  server_name $DOMAIN;
  location /.well-known/acme-challenge/ { root /var/www/acme; }
  location / { return 301 https://$DOMAIN\$request_uri; }
}
EOF
}
rm -f /etc/nginx/sites-enabled/default
plain >/etc/nginx/conf.d/mina.conf
systemctl enable -q nginx
systemctl restart nginx

certbot certonly --webroot -w /var/www/acme -d "$DOMAIN" --non-interactive --agree-tos \
  --register-unsafely-without-email --keep-until-expiring --deploy-hook "systemctl reload nginx"

{ plain; cat <<EOF
server {
  listen 443 ssl http2;
  listen [::]:443 ssl http2;
  server_name $DOMAIN;
  ssl_certificate /etc/letsencrypt/live/$DOMAIN/fullchain.pem;
  ssl_certificate_key /etc/letsencrypt/live/$DOMAIN/privkey.pem;
  ssl_protocols TLSv1.2 TLSv1.3;
  ssl_session_cache shared:tls:2m;
  add_header Strict-Transport-Security "max-age=86400" always;
  client_max_body_size 16k;
  location / { proxy_pass http://mina; proxy_http_version 1.1; proxy_set_header Connection ""; proxy_set_header Host \$host; }
}
EOF
} >/etc/nginx/conf.d/mina.conf
nginx -t
systemctl reload nginx
curl -sf -m 5 --resolve "$DOMAIN:443:127.0.0.1" "https://$DOMAIN/v1/health"
echo
echo "https://$DOMAIN is served by this machine"
