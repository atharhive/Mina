# Load tests on AWS, 2026-11-28/29

One server under test and two load generators in one availability zone of `ap-southeast-2`,
run with `bench/aws/fleet.sh`. Times are UTC.

| | |
|---|---|
| Server | `t3.small`, CPU options 1 core × 1 thread, 1,906 MB, standard CPU credits, Ubuntu 24.04, kernel `7.0.0-1018-aws`, database on gp3 |
| Program | built on the always-on server at commit `0870be5`; archive and binary checksums in each `credits.txt` |
| Generators | 2 × `c7i-flex.large` |
| Traffic | `bench/workload_mina.h`: about 0.1 requests per second per user, 200,000 events at the start; plain HTTP over the private network, no TLS |
| Delay | measured by the generators, request to answer, inside the data centre |

## Runs that pass

| Users | Hold | `MINA_SYNC` | Requests/s (offered) | Errors | p50 | p99 | Worst | CPU | Server memory, peak | Events stored = acknowledged | Directory |
|---:|---:|---|---:|---:|---:|---:|---:|---:|---:|---:|---|
| 1,000 | 60 s | full | 100 (100) | 0 | 1.1 ms | 5.1 ms | 17 ms | 3.1 % | 42 MB | 248 | `20261128T181333Z-1000` |
| 10,000 | 90 s | full | 1,000 (1,000) | 0 | 0.9 ms | 5.6 ms | 24 ms | 7.6 % | 87 MB | 3,623 | `20261128T181708Z-10000` |
| 50,000 | 120 s | full | 5,000 (5,000) | 0 | 1.9 ms | 11.5 ms | 79 ms | 17.6 % | 246 MB | 24,254 | `20261128T182134Z-50000` |
| 100,000 | 150 s | full | 10,004 (10,000) | 0 | 6.0 ms | 22.5 ms | 121 ms | 29.1 % | 445 MB | 63,566 | `20261128T182705Z-100000` |
| **200,000** | 180 s | **full** | 20,007 (20,000) | 0 | 9.6 ms | 430 ms | 750 ms | 49.2 % | 887 MB | 168,884 | `20261128T192237Z-200000` |
| **250,000** | **300 s** | normal | 25,012 (25,000) | 0 | 3.0 ms | 504 ms | 1,057 ms | 78.9 % | 1,222 MB | 312,975 | `20261128T194032Z-250000` |

In both bold rows every connection was open for the whole hold and the database passed its
integrity check. `normal` does not sync at every commit: a power cut can lose recently
acknowledged events. 250,000 was not run with `full`.

## A later run, 2026-11-30

`bench/aws/fleet.sh step 250000 180 180 20` on a fresh server and generators of the same types.
Server CPU credits before the step: 0.50.

| Users | Hold | `MINA_SYNC` | Requests/s (offered) | Errors | p50 | p99 | Worst | CPU | Server memory, peak | Events stored = acknowledged | Directory |
|---:|---:|---|---:|---:|---:|---:|---:|---:|---:|---:|---|
| 250,000 | 180 s | normal | 25,063 (25,000) | 0 | 1.4 ms | 21 ms | 288 ms | 56.3 % | 1,186 MB | 219,492 | `20261130T172856Z-250000` |

The delays are much lower than in the 250,000 run of 28 November. The cause was not
investigated: it is one run, with a shorter hold.

## Runs whose delays are not valid

Three earlier runs at 200,000 (`183422Z`, `184351Z`, `185158Z`) had no errors but showed a 99th
percentile of 6.4 to 6.8 s. The cause was the **load generator**: with three source addresses,
connecting slowed to a crawl once half of each port range was taken, just past 96,000
connections per generator, and a thread ran at 99 %. With ten addresses per generator the
thread stayed near 5 % and the percentile fell to 0.43 s. A first guess, disk syncing, was
tested (the `185158Z` run, `normal`) and did not explain it.

## 300,000: not sustained

| Attempt | Configuration | Outcome |
|---|---|---|
| 1 | as shipped | server killed for lack of memory at about 242,000 connections, with about 400 MB free but reserved by the kernel for kexec handover |
| 2 | `kho=off`, ten addresses per generator | **all 300,000 connected**, killed about 8 s later |
| 3 | also `server-memory.sh` | **all 300,000 connected**, killed about 8 s later |

At the end about 1.5 GB was kernel memory for the connections (TCP sockets, files, io_uring
requests). Logs and what the console showed: `failures-300000/`. All used `normal`.

## Configuration changes, in order

1. From the second 200,000 run: more readings in the timeline.
2. After attempt 1 (18:53 onwards): the server booted with `kho=off`; generators with ten
   addresses.
3. From 19:15: `server-memory.sh` (lower kernel free reserve, unneeded services stopped).

The 100,000-user and smaller runs were made **before** changes 2 and 3; the two bold rows after
all of them.

## Reading the files

- `summary.json`: `commit` is the checkout of the scripts, not of the server program.
  `kernel_oom_lines` and `ec2_network_allowance` are counted **since the machine booted**: non-zero
  values in the last two runs include the failed 300,000 attempts. The packet-rate allowance
  (`pps_allowance_exceeded`) did rise during the day and is a likely limit to examine next.
- CPU credits were nearly spent during the 250,000 run (0.5 left at 19:36); throughput stayed on
  target to its end.
- `SHA256SUMS` covers each run's files.
