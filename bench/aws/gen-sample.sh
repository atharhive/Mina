#!/usr/bin/env bash
# One line every 5 s about a load generator, until killed: is a slow answer its own doing?
#   bench/aws/gen-sample.sh <output.csv>
# busiest_thread_pct near 100 means the generator itself cannot keep up; the TCP columns are
# what happened in the interval on this machine.
set -uo pipefail
out=${1:?output file}
dev=$(ip -o -4 route show default | awk '{print $5; exit}')
hz=$(getconf CLK_TCK)
counters() {
  nstat -asz TcpRetransSegs TcpExtTCPTimeouts | awk '/^Tcp/{print $2}'
  cat "/sys/class/net/$dev/statistics/rx_dropped"
}
ticks() { local pid; pid=$(pgrep -n loadgen-mina) || return 0; for t in /proc/"$pid"/task/*/stat; do awk '{print FILENAME, $14 + $15}' "$t" 2>/dev/null; done; }
echo "utc,tcp_sockets,busiest_thread_pct,machine_used_mb,tcp_retrans,tcp_timeouts,rx_dropped" >"$out"
mapfile -t was < <(counters); before=$(ticks); at=$(date +%s%N)
while sleep 5; do
  mapfile -t is < <(counters); now=$(ticks); at1=$(date +%s%N)
  busiest=$(awk -v ns=$((at1 - at)) -v hz="$hz" 'NR == FNR {a[$1] = $2; next} ($1 in a) {p = ($2 - a[$1]) / hz / (ns / 1e9) * 100; if (p > m) m = p} END {printf "%d", m}' <(echo "$before") <(echo "$now"))
  echo "$(date -u +%FT%TZ),$(awk '$1=="TCP:"{print $3}' /proc/net/sockstat),$busiest,$(awk '/^MemTotal/{t=$2} /^MemAvailable/{a=$2} END{print int((t-a)/1024)}' /proc/meminfo),$((is[0] - was[0])),$((is[1] - was[1])),$((is[2] - was[2]))" >>"$out"
  was=("${is[@]}") before=$now at=$at1
done
