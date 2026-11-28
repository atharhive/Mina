#!/usr/bin/env bash
# A sign-in token from the live server, for the responder dashboard or the Observatory.
#
#   deploy/token.sh responder <areas, e.g. 1 or 1,2> [days]
#   deploy/token.sh admin [days]
#
# The signing key never leaves the server: the token is made there (through SSM) and printed
# here. Treat it like a password until it expires (default 3 days). It cannot be revoked.
# Env: AWS_REGION (ap-southeast-2).
set -euo pipefail
usage() { sed -n '2,9p' "$0"; exit 2; }
export AWS_REGION="${AWS_REGION:-ap-southeast-2}" AWS_PAGER=
case ${1:-} in
  responder) [ $# -ge 2 ] && [[ $2 =~ ^[0-9]+(,[0-9]+)*$ ]] || usage; args="--role responder --regions $2"; days=${3:-3} ;;
  admin) args="--role admin"; days=${2:-3} ;;
  *) usage ;;
esac
[[ $days =~ ^[0-9]+$ ]] && [ "$days" -ge 1 ] && [ "$days" -le 30 ] || { echo "days must be 1 .. 30" >&2; exit 2; }
ID=$(aws ec2 describe-instances --filters Name=tag:Name,Values=mina-server Name=instance-state-name,Values=running \
  --query 'Reservations[0].Instances[0].InstanceId' --output text)
[ "$ID" != None ] || { echo "no running server" >&2; exit 1; }
remote="set -a && . /etc/mina/secret.env && set +a && /opt/mina/bin/mina-admin token --sub $((RANDOM + 1000)) $args --ttl $((days * 86400))"
CMD=$(aws ssm send-command --instance-ids "$ID" --document-name AWS-RunShellScript \
  --parameters "{\"commands\":[\"$remote\"]}" --query Command.CommandId --output text)
aws ssm wait command-executed --command-id "$CMD" --instance-id "$ID"
aws ssm get-command-invocation --command-id "$CMD" --instance-id "$ID" --query StandardOutputContent --output text | tr -d '[:space:]'
echo
