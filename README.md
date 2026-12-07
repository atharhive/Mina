# MINA

**Infrastructure for when infrastructure fails.**

MINA is an experiment: can one small server do the work of many, if we use maths to remove the work it does not need to do?

The first app built on it helps people report emergencies, even when the network is down.

[![Website](https://img.shields.io/badge/website-mina.shipped.live-1d5f73?style=flat-square&labelColor=1f1b16)](https://mina.shipped.live)
![Runtime](https://img.shields.io/badge/runtime-C%20and%20io__uring-1f1b16?style=flat-square&labelColor=f6f1e8)
![Specification](https://img.shields.io/badge/spec-Lean%204.35-1f1b16?style=flat-square&labelColor=f6f1e8)
![Load](https://img.shields.io/badge/load-250k%20users%20on%201%20vCPU-a8201a?style=flat-square&labelColor=1f1b16)
[![Licence](https://img.shields.io/badge/licence-MIT-a8201a?style=flat-square&labelColor=f6f1e8)](LICENSE)
[![CI](https://github.com/atharhive/Mina/actions/workflows/ci.yml/badge.svg)](https://github.com/atharhive/Mina/actions/workflows/ci.yml)

![How MINA works: a report saved offline reaches one small server, and responders answer it. 250,000 simulated users on 1 vCPU and 2 GB.](assets/images/banner.svg)

## Results

We tested on one AWS server (`t3.small`) with **1 virtual CPU and 2 GB of memory**. The users were simulated by two other machines.

| Users at the same time | How long | Errors | Is every write saved to disk first? |
|---:|---|---:|---|
| **250,000** | 5 minutes | 0 | No |
| **200,000** | 3 minutes | 0 | Yes |

At 250,000 users the server answered about **25,000 requests per second**. We also tried **300,000 users and failed**: the server ran out of memory.

**See the results:** <https://mina.shipped.live> shows the recorded benchmarks and the proved theorems. No MINA server is running there now.

A server you run yourself (`./build.sh web`) has these pages:

| Page | What it is for |
|---|---|
| `/` | report an emergency |
| `/command/` | responders handle reports (needs a token) |
| `/observatory/` | watch the server (needs a token) |

> [!WARNING]
> MINA is a research project. It is **not** a replacement for official emergency services. Nobody outside the project has reviewed it, and it has not been tested in the field.

## The idea

Most requests ask the same question: **"Is there anything new for me?"**

A normal app runs a database query to answer it, again and again. When there are many users, people add more servers. MINA tries something else:

1. **Describe the app in maths.** We write the data, rules and queries in [Lean 4](https://lean-lang.org). Lean is a programming language that can also check proofs.
2. **Generate the code.** A program written in Lean turns that description into C code, the database schema and the types for the web apps.
3. **Skip work.** We prove that a faster way of reading gives the same answer as the normal query. Then we use the faster way.
4. **Use the machine carefully.** One main thread, fast Linux networking and a strict limit on every queue.

There is no Redis, no message queue and no separate database server.

## How it works

```mermaid
flowchart LR
  A[Web apps] <--> T[Network<br/>io_uring] --> R[Check<br/>request] --> B[Batch]
  B --> F[Fast read] --> D[(SQLite)]
  B --> Q[SQL] --> D
  classDef fast fill:#1d5f73,stroke:#1f1b16,color:#fff
  class F fast
```

1. The server receives many requests at once.
2. It checks each one: who sent it, is it valid, is the sender asking too often.
3. It handles them together as one **batch**, inside one database transaction.
4. Reads that fetch new events use the fast path. Everything else uses SQL.
5. Replies are sent only after the batch is saved (committed).

The three web apps are stored inside the server program, so it serves them straight from memory. In production, a proxy in front of the server handles HTTPS.

### How the code is built

```mermaid
flowchart LR
  L[Lean<br/>description] --> G[Generator] --> C[C code] --> S[Server]
  L --> P[Proofs]
  H[Handwritten<br/>runtime] --> S
  classDef fast fill:#1d5f73,stroke:#1f1b16,color:#fff
  class P fast
```

Every build checks the proofs, generates the code again and compares it with the saved copy in `gen/`. If they differ, the build stops.

Not all the code is generated. The network layer is written by hand in C. The request handlers are a handwritten template that the generator fills in.

## Skipping the SQL engine

When SQLite runs a query, it turns the query into small instructions and runs them one by one. For the most common request, MINA skips this step. It reads SQLite's index (a **B-tree**, a sorted structure) directly.

```mermaid
flowchart LR
  R[Sync<br/>request] --> N{Anything<br/>new?}
  N -->|no| E[Empty reply<br/>from memory]
  N -->|yes| W[Read the<br/>index]
  W -.->|something<br/>unexpected| S[Use SQL]
  classDef fast fill:#1d5f73,stroke:#1f1b16,color:#fff
  class E,W fast
```

SQL is still the **definition** of the right answer. The fast path must match it.

The server goes back to normal SQL if:

- you set `MINA_FORCE_SQL=1`,
- another program writes to the database, or
- the data does not look the way the proof expects.

### How much faster?

Measured on one laptop core, without the network:

| Request | Fast path | SQL | Times faster |
|---|---:|---:|---:|
| Nothing new (responder) | 0.02 µs | about 2 µs | **91 to 96** |
| Nothing new (citizen) | 0.02 µs | about 1.1 µs | **49 to 53** |
| A few new events | 0.3 µs | 1.4 µs | about 5 |
| 64 to 256 events | 15 to 64 µs | 26 to 105 µs | about 1.6 to 1.9 |

A second test later measured 47 to 83 times for "nothing new".

**The whole server does not get this much faster.** Reading is only a small part of its work. Most of the time goes into networking. This is **Amdahl's law**: if you speed up a part `p` of the work by `k` times, the total speed-up is

```math
S = \frac{1}{(1-p) + p/k}
```

When `p` is small, `S` stays close to 1, even if `k` is huge. In our laptop tests, the fast path used about **9 % less CPU** when many devices were catching up on old events. With normal traffic we saw **no clear difference**.

## The maths

The database is a list of events. Each event has a number (`seq`) that only goes up, a region `r`, and a visibility `v` (public or private). A phone remembers the number of the last event it saw. We call it the **cursor**, `a`.

**The right answer** is the first `n` events of the region that are newer than the cursor:

```math
\mathrm{answer} = \mathrm{first}_n \{\, e : e.region = r,\; e.vis = v,\; e.seq > a \,\}
```

**The fast way** uses the index, which is sorted by region, visibility and number. It jumps to the first new entry and reads forward until the region changes.

Lean checks that both ways give the same result:

```lean
theorem syncPlan_eq (db : Db) (hi : Inv db) (r v after n : Nat) :
    db.syncPlan r v after n = db.syncRef r v after n
```

Why is it true? In a sorted list, all the events you want sit next to each other. Jumping to the first one and reading until the end of that block is the same as filtering the whole list.

**The best trick: do not read at all.** The server remembers the newest number in each region (`head`). If your cursor has already reached it, there is nothing new:

```math
a \ge \mathrm{head} \implies \mathrm{answer} = \varnothing
```

### What is proved

| In plain words | Theorem |
|---|---|
| The fast read matches the SQL answer | `syncPlan_eq`, `syncAllPlan_eq` |
| If nothing is new, the reply is empty | `head_empty`, `head_empty_all` |
| The remembered newest number stays correct | `head_preserved` |
| Sending the same report twice saves it once | `apply_idem` |
| The cursor never goes backwards | `cursor_mono` |
| Reading page by page gives the same events as reading at once | `pages_compose` |
| No event is skipped | `no_skip` |
| A resolved incident stays resolved | `resolved_is_final` |
| Citizens cannot change an incident | `citizens_cannot_update` |
| Public updates never show a report's text or location | `updates_are_public` |

> [!IMPORTANT]
> These proofs are about a model written in Lean. They do **not** prove that the C code or SQLite are correct. We check the C code with tests. Details: [docs/PROOFS.md](docs/PROOFS.md).

## Engineering

### Making one server go further

| Technique | What it does |
|---|---|
| `io_uring` | lets Linux handle many network operations with few system calls |
| Direct descriptors | allows more connections than the normal open-file limit |
| Shared receive buffers | an idle connection does not hold its own buffer |
| Group commit | many writes share one transaction and one disk save |
| Short wait (250 µs) | when traffic is light, waits a moment to make bigger batches |
| Separate checkpoint thread | moves database housekeeping away from the main thread |

### Limits that protect the server

| Limit | Value |
|---|---|
| Request headers, request body | 16 KiB each |
| Requests from one connection in a batch | 8 |
| Unsent replies for one connection | 256 KiB, then it pauses |
| Unsent replies for all connections | 256 MiB |
| Idle connection | closed after 120 seconds |
| New citizen sessions | 100 per second |
| Reports from one citizen | 1 per second, short bursts up to 30 |

### Problems we found and fixed

| Problem | Cause | Fix |
|---|---|---|
| Server was overloaded at 100,000 users | one insert query read a whole index every time | rewrote the query: slowest 1 % of replies went from 6.1 s to 1.6 ms |
| Some requests got no reply on one Linux version | a wake-up signal arrived only once | the server never sleeps longer than 1 ms |
| Server was killed at about 242,000 users | Linux had set aside about 400 MB of memory | turned that feature off (`kho=off`) |
| Replies looked very slow at 200,000 users | the test machines ran out of network ports | gave each test machine more addresses |

### One open problem

> [!CAUTION]
> With the default setting (`MINA_SYNC=normal`), **a power cut can lose recent reports**, and some phones may then miss new events. Use `MINA_SYNC=full` where power can fail.

## All load tests

| Users | Time | Saved to disk first | Requests per second | Errors | Typical reply | Slowest 1 % start at | CPU | Peak memory |
|---:|---:|---|---:|---:|---:|---:|---:|---:|
| 1,000 | 60 s | yes | 100 | 0 | 1.1 ms | 5.1 ms | 3 % | 42 MB |
| 10,000 | 90 s | yes | 1,000 | 0 | 0.9 ms | 5.6 ms | 8 % | 87 MB |
| 50,000 | 120 s | yes | 5,000 | 0 | 1.9 ms | 11.5 ms | 18 % | 246 MB |
| 100,000 | 150 s | yes | 10,004 | 0 | 6.0 ms | 22.5 ms | 29 % | 445 MB |
| 200,000 | 180 s | yes | 20,007 | 0 | 9.6 ms | 430 ms | 49 % | 887 MB |
| 250,000 | 300 s | no | 25,012 | 0 | 3.0 ms | 504 ms | 79 % | 1,222 MB |
| 250,000 (second run) | 180 s | no | 25,063 | 0 | 1.4 ms | 21 ms | 56 % | 1,186 MB |

> [!NOTE]
> About these tests:
>
> - All machines were in the same AWS data centre in Sydney. There was no HTTPS between them.
> - Each user kept one connection open and sent about one request every 10 seconds.
> - Runs with 200,000 users or more used extra memory settings on the server.
> - The two 250,000 runs gave quite different times. We have not found out why.
> - We did not measure the highest speed the server can reach.

Logs and full results: [bench/reports/aws](bench/reports/aws/README.md).

### The maths of a small machine

- **Time:** 25,000 requests per second means one CPU has **40 µs** for each request. The two big runs used about 32 µs and 22 µs. More than half of that time was inside the Linux kernel.
- **Memory:** every open connection costs memory in the kernel. At 300,000 users the kernel needed about **1.5 GB** of the 2 GB. All users connected, and the server was killed a few seconds later.

## Testing

| Test | Result |
|---|---|
| Fast reads compared with SQL | 1,000,000 random requests, no difference |
| Server compared with a second version written in Lean | 50,000 requests, no difference |
| Server killed on purpose, 26 times | none of 46,361 saved events lost or doubled |
| Simulated power cuts, `full` setting | 90 cuts, none of 42,900 saved events lost |
| Simulated power cuts, `normal` setting | 90 cuts, **14,954 of 74,669 lost** |
| Random broken input (fuzzing) | no crash or memory error found |

These results were recorded earlier. See [docs/REPORT.md](docs/REPORT.md) and [docs/BASELINE.md](docs/BASELINE.md) for the machines and versions. Power cuts were simulated, not done on real hardware.

## The emergency app

- A report is saved on the phone first. You can write it with no signal.
- It is sent when the network comes back.
- Sending it again never creates a second report.
- You can see when a responder acknowledges or resolves it.
- Other citizens never see your report's text or location.
- The app is in English, Hindi and Marathi. A second speaker has not yet checked the Hindi and Marathi text.

## Common questions

**What if the rules change every week?**
You change the description in Lean, run `(cd spec && lake exe derive ../gen)` and build. Lean checks the proofs again and tells you if one is now false. The web apps and network code are outside Lean, so you change them as usual. Some changes also need edits to the handwritten handlers. Our advice: only prove the few rules that would really hurt if they broke.

**Can I use this idea in my own app?**
Maybe. It could suit payments, chat, shopping, booking or delivery apps, where some rules must never break. We have **not tested** this. It fits best when many users keep asking for new items in a feed. Each app must be measured on its own. Start with [docs/REUSING.md](docs/REUSING.md).

## Quick start

You need:

- Linux 6.1 or newer on x86-64
- a C compiler, `curl`, `unzip`, `sha256sum`
- Lean 4.35.0, installed with [elan](https://github.com/leanprover/elan)
- for tests: `sqlite3`, `jq`, `openssl`

```bash
git clone https://github.com/atharhive/Mina.git && cd Mina
./build.sh                                  # check the proofs, generate code, compile
sqlite3 mina.db < gen/schema.sql            # create an empty database
export MINA_SECRET="$(openssl rand -hex 32)"
MINA_DB=mina.db bin/mina-server &           # start on http://127.0.0.1:8080
```

The first build downloads Lean and SQLite. It can take five to ten minutes.

To include the web apps, you also need Node 22 and pnpm. Stop the server, run `./build.sh web`, then start it again.

<details>
<summary><b>All tests</b></summary>

```bash
tests/unit.sh              # runtime parts, with memory error checks
tests/contract.sh          # exact replies, roles, limits
tests/seed.sh              # test data generator
tests/loadgen.sh           # load test tool
tests/proofs.sh            # the proofs and what they rely on
tests/diff.sh              # fast reads against SQL
node tests/oracle.mjs      # replies against the Lean version
tests/plans.sh             # no query reads a whole table
tests/assets.sh            # web files served from memory
node tests/crash.mjs       # kill the server under load
tests/backup.sh            # backup and restore
tests/durability.sh        # what gets saved to disk (needs strace)
node tests/powerloss.mjs   # simulated power cuts (read the top of the file)
tests/fuzz.sh 60           # random input
node tests/netfuzz.mjs     # random network input (after ./build.sh sanitize)
bench/micro.sh             # speed of fast reads and SQL
```

With extra memory error checks:

```bash
./build.sh sanitize
MINA_BUILD=sanitize tests/assets.sh
MINA_ADMIN=$PWD/bin/mina-admin-san tests/contract.sh bin/mina-server-san
```

</details>

<details>
<summary><b>Web app development</b></summary>

```bash
cd frontend && pnpm install
pnpm test                       # sync tests
pnpm --dir citizen dev          # development server, forwards /v1 to port 8080
cd .. && ./build.sh web         # put the three apps into the server
cd frontend
pnpm --dir citizen e2e          # browser tests (need Google Chrome)
pnpm --dir command e2e
pnpm --dir observatory e2e
```

Offline mode and location work only on `localhost` or over HTTPS. To use a phone, put an HTTPS proxy in front of the server.

</details>

<details>
<summary><b>Settings and admin commands</b></summary>

| Variable | Default | Meaning |
|---|---|---|
| `MINA_DB` | required | database file with the schema |
| `MINA_SECRET` | required | key for tokens, at least 32 bytes |
| `MINA_HOST` | `127.0.0.1` | address to listen on. The server has no HTTPS, so keep it private or use a proxy |
| `MINA_PORT` | `8080` | port |
| `MINA_IDLE_S` | `120` | seconds before an idle connection is closed |
| `MINA_FORCE_SQL` | off | use SQL for all reads |
| `MINA_SYNC` | `normal` | `full` saves every write to disk before replying. It is safer and a few milliseconds slower |

```bash
bin/mina-admin seed --events 10000 --regions 16 | sqlite3 mina.db     # test data
bin/mina-admin token --sub 1 --role responder --regions 1,2           # responder token
bin/mina-admin token --sub 1 --role admin                             # observatory token
```

</details>

<details>
<summary><b>Backup, restore, deploy and load tests</b></summary>

```bash
tools/backup.sh mina.db backups/mina-$(date +%F-%H%M).db      # while the server runs
tools/restore.sh backups/<file> mina.db                       # with the server stopped
```

After a restore, phones that connect again resend their reports. **Reports made after the backup by a phone that never connects again are lost.** Back up often and keep copies on another machine.

Deploy on AWS: [deploy/README.md](deploy/README.md).

Load test on one machine:

```bash
bench/mina.sh 10000 20 90 20          # 10,000 users
```

It needs a systemd user session, `jq` and permission to create user namespaces. For separate test machines use `bench/aws/fleet.sh`.

</details>

## API

All requests and replies use JSON. Every route except `health` and `session` needs the header `Authorization: Bearer <token>`.

| Route | Reply |
|---|---|
| `GET /v1/health` | `{"status","db","uptime_s"}` |
| `POST /v1/session` | 201 `{"token","sub","exp"}`: a new citizen |
| `POST /v1/events` | 201 `{"seq","incident"}`. If sent again: 200 with the same values and `"duplicate":true` |
| `GET /v1/sync?region=R&after=C&limit=N` | `{"head","generation","events","next","more"}`. `N` is at most 256 |
| `GET /v1/incidents/:id` | responders see the summary and report; the reporter sees the summary |
| `GET /v1/metrics` | server statistics, for admins only |

`sync` replies 409 `resync` if `C` is newer than anything the server has. `generation` changes after a restore, which tells the app to sync again from the start.

<details>
<summary><b>Event types and fields</b></summary>

To send an event: `{"eid": 32 lowercase hex characters made by the client, "kind": k, ...}`

| `kind` | Meaning | Who can send it | Required | Optional |
|---|---|---|---|---|
| 1 | emergency report | anyone | `region`, `category` 1 to 5 | `body`, `lat`+`lon`, `at` |
| 2 | acknowledged | responder | `incident` | `at` |
| 3 | status update | responder | `incident`, `status` 2 or 3 | `at` |
| 4 | resolved | responder | `incident` | `at` |
| 5 | safety status | anyone | `region`, `status` 1 safe, 2 needs help | `body`, `lat`+`lon`, `at` |
| 6 | regional alert | responder | `region`, `body` | `at` |

- Categories: 1 medical, 2 rescue, 3 evacuation, 4 food, 5 water.
- Incident status: 1 open, 2 acknowledged, 3 in progress, 4 resolved.
- `body` is at most 280 characters. `lat` and `lon` are degrees times 100,000. `at` is the time on the device, in Unix seconds.
- A synced event is `[seq, kind, ts, incident, category, status, body, lat, lon, at]`.
- Citizens receive kinds 2, 3, 4 and 6. Responders of the region also receive reports and safety statuses.

</details>

## Project folders

```
spec/      Lean description and code generator
gen/       generated C code, schema and queries
runtime/   handwritten C: network, HTTP, JSON, tokens, database
tools/     admin tool and backup scripts
tests/     tests
bench/     load test tool and results
deploy/    AWS setup
frontend/  the three web apps and their shared code
docs/      design, proofs, reports
```

## Contributing

Read [CONTRIBUTING.md](CONTRIBUTING.md) first. We reply to issues and pull requests within **24 hours**. Report security problems through [SECURITY.md](SECURITY.md), not in a public issue.

The most helpful thing right now is a review of the C code or the Lean proofs.

## Licence

[MIT](LICENSE). Licences of other software we use: [ATTRIBUTION.md](ATTRIBUTION.md).

---

<div align="center">

<img src="assets/images/footer.svg" alt="MINA: infrastructure for when infrastructure fails" width="100%">

<p>
  <a href="https://mina.shipped.live"><b>Website</b></a> &nbsp;·&nbsp;
  <a href="docs/ARCHITECTURE.md">Architecture</a> &nbsp;·&nbsp;
  <a href="docs/PROOFS.md">Proofs</a> &nbsp;·&nbsp;
  <a href="CONTRIBUTING.md">Contribute</a> &nbsp;·&nbsp;
  <a href="SECURITY.md">Security</a> &nbsp;·&nbsp;
  <a href="LICENSE">MIT licence</a>
</p>

<p><b>Built with ❤️ by <a href="https://github.com/atharhive">Athar</a></b></p>

<sub><a href="#mina">Back to top ↑</a></sub>

</div>
