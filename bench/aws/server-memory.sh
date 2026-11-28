#!/usr/bin/env bash
# Memory a server dedicated to MINA does not need to hold back, run as root once after boot:
#   bench/aws/server-memory.sh
# The kernel's free reserve and its boosting are lowered (together they kept about 140 MB free
# on a 2 GB machine) and services this machine has no use for are stopped. Together with
# kho=off (fleet.sh) this is part of the configuration every result is measured with.
set -euo pipefail
sysctl -qw vm.watermark_boost_factor=0 vm.min_free_kbytes=16384 vm.vfs_cache_pressure=200
for s in multipathd.socket multipathd unattended-upgrades networkd-dispatcher udisks2 polkit ModemManager packagekit fwupd apport rsyslog cron atd; do
  systemctl stop "$s" 2>/dev/null || true
done
sync && echo 3 >/proc/sys/vm/drop_caches
awk '/^(MemTotal|MemAvailable)/{print $1, int($2/1024), "MB"}' /proc/meminfo
