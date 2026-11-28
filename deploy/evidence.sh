#!/usr/bin/env bash
# A record of what the live deployment does today, made by running commands and keeping their
# output: the test suites on the server, checks of the public site from this machine, and the
# AWS resources as AWS describes them.
#
#   deploy/evidence.sh <domain> [directory]     default local/evidence/<UTC time>
#
# Nothing is edited afterwards except that 12-digit account numbers are masked. SHA256SUMS
# covers every file. The suites use their own temporary databases and ports, not the live ones,
# but they share its one CPU. Env: AWS_REGION (ap-southeast-2). Needs bin/mina-admin locally
# only for nothing: tokens are made on the server (deploy/token.sh).
set -uo pipefail
cd "$(dirname "$0")/.."
[ $# -ge 1 ] || { sed -n '2,11p' "$0"; exit 2; }
DOMAIN=$1 OUT=${2:-local/evidence/$(date -u +%Y%m%dT%H%M%SZ)}
export AWS_REGION="${AWS_REGION:-ap-southeast-2}" AWS_PAGER=
mkdir -p "$OUT"
mask() { sed -E 's/(^|[^0-9a-f])[0-9]{12}([^0-9a-f]|$)/\1<account>\2/g'; }
ID=$(aws ec2 describe-instances --filters Name=tag:Name,Values=mina-server Name=instance-state-name,Values=running \
  --query 'Reservations[0].Instances[0].InstanceId' --output text) || exit 1
[ "$ID" != None ] || { echo "no running server" >&2; exit 1; }

on_server() {   # on_server <command>: its output; the status is the command's
  local cmd state
  cmd=$(aws ssm send-command --instance-ids "$ID" --document-name AWS-RunShellScript \
    --parameters "$(jq -nc --arg c "$1" '{commands:[$c],executionTimeout:["900"]}')" --query Command.CommandId --output text) || return 1
  while :; do
    state=$(aws ssm get-command-invocation --instance-id "$ID" --command-id "$cmd" --query Status --output text 2>/dev/null || echo Pending)
    case $state in Pending | InProgress | Delayed) sleep 4 ;; *) break ;; esac
  done
  aws ssm get-command-invocation --instance-id "$ID" --command-id "$cmd" --query StandardOutputContent --output text
  aws ssm get-command-invocation --instance-id "$ID" --command-id "$cmd" --query StandardErrorContent --output text
  [ "$state" = Success ]
}

summary="$OUT/SUMMARY.txt"
{
  echo "MINA: evidence from https://$DOMAIN, $(date -u '+%F %T UTC')"
  on_server 'cd /opt/mina-src && echo "commit   $(git -c safe.directory=/opt/mina-src rev-parse HEAD)"; echo "kernel   $(uname -r)"; echo "cpus     $(nproc)  $(lscpu | sed -n "s/^Model name: *//p")"; echo "memory   $(free -m | awk "/^Mem:/{print \$2}") MB"; echo "uptime  $(uptime -p)"'
  echo
  echo "test suites, run on the server:"
} 2>&1 | mask | tee "$summary"

failed=0
suite() {   # suite <name> <command run in /opt/mina-src>
  local log="$OUT/server-$1.log" result=passed
  { echo "\$ $2"; on_server "cd /opt/mina-src && export HOME=/root && $2 2>&1"; } >"$log.raw" || { result=FAILED; failed=1; }
  mask <"$log.raw" >"$log" && rm "$log.raw"
  printf '  %-10s %-7s %s\n' "$1" "$result" "$(grep -v '^[[:space:]]*$' "$log" | tail -1)" | tee -a "$summary"
}
suite unit     'tests/unit.sh'
suite contract 'tests/contract.sh'
suite seed     'tests/seed.sh'
suite assets   'tests/assets.sh'
suite proofs   'tests/proofs.sh'
suite diff     'tests/diff.sh'
suite plans    'tests/plans.sh'
suite backup   'tests/backup.sh'
suite crash    'node tests/crash.mjs 10'

echo "public site, checked from this machine:" | tee -a "$summary"
check() {   # check <what> <expected> <actual>
  local result=passed; [ "$2" = "$3" ] || { result=FAILED; failed=1; }
  printf '  %-7s %-44s expected %s, got %s\n' "$result" "$1" "$2" "$3" | tee -a "$summary"
}
code() { curl -s -m 30 -o /dev/null -w '%{http_code}' "$@"; }
for p in / /command/ /observatory/ /v1/health; do check "GET $p" 200 "$(code "https://$DOMAIN$p")"; done
check "plain HTTP redirects to HTTPS" 301 "$(code "http://$DOMAIN/")"
check "sync without a token" 401 "$(code "https://$DOMAIN/v1/sync?region=1")"
token=$(deploy/token.sh responder 1 1)
check "responder reads its own area" 200 "$(code -H "Authorization: Bearer $token" "https://$DOMAIN/v1/sync?region=1")"
check "responder reads another area" 403 "$(code -H "Authorization: Bearer $token" "https://$DOMAIN/v1/sync?region=2&after=0")"
check "responder reads server metrics" 403 "$(code -H "Authorization: Bearer $token" "https://$DOMAIN/v1/metrics")"
check "the server's own port from outside" 000 "$(curl -s -m 8 -o /dev/null -w '%{http_code}' "http://$DOMAIN:8080/v1/health")"
echo | openssl s_client -connect "$DOMAIN:443" -servername "$DOMAIN" 2>/dev/null |
  openssl x509 -noout -subject -issuer -dates >"$OUT/certificate.txt" 2>&1
curl -s -m 30 -D - -o /dev/null "https://$DOMAIN/" >"$OUT/headers.txt"
for i in $(seq 10); do curl -s -m 45 -o /dev/null -w "%{remote_ip} connect %{time_connect} tls %{time_appconnect} total %{time_total} s, status %{http_code}\n" "https://$DOMAIN/v1/health"; done >"$OUT/latency-from-here.txt"
admin=$(deploy/token.sh admin 1)
curl -s -m 30 -H "Authorization: Bearer $admin" "https://$DOMAIN/v1/metrics" | jq . >"$OUT/metrics.json"

aws_record() { local f="$OUT/aws-$1.json"; shift; aws "$@" --output json 2>&1 | mask >"$f"; }
aws_record instance ec2 describe-instances --instance-ids "$ID" \
  --query 'Reservations[0].Instances[0].{id:InstanceId,type:InstanceType,zone:Placement.AvailabilityZone,cores:CpuOptions.CoreCount,threadsPerCore:CpuOptions.ThreadsPerCore,state:State.Name,launched:LaunchTime,publicIp:PublicIpAddress,ipv6:Ipv6Address,tags:Tags}'
aws_record firewall ec2 describe-security-groups --filters Name=group-name,Values=mina-server --query 'SecurityGroups[0].IpPermissions'
aws_record alarms cloudwatch describe-alarms --alarm-name-prefix mina --query 'MetricAlarms[].{name:AlarmName,state:StateValue,metric:MetricName,threshold:Threshold}'
BUCKET="mina-backup-$(aws sts get-caller-identity --query Account --output text)-$AWS_REGION"
aws_record backups s3api list-objects-v2 --bucket "$BUCKET" --prefix backups/ --query 'Contents[].{key:Key,bytes:Size,at:LastModified}'
aws_record cpu cloudwatch get-metric-statistics --namespace AWS/EC2 --metric-name CPUUtilization --dimensions "Name=InstanceId,Value=$ID" \
  --start-time "$(date -u -d '-24 hour' +%FT%TZ)" --end-time "$(date -u +%FT%TZ)" --period 900 --statistics Average Maximum --query 'sort_by(Datapoints,&Timestamp)'

(cd "$OUT" && find . -type f ! -name SHA256SUMS | sort | xargs sha256sum >SHA256SUMS)
echo "evidence: $OUT ($([ $failed = 0 ] && echo all passed || echo SOMETHING FAILED))"
exit $failed
