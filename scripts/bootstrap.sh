#!/usr/bin/env bash
set -euo pipefail

: "${DOMAIN:?DOMAIN must be set}"
: "${ACME_EMAIL:?ACME_EMAIL must be set}"

PROJECT_DIR=/opt/uptime-kuma
cd "$PROJECT_DIR"

echo ">> writing nginx config for ${DOMAIN}"
sed "s/__DOMAIN__/${DOMAIN}/g" nginx/uptime-kuma.conf \
  | sudo tee /etc/nginx/sites-available/uptime-kuma.conf > /dev/null
sudo ln -sf /etc/nginx/sites-available/uptime-kuma.conf \
            /etc/nginx/sites-enabled/uptime-kuma.conf
sudo rm -f /etc/nginx/sites-enabled/default

sudo nginx -t
sudo systemctl reload nginx

echo ">> starting uptime-kuma"
sudo docker compose pull
sudo docker compose up -d

if [[ ! -d /etc/letsencrypt/live/${DOMAIN} ]]; then
  echo ">> requesting Let's Encrypt certificate for ${DOMAIN}"
  sudo certbot --nginx -d "${DOMAIN}" \
       -m "${ACME_EMAIL}" --agree-tos --redirect -n
else
  echo ">> certificate for ${DOMAIN} already exists, skipping certbot"
fi

echo
echo "Bootstrap done. Uptime Kuma should be live at: https://${DOMAIN}"
