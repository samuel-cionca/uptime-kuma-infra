#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$PROJECT_DIR"

if [[ ! -f .env ]]; then
  echo "Missing .env (copy from .env.example and fill in)" >&2
  exit 1
fi
# shellcheck disable=SC1091
source .env

: "${EC2_HOST:?set EC2_HOST in .env}"
: "${SSH_KEY:?set SSH_KEY in .env}"
: "${DOMAIN:?set DOMAIN in .env}"
: "${ACME_EMAIL:?set ACME_EMAIL in .env}"

SSH_KEY_EXPANDED="${SSH_KEY/#\~/$HOME}"

if [[ ! -f "$SSH_KEY_EXPANDED" ]]; then
  echo "SSH key not found at $SSH_KEY_EXPANDED" >&2
  exit 1
fi

echo ">> rsync project to ${EC2_HOST}:/opt/uptime-kuma"
rsync -av --delete \
  --exclude data \
  --exclude .env \
  --exclude infra \
  -e "ssh -i ${SSH_KEY_EXPANDED} -o StrictHostKeyChecking=accept-new" \
  ./ "ubuntu@${EC2_HOST}:/opt/uptime-kuma/"

echo ">> running bootstrap on EC2"
ssh -i "${SSH_KEY_EXPANDED}" "ubuntu@${EC2_HOST}" \
  "DOMAIN='${DOMAIN}' ACME_EMAIL='${ACME_EMAIL}' bash /opt/uptime-kuma/scripts/bootstrap.sh"

echo
echo "Done. Open: https://${DOMAIN}"
