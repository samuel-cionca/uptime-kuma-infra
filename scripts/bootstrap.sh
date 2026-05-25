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
  echo ">> verifying DNS for ${DOMAIN} before requesting certificate"

  # Fetch this host's public IPv4 via IMDSv2 (required by the CloudFormation template).
  IMDS_TOKEN=$(curl -fsS -X PUT "http://169.254.169.254/latest/api/token" \
    -H "X-aws-ec2-metadata-token-ttl-seconds: 60")
  PUBLIC_IP=$(curl -fsS -H "X-aws-ec2-metadata-token: ${IMDS_TOKEN}" \
    http://169.254.169.254/latest/meta-data/public-ipv4)

  # Resolve the domain to an IPv4 (no extra packages needed; getent ships with glibc).
  RESOLVED_IP=$(getent ahostsv4 "${DOMAIN}" 2>/dev/null | awk 'NR==1 {print $1}')

  if [[ -z "${RESOLVED_IP}" ]]; then
    cat >&2 <<EOF

ERROR: ${DOMAIN} does not resolve to any IPv4 address yet.

Create an A record at your DNS provider:
  Name:  ${DOMAIN}
  Type:  A
  Value: ${PUBLIC_IP}

Then wait for propagation (verify with: dig +short ${DOMAIN}) and re-run
./scripts/deploy.sh from your laptop.

EOF
    exit 1
  fi

  if [[ "${RESOLVED_IP}" != "${PUBLIC_IP}" ]]; then
    cat >&2 <<EOF

ERROR: ${DOMAIN} resolves to ${RESOLVED_IP}, but this host's public IPv4 is ${PUBLIC_IP}.

The HTTP-01 challenge will fail unless the A record points at this host.
Update the A record to ${PUBLIC_IP} and re-run ./scripts/deploy.sh.

EOF
    exit 1
  fi

  echo "   ${DOMAIN} -> ${RESOLVED_IP} (matches public IP)"

  echo ">> requesting Let's Encrypt certificate for ${DOMAIN}"
  sudo certbot --nginx -d "${DOMAIN}" \
       -m "${ACME_EMAIL}" --agree-tos --redirect -n
else
  echo ">> certificate for ${DOMAIN} already exists, skipping certbot"
fi

echo
echo "Bootstrap done. Uptime Kuma should be live at: https://${DOMAIN}"
