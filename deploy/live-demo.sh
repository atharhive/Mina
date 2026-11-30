#!/usr/bin/env bash
# Traffic to watch on the live Observatory, for demonstrations. Virtual users run ON the server
# itself and ask /v1/health: nothing is stored. It is not a benchmark (the generator shares the
# server's CPU and skips the network and TLS).
#
#   deploy/live-demo.sh [users, up to 20000] [seconds, up to 900]     default 5000 for 300 s
#
# Starts in the background and returns. Env: AWS_REGION (ap-southeast-2).
set -euo pipefail
export AWS_REGION="${AWS_REGION:-ap-southeast-2}" AWS_PAGER=
USERS=${1:-5000} SECONDS_HELD=${2:-300}
[[ $USERS =~ ^[0-9]+$ && $SECONDS_HELD =~ ^[0-9]+$ ]] && [ "$USERS" -ge 1 ] && [ "$USERS" -le 20000 ] &&
  [ "$SECONDS_HELD" -ge 1 ] && [ "$SECONDS_HELD" -le 900 ] || { sed -n '2,8p' "$0"; exit 2; }
ID=$(aws ec2 describe-instances --filters Name=tag:Name,Values=mina-server Name=instance-state-name,Values=running \
  --query 'Reservations[0].Instances[0].InstanceId' --output text)
[ "$ID" != None ] || { echo "no running server" >&2; exit 1; }
remote="set -e; cd /opt/mina-src; cc -O2 -pthread -Wno-unused-function -DWORKLOAD='\"workload_health.h\"' -Ibench -o /usr/local/bin/mina-demo-load bench/loadgen.c; systemctl stop mina-demo-load 2>/dev/null || true; systemctl reset-failed mina-demo-load 2>/dev/null || true; systemd-run --quiet --collect --unit=mina-demo-load -p LimitNOFILE=65535 /usr/local/bin/mina-demo-load 127.0.0.1 8080 $USERS 30 $SECONDS_HELD 15 1"
CMD=$(aws ssm send-command --instance-ids "$ID" --document-name AWS-RunShellScript \
  --parameters "$(jq -nc --arg c "$remote" '{commands:[$c]}')" --query Command.CommandId --output text)
aws ssm wait command-executed --command-id "$CMD" --instance-id "$ID"
echo "$USERS virtual users arrive over 30 s and stay $SECONDS_HELD s: watch https://mina.shipped.live/observatory/"
