# MINA

**Offline-first disaster communication.** One native C server on Linux `io_uring` and SQLite, with its application layer specified in Lean 4 and generated into C. Reports survive the network; acknowledgements survive the power cut.

[![Live](https://img.shields.io/badge/live-mina.shipped.live-1d5f73?style=flat-square&labelColor=1f1b16)](https://mina.shipped.live)
![Runtime](https://img.shields.io/badge/runtime-C%20and%20io__uring-1f1b16?style=flat-square&labelColor=f6f1e8)
![Specification](https://img.shields.io/badge/spec-Lean%204.35-1f1b16?style=flat-square&labelColor=f6f1e8)
![Load](https://img.shields.io/badge/load-250k%20users%20on%201%20vCPU-a8201a?style=flat-square&labelColor=1f1b16)
![Licence](https://img.shields.io/badge/licence-AGPL--3.0-a8201a?style=flat-square&labelColor=f6f1e8)
![Response](https://img.shields.io/badge/maintainer%20response-24h-1d6b41?style=flat-square&labelColor=f6f1e8)
[![CI](https://github.com/atharhive/Mina/actions/workflows/ci.yml/badge.svg)](https://github.com/atharhive/Mina/actions/workflows/ci.yml)

![MINA: offline-first disaster communication](assets/images/banner.svg)

Try it at **<https://mina.shipped.live>**. Report an emergency at `/`, respond at `/command/`, watch the server at `/observatory/`.

```bash
git clone https://github.com/atharhive/Mina.git && cd Mina && ./build.sh && tests/unit.sh
```

The first build downloads the pinned Lean toolchain and the SQLite amalgamation, then checks the
proofs; allow five to ten minutes on a laptop.

MINA is a research system in development, not a replacement for official emergency services. It has no independent review and no field testing yet.

## The problem

In a disaster the network is the first thing to fail, and the last thing to come back. Apps that assume a live connection lose the report, duplicate it on retry, or show a responder a stale map. MINA takes the opposite position: the device owns the report until the server confirms it, and the server owns the acknowledgement until the disk confirms it.

<details>
<summary><b>What that means in practice</b></summary>

- A report is written to the phone's local database first, with a client-chosen 16-byte event id. It can be filed with no signal at all.
- Synchronisation is resumable and idempotent. Reconnecting, retrying, or replaying the outbox cannot create a second incident or lose a page.
- A responder's acknowledgement, status change, or resolution is itself an append-only event, so the reporter sees it as soon as the phone reconnects.
- Citizen traffic never carries a report's text or location: public events are kinds 2, 3, 4 and 6 only.
- A restore moves sequence numbers forward and changes the database generation, so clients resynchronise from the start and resend with the same event ids instead of silently missing events.
- `MINA_SYNC=full` syncs at every commit, which is what makes an acknowledged write survive a power cut.

</details>

## Measured

| Target | Result |
|---|---|
| One server, one vCPU, 2 GB | `t3.small`, one thread, 1,906 MB |
| Concurrent users | **200,000** for 3 minutes with every acknowledgement synced (`full`), **250,000** for 5 minutes (`normal`), both with no errors |
| 300,000 users | **Not reached.** All 300,000 connected twice; the 2 GB machine ran out of memory seconds later |
| Throughput | about 25,000 requests/s offered and served at 250,000 users; the maximum was not measured |
| Duplicate or lost acknowledged events | none in any test, including forced crashes and simulated power cuts under `full` |
| Lighthouse performance | 100 for all three applications, simulated mobile, same machine |
| Citizen JavaScript | 104 KiB gzip with three languages; the under-100 KB target is not met |

Method, failures and caveats: [bench/reports/aws/README.md](bench/reports/aws/README.md). Full report: [docs/REPORT.md](docs/REPORT.md). What is still blocked: [docs/PENDING.md](docs/PENDING.md).

## How it works

```mermaid
flowchart LR
  A["Citizen app<br/>IndexedDB outbox"] -->|"POST /v1/events<br/>GET /v1/sync"| S["One C server<br/>io_uring + SQLite"]
  R["Responder dashboard"] -->|"tokens, transitions"| S
  S -->|"static apps, precompressed"| A
  S -->|"metrics"| O["Observatory"]
  L["Lean 4 specification"] -->|"generate"| G["gen/: C, SQL, schema and protocol"]
  G --> S
```

The server is a single translation unit: SQLite, the runtime, and the generated application layer. Reads that synchronise devices use native B-tree plans proved equal to the reference SQL in Lean; every other read and every write uses SQL. `MINA_FORCE_SQL=1` answers reads with the reference SQL instead, for fallback and differential testing.

The three applications are served by the same binary. The citizen app reports and tracks incidents offline; the responder dashboard signs in with an operator token and works incidents and alerts; the Observatory shows live and recorded measurements.

Deeper: [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md), [docs/PROOFS.md](docs/PROOFS.md), and [docs/REUSING.md](docs/REUSING.md) for building another server on the Lean pipeline.

## Quick start

Requirements: Linux 6.1 or newer with `io_uring` on x86-64, a C compiler, `curl`, `unzip`, `sha256sum`, and Lean 4.35.0 through [elan](https://github.com/leanprover/elan) (pinned in `spec/lean-toolchain`). The tests also need `sqlite3`, `jq` and `openssl`.

```bash
./build.sh              # check the specification, generate C, compile the server and tool
sqlite3 mina.db < gen/schema.sql
export MINA_SECRET="$(openssl rand -hex 32)"
MINA_DB=mina.db bin/mina-server &
```

Then open `http://127.0.0.1:8080` for the API. For the web applications use `./build.sh web` (needs Node 22 and pnpm), which compiles the citizen app at `/`, the responder dashboard at `/command/`, and the Observatory at `/observatory/`.

<details>
<summary><b>Full test suite</b></summary>

```bash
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
```

Sanitizer builds:

```bash
./build.sh sanitize
MINA_BUILD=sanitize tests/assets.sh
MINA_ADMIN=$PWD/bin/mina-admin-san tests/contract.sh bin/mina-server-san
```

</details>

## API

All bodies are JSON. Every route except health and session needs `Authorization: Bearer <token>`.

| Route | Answer |
|---|---|
| `GET /v1/health` | `{"status","db","uptime_s"}` |
| `POST /v1/session` | 201 `{"token","sub","exp"}`: a new citizen identity |
| `POST /v1/events` | 201 `{"seq","incident"}`; a retry: 200 with the same and `"duplicate":true` |
| `GET /v1/sync?region=R&after=C&limit=N` | `{"head","generation","events","next","more"}`; `N` up to 256; 409 `resync` if `C > head`; `generation` changes after a restore |
| `GET /v1/incidents/:id` | responders: summary and report; the reporter: summary |
| `GET /v1/metrics` | admins only: counters and histograms of the server |

<details>
<summary><b>Event kinds, fields and limits</b></summary>

A submission is `{"eid": 32 lowercase hex digits chosen by the client, "kind": k, ...}`:

| `kind` | Meaning | Who | Required | Optional |
|---|---|---|---|---|
| 1 | emergency report | anyone | `region`, `category` 1..5 | `body`, `lat`+`lon`, `at` |
| 2 | acknowledged | responder | `incident` | `at` |
| 3 | status update | responder | `incident`, `status` 2 or 3 | `at` |
| 4 | resolved | responder | `incident` | `at` |
| 5 | safety status | anyone | `region`, `status` 1 safe, 2 needs help | `body`, `lat`+`lon`, `at` |
| 6 | regional alert | responder | `region`, `body` | `at` |

Categories: 1 medical, 2 rescue, 3 evacuation, 4 food, 5 water. Incident status: 1 open, 2 acknowledged, 3 in progress, 4 resolved. `body` is at most 280 characters; `lat` and `lon` are degrees times 100,000; `at` is the device's creation time in Unix seconds.

A synchronised event is the array `[seq, kind, ts, incident, category, status, body, lat, lon, at]`. Citizens receive kinds 2, 3, 4 and 6, which never carry a report's text or location. Responders of the region also receive reports and safety statuses.

</details>

<details>
<summary><b>Configuration and operator commands</b></summary>

| Variable | Default | |
|---|---|---|
| `MINA_DB` | required | a database with the schema applied |
| `MINA_SECRET` | required | token key, at least 32 bytes |
| `MINA_HOST` | `127.0.0.1` | there is no TLS: keep it on loopback or behind a TLS proxy |
| `MINA_PORT` | `8080` | |
| `MINA_IDLE_S` | `120` | seconds a connection may go without a request or progress |
| `MINA_FORCE_SQL` | unset | answer reads with the reference SQL instead of the native plans |
| `MINA_SYNC` | `normal` | `full` syncs at every commit, so acknowledged writes survive power loss, at some 6 ms of latency here. With `normal` a power cut loses recent ones, and clients can then miss new events: use `full` where power may fail |

```bash
sqlite3 mina.db < gen/schema.sql
bin/mina-admin seed --events 10000 --regions 16 | sqlite3 mina.db     # optional synthetic data
bin/mina-admin token --sub 1 --role responder --regions 1,2           # responder token
bin/mina-admin token --sub 1 --role admin                             # Observatory token

TOKEN="$(curl -s -X POST http://127.0.0.1:8080/v1/session | jq -r .token)"
curl -H "Authorization: Bearer $TOKEN" 'http://127.0.0.1:8080/v1/sync?region=1&limit=5'
```

</details>

## Web application

```bash
cd frontend && pnpm install
pnpm test                       # outbox, sync and incident list, including a run against the server
pnpm --dir citizen dev          # development server; proxies /v1 to 127.0.0.1:8080
cd .. && ./build.sh web         # compile the three apps into bin/mina-server
cd frontend && pnpm --dir citizen e2e
pnpm --dir command e2e
pnpm --dir observatory e2e
```

Browsers allow service workers and location only on `localhost` or over HTTPS, so a phone needs a TLS proxy in front of the server. The citizen app is in English, Hindi and Marathi; the Hindi and Marathi wording has not been checked by a second speaker.

## Proofs

Lean proves properties of a model: read plans equal the reference SQL, retries are idempotent, cursors never skip an event, and a resolved incident is final. The kernel checks every theorem at build time, and `tests/proofs.sh` confirms there is no `sorry`, no new axiom, and no `native_decide`. The C is tested against that model and against SQL; it is not proved correct.

<details>
<summary><b>Theorems and their assumptions</b></summary>

| Area | Proved |
|---|---|
| Read plans (`Mina/Plan.lean`) | `syncPlan_eq`, `syncAllPlan_eq`: the native B-tree walk returns exactly the reference query |
| Cursors and retries (`Mina/Sync.lean`) | `head_empty`, `head_preserved`, `inv_submit`, `apply_idem`, `cursor_mono`, `pages_compose`, `no_skip` |
| Life cycle (`Mina/Transition.lean`) | `resolved_is_final`, `updates_are_public`, `citizens_cannot_update`, `target_determined`, `status_codes_valid` |

Assumptions: the model mirrors storage, the SQL reference is what `gen/queries.sql` returns, SQLite yields index entries in `(region, vis, rowid)` order, and only this server writes the database. The executable Lean oracle is a second reference for status and body of every answer; it is testing, not proof. Read [docs/PROOFS.md](docs/PROOFS.md) for what is and is not covered.

</details>

## Benchmarks

```bash
bench/mina.sh 10000 20 90 20          # MINA workload on a fresh seeded database

cc -O2 -pthread -DWORKLOAD='"workload_health.h"' -Ibench -o bin/loadgen bench/loadgen.c
MINA_DB=mina.db MINA_SECRET="$(openssl rand -hex 32)" MINA_PORT=3000 \
  bench/run.sh bin/loadgen 10000 20 60 25 -- bin/mina-server
```

Needs unprivileged user namespaces, a systemd user session and `jq`. Loopback results from one machine are not comparable with a two-machine measurement. Every AWS step keeps its summaries, generator logs, server logs and checksums under [bench/reports/aws](bench/reports/aws/README.md).

## Deploy

[deploy/README.md](deploy/README.md): one `t3.small` behind CloudFront, with backups to S3, or `deploy/tls-proxy.sh` for HTTPS on the machine itself when a new account cannot create CloudFront distributions. `bench/aws/fleet.sh` runs the load test with the generators on separate machines; each step prints the address of a live Observatory on the server under test.

## Backup and restore

```bash
tools/backup.sh mina.db backups/mina-$(date +%F-%H%M).db      # while the server runs
tools/restore.sh backups/<file> mina.db                       # with the server stopped
```

A restore keeps the replaced database aside, moves sequence numbers forward and gives the database a new generation. A client that synchronises afterwards reads again from the start and sends again, with the same event ids, whatever it had been told was stored. **What was accepted after the backup from a device that never reconnects is lost.** Back up often, and copy backups off the machine.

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

## Contributing

Read [CONTRIBUTING.md](CONTRIBUTING.md) before opening a pull request. Run the gate that covers your change, keep commits signed and atomic, and use plain English without emojis or em dashes.

The maintainer answers every issue and pull request within **24 hours**, usually sooner. Security reports go through [SECURITY.md](SECURITY.md), never a public issue.

Good places to start: [docs/IMPLEMENTATION_PLAN.md](docs/IMPLEMENTATION_PLAN.md) lists work that is ready, and [docs/PENDING.md](docs/PENDING.md) lists what is blocked and what would unblock it. The most useful contribution right now is an independent review of the C runtime or the Lean specification.

## Licence

GNU Affero General Public License, version 3. See [LICENSE](LICENSE). Third-party components and their licences: [ATTRIBUTION.md](ATTRIBUTION.md).
