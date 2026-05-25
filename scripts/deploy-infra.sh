#!/usr/bin/env bash
# Deploys the CloudFormation stack defined in infra/cloudformation.yaml.
# All inputs (DOMAIN, KEY_PAIR_NAME, STACK_NAME, ...) come from .env so the
# template parameters stay in lockstep with the rest of the project.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$PROJECT_DIR"

if [[ ! -f .env ]]; then
  echo "Missing .env (copy from .env.example and fill in)" >&2
  exit 1
fi
# shellcheck disable=SC1091
set -a; source .env; set +a

: "${DOMAIN:?set DOMAIN in .env}"
: "${KEY_PAIR_NAME:?set KEY_PAIR_NAME in .env}"
: "${STACK_NAME:=uptime-kuma}"

# AWS_REGION / AWS_PROFILE are expected to be set in your shell.
# See the README "A note on AWS credentials" section.
: "${AWS_REGION:?set AWS_REGION in your shell (e.g. export AWS_REGION=eu-central-1)}"

echo ">> resolving current public IPv4 for SSH ingress"
SSH_CIDR="$(curl -fsS -4 https://ifconfig.me)/32"
echo "   SshCidr=${SSH_CIDR}"

echo ">> deploying CloudFormation stack '${STACK_NAME}' to ${AWS_REGION}"
aws cloudformation deploy \
  --stack-name "${STACK_NAME}" \
  --template-file infra/cloudformation.yaml \
  --parameter-overrides \
    Domain="${DOMAIN}" \
    KeyPairName="${KEY_PAIR_NAME}" \
    SshCidr="${SSH_CIDR}" \
  --region "${AWS_REGION}"

echo
echo ">> stack outputs"
aws cloudformation describe-stacks \
  --stack-name "${STACK_NAME}" \
  --region "${AWS_REGION}" \
  --query 'Stacks[0].Outputs' \
  --output table

echo
echo "Next steps:"
echo "  1. Copy the PublicIp value into EC2_HOST in .env"
echo "  2. Create an A record for ${DOMAIN} pointing at that IP"
echo "  3. Run ./scripts/deploy.sh to deploy the app"
