# MINA

Infrastructure for when infrastructure fails.

MINA is an offline-first disaster communication system in development: one native C server on
Linux io_uring and SQLite, with its application layer specified in Lean 4 and generated into C.

**Status.** Live at <https://mina.shipped.live>. On one AWS vCPU with 2 GB the server held
**200,000** virtual users with every acknowledged report synced to disk (3 minutes), and
**250,000** for 5 minutes without syncing each commit, with no errors
([method, failures and caveats](bench/reports/aws/README.md)). The 300,000 target was not
reached. Synchronisation runs on native B-tree plans that are proved in Lean to equal the
reference SQL, with differential tests of the C against that SQL and against an executable Lean
oracle ([what is and is not proved](docs/PROOFS.md)). The server serves the citizen app (`/`),
the responder dashboard (`/command/`) and an engineering dashboard (`/observatory/`) itself;
offline features need HTTPS anywhere but on `localhost`. See
[docs/REPORT.md](docs/REPORT.md) and [docs/PENDING.md](docs/PENDING.md).

MINA is not a replacement for official emergency services.

## Requirements

- Linux with io_uring (6.1 or newer), x86-64
- A C compiler, `curl`, `unzip`, `sha256sum`
- Lean 4.35.0 through [elan](https://github.com/leanprover/elan); the version is pinned in
  `spec/lean-toolchain`
- For the tests: `sqlite3`, `jq`, `openssl`

## Build and test

```bash
./build.sh              # check the specification, generate C, compile the server and tool
tests/unit.sh           # runtime modules, under ASan and UBSan
tests/contract.sh       # exact responses, roles, transitions, sync, limits, framing
tests/seed.sh           # the synthetic data generator
tests/loadgen.sh        # the load generator's addresses and user numbering
tests/proofs.sh         # the theorems and the axioms they use
tests/diff.sh           # native read plans against the reference SQL
node tests/oracle.mjs   # every answer against the Lean oracle
tests/plans.sh          # no statement scans or sorts
tests/assets.sh         # serving a web application from memory
node tests/crash.mjs    # kill the server under load, check nothing acknowledged is lost
tests/backup.sh         # back up while writing, restore safely
tests/durability.sh     # what MINA_SYNC syncs (needs strace)
node tests/powerloss.mjs   # cut the power of a virtual machine under load (see its head)
tests/fuzz.sh 60        # fuzz the parsers under sanitizers
node tests/netfuzz.mjs  # fuzz the transport (after ./build.sh sanitize)
bench/micro.sh          # their cost, in process

./build.sh sanitize     # bin/mina-server-san, bin/mina-admin-san
MINA_BUILD=sanitize tests/assets.sh
MINA_ADMIN=$PWD/bin/mina-admin-san tests/contract.sh bin/mina-server-san
```

## Run

```bash
sqlite3 mina.db < gen/schema.sql
bin/mina-admin seed --events 10000 --regions 16 | sqlite3 mina.db     # optional synthetic data
export MINA_SECRET="$(openssl rand -hex 32)"
MINA_DB=mina.db bin/mina-server &

TOKEN="$(curl -s -X POST http://127.0.0.1:8080/v1/session | jq -r .token)"
curl -H "Authorization: Bearer $TOKEN" 'http://127.0.0.1:8080/v1/sync?region=1&limit=5'
bin/mina-admin token --sub 1 --role responder --regions 1,2          # responder token
```

| Variable | Default | |
|---|---|---|
| `MINA_DB` | required | a database with the schema applied |
| `MINA_SECRET` | required | token key, at least 32 bytes |
| `MINA_HOST` | `127.0.0.1` | there is no TLS: keep it on loopback or behind a TLS proxy |
| `MINA_PORT` | `8080` | |
| `MINA_IDLE_S` | `120` | seconds a connection may go without a request or progress |
| `MINA_FORCE_SQL` | unset | answer reads with the reference SQL instead of the native plans |
| `MINA_SYNC` | `normal` | `full` syncs at every commit, so acknowledged writes survive power loss, at some 6 ms of latency here. With `normal` a power cut loses recent ones, and clients can then miss new events: use `full` where power may fail |

After changing `spec/`, regenerate the checked-in copies with
`(cd spec && lake exe derive ../gen)`.

## API

All bodies are JSON. Every route except health and session needs `Authorization: Bearer`.

| Route | Answer |
|---|---|
| `GET /v1/health` | `{"status","db","uptime_s"}` |
| `POST /v1/session` | 201 `{"token","sub","exp"}`: a new citizen identity |
| `POST /v1/events` | 201 `{"seq","incident"}`; a retry: 200 with the same and `"duplicate":true` |
| `GET /v1/sync?region=R&after=C&limit=N` | `{"head","generation","events","next","more"}`; `N` up to 256; 409 `resync` if `C > head`; `generation` changes after a restore |
| `GET /v1/incidents/:id` | responders: summary and report; the reporter: summary |
| `GET /v1/metrics` | admins only: counters and histograms of the server |

A submission is `{"eid": 32 lowercase hex digits chosen by the client, "kind": k, ...}`:

| `kind` | Meaning | Who | Required | Optional |
|---|---|---|---|---|
| 1 | emergency report | anyone | `region`, `category` 1..5 | `body`, `lat`+`lon`, `at` |
| 2 | acknowledged | responder | `incident` | `at` |
| 3 | status update | responder | `incident`, `status` 2 or 3 | `at` |
| 4 | resolved | responder | `incident` | `at` |
| 5 | safety status | anyone | `region`, `status` 1 safe, 2 needs help | `body`, `lat`+`lon`, `at` |
| 6 | regional alert | responder | `region`, `body` | `at` |

Categories: 1 medical, 2 rescue, 3 evacuation, 4 food, 5 water. Incident status: 1 open,
2 acknowledged, 3 in progress, 4 resolved. `body` is at most 280 characters; `lat` and `lon` are
degrees times 100,000; `at` is the device's creation time in Unix seconds.

A synchronised event is the array
`[seq, kind, ts, incident, category, status, body, lat, lon, at]`. Citizens receive kinds 2, 3,
4 and 6, which never carry a report's text or location. Responders of the region also receive
reports and safety statuses.

## Build your own server on it

[docs/REUSING.md](docs/REUSING.md) explains how the Lean specification, the C generator and the
runtime fit together, with a worked example of adding a route.

## Backup and restore

```bash
tools/backup.sh mina.db backups/mina-$(date +%F-%H%M).db      # while the server runs
tools/restore.sh backups/<file> mina.db                       # with the server stopped
```

A restore keeps the replaced database aside, moves sequence numbers forward and gives the
database a new generation. A client that synchronises afterwards reads again from the start and
sends again, with the same event ids, whatever it had been told was stored. **What was accepted
after the backup from a device that never reconnects is lost.** Back up often, and copy backups
off the machine.

## Web app

Needs Node 22 and pnpm; the end-to-end test also needs Google Chrome.

```bash
cd frontend && pnpm install
pnpm test                      # outbox, sync and incident list, including a run against the server
pnpm --dir citizen dev         # development server; proxies /v1 to 127.0.0.1:8080
cd .. && ./build.sh web        # compile the three apps into bin/mina-server
cd frontend && pnpm --dir citizen e2e    # report offline, reconnect, delivered, resolved
pnpm --dir command e2e                   # sign in, work through incidents, publish an alert
pnpm --dir observatory e2e               # live measurements apart from recorded ones
```

With the `web` build, open `http://127.0.0.1:8080` to report, and
`http://127.0.0.1:8080/command/` to respond; the dashboard asks for a token from
`bin/mina-admin token --sub 1 --role responder --regions 1`. The Observatory at
`/observatory/` takes an admin token (`--role admin`). Browsers allow service workers and location
only on `localhost` or over HTTPS, so on a phone the app needs a TLS proxy in front of the server.

## Deploy on AWS

[deploy/README.md](deploy/README.md): one `t3.small` behind CloudFront, with backups to S3.
`bench/aws/fleet.sh` runs the load test with the generators on separate machines; each step
prints the address of a live Observatory on the server under test.

The citizen app is in English, Hindi and Marathi; the Hindi and Marathi wording has not yet
been checked by a second speaker.

## Layout

```
spec/      Lean specification and C generator
gen/       generated application layer, constants, schema and reference queries
runtime/   application-independent C: transport, HTTP, JSON, tokens, buffers, SQLite
tools/     mina-admin: offline tokens and synthetic data
tests/     unit, contract and seed tests, a kernel probe
bench/     load generator, single-machine and AWS benchmark runners
deploy/    AWS provisioning, system units, demonstration data
frontend/  shared sync engine, the citizen app, the responder dashboard and the Observatory
docs/      architecture, proofs, guide to reusing the Lean pipeline, plan, measurements
```

## Benchmarks

```bash
bench/mina.sh 10000 20 90 20          # MINA workload on a fresh seeded database

cc -O2 -pthread -DWORKLOAD='"workload_health.h"' -Ibench -o bin/loadgen bench/loadgen.c
MINA_DB=mina.db MINA_SECRET="$(openssl rand -hex 32)" MINA_PORT=3000 \
  bench/run.sh bin/loadgen 10000 20 60 25 -- bin/mina-server
```

Needs unprivileged user namespaces, a systemd user session and `jq`. Loopback results from one
machine are not comparable with a two-machine measurement.
