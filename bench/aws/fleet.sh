#!/usr/bin/env bash
# The benchmark on AWS: one server under test and load generators in one subnet.
# CREATES PAID RESOURCES. The machines terminate themselves after MAX_HOURS even if forgotten.
#
#   bench/aws/fleet.sh up                       launch and wait until all are built
#   bench/aws/fleet.sh step <users> <ramp_s> <hold_s> <rampdown_s>
#   bench/aws/fleet.sh watch                    during a step, from a second terminal: live figures
#                                               (a step also prints the address of the live
#                                               Observatory of the server under test)
#   bench/aws/fleet.sh down                     terminate them and delete the security group
#   bench/aws/fleet.sh status                   what is running
#
# A step appends one JSON line to bench/reports/aws-steps.jsonl and keeps its evidence in
# bench/reports/aws/<time>-<users>/: what every machine printed, the server's log, a timeline,
# the instances as AWS describes them, and checksums. Env: AWS_REGION (ap-southeast-2),
# GENERATORS (2: with ten addresses each; a load generator slows to a crawl once half the
# ports of its addresses are taken, so that is up to about 320,000 connections each; 8 vCPUs
# in all beside the always-on server), GEN_TYPE (c7i-flex.large), MAX_HOURS (2), REPO, COMMIT
# (HEAD, must be pushed), EVENTS, REGIONS, MINA_SYNC (full), SERVER_TYPE (t3.small). Needs the
# instance profile made by deploy/aws-provision.sh.
#
# With BINARY=live (the default for a t3 server) the server under test does not build: it gets
# the program built on the always-on server, whose checksum every step records.
#
# A t3 server runs with "standard" CPU credits (this account is refused "unlimited"): it starts
# with none and earns 24 an hour. A step is refused until there is a credit for every minute of
# it, because a server that runs out is slowed to a fifth of a core and measures nothing.
set -euo pipefail
cd "$(dirname "$0")/../.."
export AWS_REGION="${AWS_REGION:-ap-southeast-2}" AWS_PAGER=
GEN_TYPE=${GEN_TYPE:-c7i-flex.large} SERVER_TYPE=${SERVER_TYPE:-t3.small} MAX_HOURS=${MAX_HOURS:-2} GENERATORS=${GENERATORS:-2}
REPO="${REPO:-https://github.com/atharhive/Mina.git}"
EVENTS=${EVENTS:-200000} REGIONS=${REGIONS:-64} SYNC=${MINA_SYNC:-full}

ids() {   # ids <role> [field]
  aws ec2 describe-instances --filters "Name=tag:mina-bench,Values=$1" Name=instance-state-name,Values=pending,running \
    --query "Reservations[].Instances[].${2:-InstanceId}" --output text | tr '\t' '\n' | sort
}

# remote <instance> <command>: run it as root, print its output, fail if it fails
send() {
  aws ssm send-command --instance-ids "$1" --document-name AWS-RunShellScript --timeout-seconds 120 \
    --parameters "$(jq -nc --arg c "$2" '{commands:[$c], executionTimeout:["3600"]}')" --query Command.CommandId --output text
}
receive() {   # receive <instance> <command id>
  local state
  while :; do
    state=$(aws ssm get-command-invocation --instance-id "$1" --command-id "$2" --query Status --output text 2>/dev/null || echo Pending)
    case $state in Pending | InProgress | Delayed) sleep 5 ;; *) break ;; esac
  done
  aws ssm get-command-invocation --instance-id "$1" --command-id "$2" --query StandardOutputContent --output text
  [ "$state" = Success ] || {
    aws ssm get-command-invocation --instance-id "$1" --command-id "$2" --query StandardErrorContent --output text >&2
    return 1
  }
}
remote() { receive "$1" "$(send "$1" "$2")"; }

launch() {   # launch <role> <count> <type> <extra run-instances arguments>
  local role=$1 count=$2 type=$3; shift 3
  local userdata; userdata=$(mktemp)
  cat >"$userdata" <<EOF
#!/bin/bash
exec >/var/log/mina-setup.log 2>&1
set -eux
export HOME=/root
shutdown -h +$((MAX_HOURS * 60))
apt-get update -q && DEBIAN_FRONTEND=noninteractive apt-get install -yq git
git clone '$REPO' /opt/mina-src
cd /opt/mina-src && git checkout -q '$COMMIT' && PREBUILT_URL='${PREBUILT_URL:-}' PREBUILT_SHA256='${PREBUILT_SHA256:-}' bench/aws/node-setup.sh $role
EOF
  aws ec2 run-instances --count "$count" --image-id "$AMI" --instance-type "$type" \
    --iam-instance-profile Name=mina-server --instance-initiated-shutdown-behavior terminate \
    --block-device-mappings 'DeviceName=/dev/sda1,Ebs={VolumeSize=20,VolumeType=gp3,DeleteOnTermination=true}' \
    --metadata-options HttpTokens=required --monitoring Enabled=true --user-data "file://$userdata" \
    --tag-specifications "ResourceType=instance,Tags=[{Key=Name,Value=mina-bench-$role},{Key=mina-bench,Value=$role},{Key=project,Value=mina}]" \
    "$@" --query 'Instances[].InstanceId' --output text
  rm -f "$userdata"
}

case ${1:-} in
  up)
    COMMIT="${COMMIT:-$(git rev-parse HEAD)}"
    git ls-remote "$REPO" | grep -q "^$COMMIT" || { echo "push commit $COMMIT first" >&2; exit 1; }
    [ -z "$(ids server)$(ids generator)" ] || { echo "a fleet is already running: $0 down" >&2; exit 1; }
    AMI=$(aws ssm get-parameter --name /aws/service/canonical/ubuntu/server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id --query Parameter.Value --output text)
    VPC=$(aws ec2 describe-vpcs --filters Name=is-default,Values=true --query 'Vpcs[0].VpcId' --output text)
    # one availability zone for all of them, one that offers both instance types
    ZONE=$(comm -12 \
      <(aws ec2 describe-instance-type-offerings --location-type availability-zone --filters "Name=instance-type,Values=$SERVER_TYPE" --query 'InstanceTypeOfferings[].Location' --output text | tr '\t' '\n' | sort) \
      <(aws ec2 describe-instance-type-offerings --location-type availability-zone --filters "Name=instance-type,Values=$GEN_TYPE" --query 'InstanceTypeOfferings[].Location' --output text | tr '\t' '\n' | sort) | head -1)
    SUBNET=$(aws ec2 describe-subnets --filters "Name=vpc-id,Values=$VPC" "Name=availability-zone,Values=$ZONE" Name=default-for-az,Values=true --query 'Subnets[0].SubnetId' --output text)
    # EC2 tracks every connection against a per-instance limit unless the rules admit the traffic
    # from anywhere in both directions. Hence open rules, on short-lived machines with synthetic
    # data and SSH switched off.
    group() {   # group <name> <from port> <to port>
      local id; id=$(aws ec2 describe-security-groups --filters "Name=group-name,Values=$1" "Name=vpc-id,Values=$VPC" --query 'SecurityGroups[0].GroupId' --output text)
      if [ "$id" = None ]; then
        id=$(aws ec2 create-security-group --group-name "$1" --description "MINA benchmark, temporary" --vpc-id "$VPC" --query GroupId --output text)
        aws ec2 authorize-security-group-ingress --group-id "$id" --protocol tcp --port "$2-$3" --cidr 0.0.0.0/0 >/dev/null
      fi
      echo "$id"
    }
    SGS=$(group mina-bench-server 3000 3000) SGG=$(group mina-bench-generator 0 65535)
    BINARY=${BINARY:-$([[ $SERVER_TYPE == t* ]] && echo live || echo build)}
    PREBUILT_URL= PREBUILT_SHA256=
    if [ "$BINARY" = live ]; then
      live=$(aws ec2 describe-instances --filters Name=tag:Name,Values=mina-server Name=instance-state-name,Values=running --query 'Reservations[0].Instances[0].InstanceId' --output text)
      [ "$live" != None ] || { echo "no always-on server to take the program from: BINARY=build" >&2; exit 1; }
      object="s3://mina-backup-$(aws sts get-caller-identity --query Account --output text)-$AWS_REGION/backups/bench/mina-bin.tgz"
      echo "== taking the program from the always-on server"
      built=$(remote "$live" "set -e; . /etc/mina/backup.env; tar -C /opt/mina/bin -czf /tmp/mina-bin.tgz mina-server mina-admin; aws s3 cp --region $AWS_REGION --only-show-errors /tmp/mina-bin.tgz $object; sha256sum /tmp/mina-bin.tgz | cut -d' ' -f1; cd /opt/mina-src && git -c safe.directory=/opt/mina-src rev-parse --short HEAD")
      PREBUILT_SHA256=$(sed -n 1p <<<"$built")
      echo "built at commit $(sed -n 2p <<<"$built"), sha256 $PREBUILT_SHA256"
      PREBUILT_URL=$(aws s3 presign "$object" --expires-in 3600)
    fi
    echo "== launching in $ZONE; they terminate by themselves after $MAX_HOURS h"
    credits=(); [[ $SERVER_TYPE != t* ]] || credits=(--credit-specification CpuCredits=standard)
    launch server 1 "$SERVER_TYPE" --cpu-options CoreCount=1,ThreadsPerCore=1 "${credits[@]}" \
      --network-interfaces "DeviceIndex=0,SubnetId=$SUBNET,Groups=$SGS,AssociatePublicIpAddress=true"
    launch generator $GENERATORS "$GEN_TYPE" \
      --network-interfaces "DeviceIndex=0,SubnetId=$SUBNET,Groups=$SGG,AssociatePublicIpAddress=true,SecondaryPrivateIpAddressCount=9" ||
      { echo "generators failed to launch; run '$0 down'" >&2; exit 1; }
    for id in $(ids server) $(ids generator); do
      echo "== waiting for $id"
      aws ec2 wait instance-status-ok --instance-ids "$id"
      remote "$id" 'for i in $(seq 170); do [ -f /run/mina-ready ] && exit 0; grep -q "scripts-user.*FAIL\|Failed to run module" /var/log/cloud-init.log && break; sleep 10; done; tail -40 /var/log/mina-setup.log >&2; exit 1'
    done
    # The image's kernel keeps about 400 MB of a 2 GB machine for handing memory to a new kernel
    # (KHO). Sockets cannot use it: a server ran out at 242,000 connections with it reserved.
    server=$(ids server)
    echo "== rebooting the server without the kernel's handover reservation"
    deadline=$(($(date +%s) + MAX_HOURS * 3600 - 600))
    remote "$server" 'echo "GRUB_CMDLINE_LINUX_DEFAULT=\"\$GRUB_CMDLINE_LINUX_DEFAULT kho=off\"" >/etc/default/grub.d/90-mina-bench.cfg && update-grub >/dev/null 2>&1'
    aws ec2 reboot-instances --instance-ids "$server"
    sleep 45
    for _ in $(seq 40); do [ "$(remote "$server" 'grep -q kho=off /proc/cmdline && echo yes' 2>/dev/null)" = yes ] && break; sleep 8; done
    # the reboot cancelled the machine's own end: set it again
    left=$(((deadline - $(date +%s)) / 60))
    remote "$server" "grep -q kho=off /proc/cmdline && shutdown -h +$((left > 1 ? left : 1))"
    remote "$server" "cd /opt/mina-src && bench/aws/server-memory.sh"
    # one page in the console for the run: AWS's own figures once a minute, and the server's
    # timeline, which "step" uploads when it ends (so that publishing costs the server nothing)
    server=$(ids server) gens=$(ids generator | jq -Rsc 'split("\n") | map(select(length > 0))')
    aws cloudwatch put-dashboard --dashboard-name mina-bench --dashboard-body "$(jq -nc --arg s "$server" --argjson g "$gens" --arg r "$AWS_REGION" '
      def w($x; $y; $title; $period; $m): {type:"metric",x:$x,y:$y,width:12,height:6,properties:{title:$title,region:$r,period:$period,stat:"Average",metrics:$m}};
      def ec2($name): [["AWS/EC2",$name,"InstanceId",$s,{label:"server"}]] + [$g | to_entries[] | ["AWS/EC2",$name,"InstanceId",.value,{label:"generator \(.key + 1)"}]];
      {widgets:[
        w(0;0;"Open sockets on the server";60;[["MINA/Bench","Sockets"]]),
        w(12;0;"Server CPU, % of one core (measured on the server)";60;[["MINA/Bench","ServerCpuPercent"]]),
        w(0;6;"Server memory used, MB";60;[["MINA/Bench","MemoryUsedMB"]]),
        w(12;6;"CPU % (EC2)";60;ec2("CPUUtilization")),
        w(0;12;"Packets received (EC2)";60;ec2("NetworkPacketsIn")),
        w(12;12;"Server CPU credits";300;[["AWS/EC2","CPUCreditBalance","InstanceId",$s]])]}')" >/dev/null
    echo "ready: https://$AWS_REGION.console.aws.amazon.com/cloudwatch/home?region=$AWS_REGION#dashboards/dashboard/mina-bench" ;;

  step)
    [ $# = 5 ] || { sed -n '2,28p' "$0"; exit 2; }
    USERS=$2 RAMP=$3 HOLD=$4 DOWN=$5
    SERVER=$(ids server); mapfile -t GENS < <(ids generator)
    [ -n "$SERVER" ] && [ ${#GENS[@]} = $GENERATORS ] || { echo "the fleet is not complete: $0 status" >&2; exit 1; }
    IP=$(ids server PrivateIpAddress)
    kind=$(ids server InstanceType)
    balance=null
    if [[ $kind == t* ]]; then
      balance=$(aws cloudwatch get-metric-statistics --namespace AWS/EC2 --metric-name CPUCreditBalance --dimensions "Name=InstanceId,Value=$SERVER" \
        --start-time "$(date -u -d '-20 min' +%FT%TZ)" --end-time "$(date -u +%FT%TZ)" --period 300 --statistics Average \
        --query 'sort_by(Datapoints,&Timestamp)[-1].Average' --output text)
      [ "$balance" != None ] || balance=0
      need=$(((RAMP + HOLD + DOWN + 59) / 60))
      if awk -v b="$balance" -v n="$need" 'BEGIN{exit !(b < n)}' && [ -z "${FORCE:-}" ]; then
        echo "the server has $balance CPU credits and this step needs $need: wait about $(awk -v b="$balance" -v n="$need" 'BEGIN{printf "%d", (n - b) * 2.5 + 1}') minutes (or FORCE=1)" >&2
        exit 1
      fi
    fi
    echo "== server $kind, CPU credits before the step: $balance"
    # given beforehand (DEMO_SECRET), a viewer can have the step's token before it starts
    SECRET=${DEMO_SECRET:-$(head -c 32 /dev/urandom | od -An -tx1 | tr -d ' \n')}
    cd_="cd /opt/mina-src && export HOME=/root && git config --global --add safe.directory /opt/mina-src"
    echo "== seeding and starting the server"
    remote "$SERVER" "$cd_ && EVENTS=$EVENTS REGIONS=$REGIONS MINA_SYNC=$SYNC bench/aws/server-step.sh start $SECRET"
    # the server under test shows itself: its Observatory, over plain HTTP, for this step's key
    # (only a program built with the web applications, as the always-on server's is, has one)
    echo "== watch it live: http://$(ids server PublicIpAddress):3000/observatory/"
    echo "   admin token for this step: $(remote "$SERVER" "$cd_ && MINA_SECRET=$SECRET bin/mina-admin token --sub 1 --role admin --ttl 3600")"
    per=$((USERS / GENERATORS))
    cmds=()
    for i in "${!GENS[@]}"; do
      n=$per; [ "$i" = 0 ] && n=$((USERS - per * (GENERATORS - 1)))
      cmds+=("$(send "${GENS[$i]}" "cd /opt/mina-src && ulimit -n 1048576 && { bench/aws/gen-sample.sh /var/log/mina-gen-timeline.csv >/dev/null 2>&1 & s=\$!; MINA_UID_BASE=$(((i + 1) * 10000000)) bin/loadgen-mina $IP 3000 $n $RAMP $HOLD $DOWN 2 \"\$(cat /run/mina-sources)\" $SECRET:$EVENTS:$REGIONS; r=\$?; kill \$s; exit \$r; }")")
    done
    echo "== $USERS users: ramp $RAMP s, hold $HOLD s"
    measured=$(remote "$SERVER" "$cd_ && MINA_SYNC=$SYNC bench/aws/server-step.sh measure $RAMP $HOLD")
    run=bench/reports/aws/$(date -u +%Y%m%dT%H%M%SZ)-$USERS
    mkdir -p "$run"
    for i in "${!GENS[@]}"; do receive "${GENS[$i]}" "${cmds[$i]}" >"$run/generator-$((i + 1)).log"; done
    results=$(cat "$run"/generator-*.log | grep '^{' | jq -sc .)
    for i in "${!GENS[@]}"; do remote "${GENS[$i]}" "cat /var/log/mina-gen-timeline.csv" >"$run/generator-$((i + 1))-timeline.csv"; done
    stopped=$(remote "$SERVER" "$cd_ && EVENTS=$EVENTS bench/aws/server-step.sh stop")
    remote "$SERVER" "cat /var/log/mina-bench-timeline.csv" >"$run/timeline.csv"
    remote "$SERVER" "tail -c 20000 /var/log/mina-bench.log" >"$run/server.log"
    remote "$SERVER" "head -c 23000 /var/log/mina-bench-metrics.json" >"$run/server-metrics.json"
    aws ec2 describe-instances --filters Name=tag-key,Values=mina-bench Name=instance-state-name,Values=running \
      --query 'Reservations[].Instances[].{id:InstanceId,type:InstanceType,zone:Placement.AvailabilityZone,cores:CpuOptions.CoreCount,threads:CpuOptions.ThreadsPerCore,launched:LaunchTime,image:ImageId}' >"$run/instances.json"
    printf 'server CPU credits before: %s\nserver program: %s\n' "$balance" "$(remote "$SERVER" 'cat /opt/mina-src/bin/ORIGIN 2>/dev/null || echo built on this machine; sha256sum /opt/mina-src/bin/mina-server')" >"$run/credits.txt"
    printf 'command: bench/aws/fleet.sh step %s %s %s %s\nrepository: %s\nregion: %s\nfinished: %s\nmeasured on server: %s\nserver at end: %s\n' \
      "$USERS" "$RAMP" "$HOLD" "$DOWN" "$REPO" "$AWS_REGION" "$(date -u +%FT%TZ)" "$measured" "$stopped" >"$run/run.txt"
    jq -nc --argjson g "$results" --argjson m "$measured" --argjson s "$stopped" --arg date "$(date -u +%FT%TZ)" --arg region "$AWS_REGION" --arg gen "$GEN_TYPE" '
      def total(f): [$g[] | f] | add;
      {date: $date, region: $region, generators: "\($g | length) x \($gen)",
       users: total(.users), ramp_s: $g[0].ramp_s, hold_s: $g[0].hold_s,
       open_conns_min_in_hold: total(.open_conns_min_in_hold),
       nominal_rps: total(.nominal_rps), achieved_rps: total(.achieved_rps),
       errors_in_hold: total(.errors_in_hold), errors: (reduce $g[].errors as $e ({}; reduce ($e | to_entries[]) as $x (.; .[$x.key] += $x.value))),
       unexpected_answers: total(.workload.unexpected),
       p50_ms_worst: ([$g[].p50_ms] | max), p99_ms_worst: ([$g[].p99_ms] | max), max_ms: ([$g[].max_ms] | max),
       new_events_acknowledged: total(.workload.new_events_acknowledged)} + $m + $s + {per_generator: $g}
      | .events_stored = .events_at_end - .events_at_start' >"$run/summary.json.tmp"
    jq . "$run/summary.json.tmp" >"$run/summary.json" && jq -c . "$run/summary.json.tmp" >>bench/reports/aws-steps.jsonl && rm "$run/summary.json.tmp"
    (cd "$run" && sha256sum generator-*.log generator-*-timeline.csv timeline.csv server.log instances.json run.txt credits.txt summary.json server-metrics.json >SHA256SUMS)
    bench/aws/publish.sh "$run/timeline.csv" || echo "the timeline was not published to CloudWatch" >&2
    jq 'del(.per_generator)' "$run/summary.json"
    echo "evidence: $run" ;;

  watch)
    SERVER=$(ids server); [ -n "$SERVER" ] || { echo "no benchmark server: $0 status" >&2; exit 1; }
    echo "utc       sockets  tcp-MB  server-cpu%  machine-cpu%  used-MB   (Ctrl+C to stop)"
    while :; do
      remote "$SERVER" 'systemctl is-active -q mina-bench-sample && tail -n 1 /var/log/mina-bench-timeline.csv || echo idle' |
        awk -F, '/^[0-9]/{printf "%s  %7d  %6d  %11d  %12d  %7d\n", $1, $2, $3, $4, $5, $6} /^idle/{print "(no step is running)"}'
      sleep 3
    done ;;

  down)
    all="$(ids server) $(ids generator)"
    if [ -n "${all// /}" ]; then
      aws ec2 terminate-instances --instance-ids $all >/dev/null
      aws ec2 wait instance-terminated --instance-ids $all
    fi
    for g in mina-bench-server mina-bench-generator; do
      id=$(aws ec2 describe-security-groups --filters "Name=group-name,Values=$g" --query 'SecurityGroups[0].GroupId' --output text)
      [ "$id" = None ] || aws ec2 delete-security-group --group-id "$id" >/dev/null
    done
    left="$(ids server)$(ids generator)"
    [ -z "$left" ] && echo "no benchmark machine is running" || { echo "still running: $left" >&2; exit 1; } ;;

  status)
    aws ec2 describe-instances --filters Name=tag-key,Values=mina-bench Name=instance-state-name,Values=pending,running,stopping,stopped \
      --query 'Reservations[].Instances[].[InstanceId,Tags[?Key==`mina-bench`]|[0].Value,InstanceType,State.Name,LaunchTime]' --output table ;;
  *) sed -n '2,28p' "$0"; exit 2 ;;
esac
