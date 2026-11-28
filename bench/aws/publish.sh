#!/usr/bin/env bash
# Puts a step's timeline (timeline.csv, as the server wrote it) into CloudWatch, namespace
# MINA/Bench, for the dashboard "mina-bench". Env: AWS_REGION (ap-southeast-2).
#
#   bench/aws/publish.sh <timeline.csv> [--print]     --print: show the data, send nothing
set -euo pipefail
[ $# -ge 1 ] || { sed -n '2,5p' "$0"; exit 2; }
export AWS_REGION="${AWS_REGION:-ap-southeast-2}" AWS_PAGER=
# columns: utc,tcp_sockets,tcp_buffers_mb,server_cpu_pct,machine_cpu_busy_pct,machine_used_mb
# CloudWatch takes at most 1000 values a request
batches=$(jq -Rsc '
  [split("\n")[] | select(test("^[0-9]{4}-")) | split(",") | . as $r |
    {MetricName: "Sockets", Value: ($r[1] | tonumber), Unit: "Count"},
    {MetricName: "ServerCpuPercent", Value: ($r[3] | tonumber), Unit: "Percent"},
    {MetricName: "MemoryUsedMB", Value: ($r[5] | tonumber), Unit: "Megabytes"} | . + {Timestamp: $r[0]}]
  | . as $all | range(0; length; 900) | $all[.:. + 900]' "$1")
[ -n "$batches" ] || { echo "no measurements in $1" >&2; exit 1; }
if [ "${2:-}" = --print ]; then echo "$batches"; exit 0; fi
while IFS= read -r batch; do
  aws cloudwatch put-metric-data --namespace MINA/Bench --metric-data "$batch"
done <<<"$batches"
