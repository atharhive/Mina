# MINA

**Infrastructure for when infrastructure fails.**

An experiment: use mathematics to find the work a server never needs to do, then see how far one small machine goes. The application is specified in **Lean 4**, generated into **C**, and served by one process on Linux `io_uring` and SQLite. Its first application is offline-first disaster communication.

[![Live](https://img.shields.io/badge/live-mina.shipped.live-1d5f73?style=flat-square&labelColor=1f1b16)](https://mina.shipped.live)
![Runtime](https://img.shields.io/badge/runtime-C%20and%20io__uring-1f1b16?style=flat-square&labelColor=f6f1e8)
![Specification](https://img.shields.io/badge/spec-Lean%204.35-1f1b16?style=flat-square&labelColor=f6f1e8)
![Load](https://img.shields.io/badge/load-250k%20users%20on%201%20vCPU-a8201a?style=flat-square&labelColor=1f1b16)
![Licence](https://img.shields.io/badge/licence-AGPL--3.0-a8201a?style=flat-square&labelColor=f6f1e8)
![Response](https://img.shields.io/badge/maintainer%20response-24h-1d6b41?style=flat-square&labelColor=f6f1e8)
[![CI](https://github.com/atharhive/Mina/actions/workflows/ci.yml/badge.svg)](https://github.com/atharhive/Mina/actions/workflows/ci.yml)

![MINA: offline-first disaster communication](assets/images/banner.svg)

| One AWS `t3.small`: 1 vCPU, 2 GB | Result |
|---|---|
| **250,000** simulated concurrent users, 5 minutes | about **25,000 requests/s**, **zero errors**, without syncing every commit |
| **200,000** users, 3 minutes, **full durability** | about 20,000 requests/s, zero errors, every commit synced before the answer |
| **300,000** users | **not sustained**: all connected, then the machine ran out of memory |

Try it at **<https://mina.shipped.live>**: report an emergency at `/`, respond at `/command/`, watch the server at `/observatory/`.

```bash
git clone https://github.com/atharhive/Mina.git && cd Mina && ./build.sh && tests/unit.sh
```

The first build downloads the pinned Lean toolchain and the SQLite amalgamation, then checks the proofs; allow five to ten minutes on a laptop.

MINA is a research system, not a replacement for official emergency services. It has no independent review and no field testing yet.

**Contents:** [The idea](#the-idea) · [Architecture](#architecture) · [The mathematics](#the-mathematics) · [Escaping the SQL interpreter](#escaping-the-sql-interpreter) · [Production engineering](#production-engineering) · [Measurements](#measurements) · [Verification](#what-is-proved-and-what-is-tested) · [Beyond MINA](#beyond-mina) · [Quick start](#quick-start) · [API](#api)

## The idea

Most requests to a synchronising service ask one thing: **"is there anything new for me?"** A general-purpose stack answers it with general-purpose work, again and again, and then adds servers to carry that work. MINA asks the opposite question: which of that work can be *proved* unnecessary?

1. **Start with mathematics.** The data, the rules and the queries are written in Lean 4, a programming language that is also a theorem prover. Retries, cursors, paging and state transitions are theorems about a model, not hopes.
2. **Turn the specification into code.** A generator written in Lean emits the C types, schema, SQL, routes, serialisers, transition tables and the TypeScript protocol. Every build regenerates them and stops on any difference.
3. **Make the database do less.** Synchronisation walks SQLite's B-tree directly. Lean proves that this plan returns what the reference SQL returns.
4. **Spend the machine carefully.** One request thread, `io_uring`, one transaction per batch, precompressed apps served from memory, and explicit limits on every queue.

No Redis, no queue, no microservices, no distributed database.

## Architecture

```mermaid
flowchart TB
  subgraph clients["Browsers: offline first"]
    C["Citizen app /<br/>IndexedDB outbox, service worker"]
    R["Responder dashboard /command/"]
    O["Observatory /observatory/"]
  end

  P["TLS proxy<br/>(the server speaks plain HTTP)"]

  subgraph server["mina-server: one C process"]
    direction TB
    T["io_uring transport<br/>multishot accept and receive<br/>direct descriptors, provided buffers"]
    H["HTTP/1.1 framing"]
    D["Generated router and decoder<br/>token, validation, rate limits"]
    B["Batch: one SQLite transaction<br/>reads first, then writes, then COMMIT"]
    N["Native B-tree plans<br/>+ newest number per stream"]
    Q["Reference SQL<br/>writes, other reads, fallback"]
    A["Embedded web apps<br/>brotli, gzip, 304, from memory"]
    T --> H --> D --> B
    H --> A
    B -->|"sync reads"| N
    B -->|"everything else"| Q
  end

  DB[("SQLite, WAL<br/>append-only events")]
  K["Checkpoint thread"]

  C <--> P
  R <--> P
  O <--> P
  P <--> T
  N --> DB
  Q --> DB
  K --> DB

  classDef proved fill:#1d5f73,stroke:#1f1b16,color:#f6f1e8
  classDef core fill:#f6f1e8,stroke:#1f1b16,color:#1f1b16
  class N proved
  class C,R,O,P,T,H,D,B,Q,A,DB,K core
```

Responses leave only after their batch has committed. A connection that sent a write is held until then, which keeps one client's requests in order.

### From specification to binary

```mermaid
flowchart LR
  subgraph lean["spec/ (Lean 4)"]
    S["Domain, Schema,<br/>Query, Contract"]
    M["Model of the event store"]
    TH["Theorems<br/>checked by the Lean kernel"]
    OR["Executable oracle"]
    M --> TH
    S --> OR
    M --> OR
  end
  S --> G["Generator<br/>(also Lean)"]
  TPL["templates/app.c<br/>hand-written handlers"] --> G
  G --> GEN["gen/<br/>app_gen.c, domain.h,<br/>schema.sql, queries.sql, protocol.ts"]
  GEN -->|"must equal a fresh generation"| CC["cc: one translation unit"]
  RT["runtime/*.c"] --> CC
  SQ["SQLite 3.54.1<br/>checksum pinned"] --> CC
  CC --> BIN["bin/mina-server"]
  OR -.->|"same random requests,<br/>answers compared"| BIN

  classDef proved fill:#1d5f73,stroke:#1f1b16,color:#f6f1e8
  classDef core fill:#f6f1e8,stroke:#1f1b16,color:#1f1b16
  class TH proved
  class S,M,OR,G,TPL,GEN,CC,RT,SQ,BIN core
```

The request handlers are a hand-written C template that the generator fills, and the transport is hand-written C. `runtime/` knows nothing about disasters: it asks the application for `app_init`, `app_decode` and `app_batch`. Details: [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## The mathematics

### The model

The event store is a list `D` of rows. Each row has a sequence number `seq`, a client-chosen event id, a region and a visibility (public or restricted). The invariant `Inv D` says that sequence numbers strictly increase, visibility is 0 or 1, and event ids are unique. It holds for the empty store and survives every submission (`inv_empty`, `inv_submit`).

The **definition of a correct answer** is the reference query: "up to `n` events of region `r` and visibility `v` after my cursor `a`, in order".

```math
\mathrm{ref}(r,v,a,n) = \mathrm{take}_n\Big(\mathrm{sort}_{seq}\,\{\, e \in D \mid e.region = r,\; e.vis = v,\; e.seq > a \,\}\Big)
```

### The plan

SQLite keeps an index whose entries are ordered lexicographically by `(region, vis, seq)`. The plan seeks once, walks while the prefix still matches, and fetches each row by its number:

```math
\mathrm{plan}(r,v,a,n) = \mathrm{rows}\Big(\mathrm{take}_n\big(\mathrm{takeWhile}_{(r,v)}\,(\mathrm{dropWhile}_{<(r,v,a+1)}\; I)\big)\Big)
```

The theorem, as the Lean kernel checks it:

```lean
/-- The native scan of a stream is the reference query. -/
theorem syncPlan_eq (db : Db) (hi : Inv db) (r v after n : Nat) :
    db.syncPlan r v after n = db.syncRef r v after n
```

The argument: on a **sorted** list, dropping while a key is below the start equals filtering for keys at or above it, because that property never switches back off. Taking while the prefix matches equals filtering for the prefix, because a stream is one contiguous run. So seek and walk equals filter. Both sides are then sorted permutations of the same rows, hence equal.

### Two streams, one answer

Responders see both visibilities. The server runs two cursors and merges them, never sorting. This needs a small lemma: keeping the first `n` of a merge only ever needs the first `n` of each side.

```math
\mathrm{take}_n\,(\mathrm{merge}(X, Y)) = \mathrm{take}_n\,(\mathrm{merge}(\mathrm{take}_n X,\; \mathrm{take}_n Y))
```

With only two visibilities, merging the two streams of a region gives the region, so `syncAllPlan_eq` follows.

### The read that does not happen

Let `head(r,v)` be the newest sequence number of a stream. A client at or past it has nothing to read:

```math
a \ge \mathrm{head}(r,v) \;\Longrightarrow\; \mathrm{ref}(r,v,a,n) = [\,]
```

So the server keeps two integers per region in memory, answers an up-to-date client **without touching a B-tree** (`head_empty`, `head_empty_all`), and updates them after each commit. `head_preserved` proves that update keeps them exact. This is derived state, not a response cache: there is nothing to invalidate by guesswork.

### What a phone can rely on

| Guarantee | Theorem | Statement |
|---|---|---|
| Retrying cannot create duplicates | `apply_idem` | submitting an event id twice is submitting it once, whatever the retry carries |
| Cursors never move backwards | `cursor_mono` | `a ≤ next(page, a)` |
| Pages join cleanly | `pages_compose` | a page of `n` then a page of `m` equals one page of `n + m` |
| Nothing is silently skipped | `no_skip` | every event of the stream up to the returned cursor is in the page, even if more were appended meanwhile |
| Resolved is final | `resolved_is_final` | no transition leaves `resolved` |
| Public updates leak nothing | `updates_are_public` | incident updates cannot carry a report's text or location |
| Citizens cannot change incidents | `citizens_cannot_update` | no citizen may submit a transition |

The cursor theorems are stated for one stream. `no_skip` depends on a single writer assigning numbers inside the writing transaction. Full list and assumptions: [docs/PROOFS.md](docs/PROOFS.md).

## Escaping the SQL interpreter

SQL is how MINA **defines** an answer. It is not how MINA computes its busiest one.

When SQLite runs a query, it executes a bytecode program on its virtual machine. For `GET /v1/sync`, MINA skips that program and calls SQLite's own B-tree layer: an index cursor on `events_region_vis`, then a table seek per row. The pager, the write-ahead log and locking are unchanged, so it reads the same transaction snapshot as SQL would.

```mermaid
flowchart TD
  REQ["GET /v1/sync<br/>region r, cursor a"] --> ON{"native plans<br/>enabled?"}
  ON -->|no| SQL["Reference SQL<br/>(bytecode interpreter)"]
  ON -->|yes| FUT{"a beyond the<br/>newest event?"}
  FUT -->|yes| RS["409 resync"]
  FUT -->|no| QUIET{"a at or past the heads<br/>of the streams read?"}
  QUIET -->|"yes (head_empty)"| EMPTY["Empty answer<br/>no B-tree access"]
  QUIET -->|no| SEEK["Seek (r, vis, a+1), walk,<br/>merge by seq, fetch rows<br/>(syncPlan_eq)"]
  SEEK -->|"unexpected row type or order"| OFF["Turn native plans off for good"]
  OFF --> SQL
  SEEK --> OUT["Answer after COMMIT"]

  classDef proved fill:#1d5f73,stroke:#1f1b16,color:#f6f1e8
  classDef warn fill:#a8201a,stroke:#1f1b16,color:#f6f1e8
  classDef core fill:#f6f1e8,stroke:#1f1b16,color:#1f1b16
  class EMPTY,SEEK proved
  class OFF,RS warn
  class REQ,ON,FUT,QUIET,SQL,OUT core
```

The escape is guarded. The theorems assume things the code cannot prove, so the server falls back:

- `MINA_FORCE_SQL=1` answers with the reference SQL, which is how the two are compared.
- A write by **any other connection** turns the plans off permanently: the single-writer assumption no longer holds.
- A row whose type or order is not what the plan was derived for does the same.
- SQLite's internals are not a public API, so the amalgamation version is pinned and checksummed.

Assumed, not proved: that SQLite's index B-tree yields entries in key order and that a seek by number returns the row stored under it.

### What it buys

In process: read and serialisation only, no network, one laptop core (i5-12450H), `bench/micro.sh 200000 16`, answers compared byte for byte before timing.

| Case | Native, µs | SQL, µs | Speed-up |
|---|---:|---:|---:|
| Up to date, responder | 0.02 | 2.03 to 2.05 | **91 to 96×** |
| Up to date, citizen | 0.02 | 1.08 to 1.14 | **49 to 53×** |
| A few new events | 0.30 to 0.31 | 1.38 to 1.47 | 4.7 to 4.8× |
| 64 events | 15.1 to 17.2 | 26.3 to 31.8 | 1.7 to 1.9× |
| 256 events | 58.1 to 64.1 | 99.5 to 104.5 | 1.6 to 1.7× |

A later run measured 47 to 83× on empty reads.

**The whole server gains far less, and the maths says why.** If a fraction `p` of the work becomes `k` times faster, Amdahl's law gives

```math
S = \frac{1}{(1-p) + p/k} \;\le\; \frac{1}{1-p}
```

However large `k` is, the speed-up is capped by how small `p` is, and most of this server's time is in the kernel on the network. Measured: about **9 % less CPU** when 20,000 devices caught up on a backlog, and **no difference shown** in the normal request mix at 100,000 users (laptop, five alternating pairs each). Tables: [docs/BASELINE.md](docs/BASELINE.md).

## Production engineering

### Transport

- One thread drives several `io_uring` rings (10 on the AWS server), each with its own `SO_REUSEPORT` listener.
- **Direct descriptors** keep sockets out of the process file table, so connections are not bounded by the file descriptor limit.
- **Multishot** accept and receive, with provided buffer rings (1,024 buffers of 2 KB per ring): an idle connection holds no receive buffer of its own.
- `DEFER_TASKRUN`: completions arrive when the thread asks, so each loop iteration naturally collects a batch.
- After a light iteration (fewer than 64 requests) the loop waits 250 µs, so the next one carries more work per system call and per transaction.

### Database

- **Group commit**: every request of one iteration shares one transaction. In `full` mode the cost of one disk sync is divided over all writes in the batch.
- A failed commit turns every write in the batch into a 500. Nothing is acknowledged that was not committed.
- WAL with a 1 GiB memory map. A second thread with its own connection does the checkpoints.
- Every prepared statement lives in `spec/Mina/Query.lean`, and `tests/plans.sh` rejects any read or write that scans or sorts.

### Bounded everywhere

| Bound | Value | When reached |
|---|---|---|
| Request head, body | 16 KiB each | 431, 413 |
| Requests of one connection per batch | 8 | the rest wait |
| Answers waiting on one connection | 256 KiB | parsing pauses |
| Answers waiting on all connections | 256 MiB | paused connections are dropped |
| Idle or stalled connection | 120 s | disconnected |
| New citizen sessions | 100/s, burst 200 | 429 |
| Submissions of one citizen | 1/s, burst 30 | 429 |

### What broke, and the fix

| Found | Cause | Fix |
|---|---|---|
| Saturated at 100,000 users, p99 6.1 s (laptop) | `SELECT max(seq) + 1` inside the insert scanned a whole index | a subquery of its own: p99 1.6 ms, CPU per request 138 to 28 µs |
| Requests unanswered on one kernel | the ring's eventfd wakeup arrived only once | the idle wait is bounded to 1 ms (`tests/kernel/eventfd_wakeup.c`) |
| AWS server killed at about 242,000 connections | the kernel reserved about 400 MB for kexec handover | boot with `kho=off` |
| 200,000 users showed p99 of 6.4 to 6.8 s | the **load generator** ran short of source ports | ten source addresses per generator: p99 0.43 s |
| Power cut loses events in `normal` mode | commits not synced; their numbers are reused | **open**: use `MINA_SYNC=full` where power may fail |

More in [docs/OPTIMIZATION_LOG.md](docs/OPTIMIZATION_LOG.md).

## Measurements

One server under test and two `c7i-flex.large` load generators in one availability zone in Sydney. Each simulated user keeps a connection open and sends about 0.1 request per second. Plain HTTP over the private network, no TLS. The runs of 200,000 users and more used extra memory settings on the server.

| Users | Hold | `MINA_SYNC` | Requests/s | Errors | p50 | p99 | CPU | Server memory, peak |
|---:|---:|---|---:|---:|---:|---:|---:|---:|
| 1,000 | 60 s | full | 100 | 0 | 1.1 ms | 5.1 ms | 3 % | 42 MB |
| 10,000 | 90 s | full | 1,000 | 0 | 0.9 ms | 5.6 ms | 8 % | 87 MB |
| 50,000 | 120 s | full | 5,000 | 0 | 1.9 ms | 11.5 ms | 18 % | 246 MB |
| 100,000 | 150 s | full | 10,004 | 0 | 6.0 ms | 22.5 ms | 29 % | 445 MB |
| **200,000** | 180 s | **full** | 20,007 | 0 | 9.6 ms | 430 ms | 49 % | 887 MB |
| **250,000** | **300 s** | normal | 25,012 | 0 | 3.0 ms | 504 ms | 79 % | 1,222 MB |
| 250,000 (30 Nov) | 180 s | normal | 25,063 | 0 | 1.4 ms | 21 ms | 56 % | 1,186 MB |

The two 250,000 runs differ widely in delay and CPU; the cause was not investigated. The maximum throughput was not measured. Every step keeps its logs, summaries and checksums: [bench/reports/aws](bench/reports/aws/README.md).

### The arithmetic of one small machine

- **Time budget.** 250,000 users × 0.1 request/s = 25,000 requests/s, so one core has **40 µs** per request. At 79 % and 56 % CPU, the two runs spent about **32 µs** and **22 µs**, more than half of it in the kernel.
- **Memory ceiling.** At 250,000 users the server process itself held only about **74 MB** of resident memory, out of a peak of about 1.2 GB charged to the service. The price of a connection is paid in the kernel: on the laptop, 394 MB of a 441 MB peak at 100,000 users was kernel memory. At 300,000, about **1.5 GB** was kernel memory (roughly 5 KB per connection) on a machine with 1,906 MB. All 300,000 connected twice, and the server was killed about 8 seconds later.

The 300,000 target was **not reached**. These are virtual users from load machines, not people on phones across a city.

Other figures (development machine): Lighthouse performance 100 for all three applications under simulated mobile conditions; citizen JavaScript 104 KiB gzip with three languages, which misses the under-100 KB target. Full report: [docs/REPORT.md](docs/REPORT.md). Blocked work: [docs/PENDING.md](docs/PENDING.md).

## What is proved, and what is tested

**The theorems are about a model written in Lean. They do not prove that the generated C, the runtime or SQLite are correct.** The kernel checks every theorem at build time, and `tests/proofs.sh` confirms there is no `sorry`, no new axiom and no `native_decide`.

The gap between model and machine is covered by testing. Recorded results, with their commits and environments in [docs/REPORT.md](docs/REPORT.md) and [docs/BASELINE.md](docs/BASELINE.md):

| Check | Recorded result |
|---|---|
| Native reads against the reference SQL | 1,000,000 random requests, 0 mismatches |
| Server against the executable Lean oracle | 50,000 requests, 0 differences |
| Planted bugs | detected by the differential test, the oracle, the crash test and the parser fuzz cases tried |
| Forced crashes (`kill -9`) | 26 crashes, 46,361 acknowledged events, none lost or duplicated |
| Simulated power cuts, `full` | 90 cuts, 42,900 acknowledged events, none lost |
| Simulated power cuts, `normal` | 90 cuts, **14,954 of 74,669 lost**, database intact |
| Parser and network fuzzing under sanitizers | 10.1 million rounds and 192,599 damaged-connection requests, no report |

The oracle shares the field rules and transitions with the server, so an error in those rules would not show. Real hardware has not been power-cut.

## Beyond MINA

### What happens when the rules change every week?

A fair question for any product team. In MINA the specification holds the data, rules, schema, queries and API contract, together with the theorems. Change a rule there, run `(cd spec && lake exe derive ../gen)`, and build: Lean rechecks the proofs and fails if one no longer holds, and the build stops if the checked-in code differs from a fresh generation. Interfaces and the transport live outside Lean and change at normal speed. A change to what a request *does* may also need the hand-written handler template.

The practical advice is to formalise the few invariants that really hurt when broken, and keep the proofs small.

### Where the pattern could apply

These are ideas, **not tested** here:

| Domain | Invariants worth specifying |
|---|---|
| Fintech | ledger and transaction consistency |
| Messaging | ordering, delivery, deduplication |
| E-commerce | inventory and checkout correctness |
| Booking | reservations and concurrency |
| Logistics | routing and state transitions |
| SaaS | database access patterns and API efficiency |

Not every application benefits from the same optimisations, and each must measure its own capacity. The method fits best where many people often ask for updates to a feed per area or group. [docs/REUSING.md](docs/REUSING.md) shows which files to keep and which to replace.

## The first application: disaster communication

In a disaster the network is the first thing to fail and the last to come back. MINA takes this position: the device owns a report until the server confirms it, and the server confirms only what it has committed.

- A report is written to the phone first, with a client-chosen 16-byte event id. It can be filed with no signal at all.
- Reconnecting, retrying or replaying the outbox cannot create a second incident or lose a page.
- A responder's acknowledgement, status change or resolution is itself an append-only event, so the reporter sees it when the phone reconnects.
- Citizens never receive a report's text or location.
- A restore moves sequence numbers forward and changes the database generation, so clients synchronise again and resend with the same event ids.
- `MINA_SYNC=full` is what makes an acknowledged write survive a power cut.
- The citizen app is in English, Hindi and Marathi; the Hindi and Marathi wording has not been checked by a second speaker.

## Quick start

Requirements: Linux 6.1 or newer with `io_uring` on x86-64, a C compiler, `curl`, `unzip`, `sha256sum`, and Lean 4.35.0 through [elan](https://github.com/leanprover/elan) (pinned in `spec/lean-toolchain`). The tests also need `sqlite3`, `jq` and `openssl`.

```bash
./build.sh              # check the specification, generate C, compile the server and tool
sqlite3 mina.db < gen/schema.sql
export MINA_SECRET="$(openssl rand -hex 32)"
MINA_DB=mina.db bin/mina-server &
```

The API is then at `http://127.0.0.1:8080`. For the web applications use `./build.sh web` (needs Node 22 and pnpm), which compiles the citizen app at `/`, the responder dashboard at `/command/` and the Observatory at `/observatory/`.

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
bench/micro.sh          # native against SQL cost, in process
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
| `MINA_SYNC` | `normal` | `full` syncs at every commit, so acknowledged writes survive power loss, at some 6 ms of latency on the development laptop. With `normal` a power cut loses recent ones, and clients can then miss new events: use `full` where power may fail |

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

Browsers allow service workers and location only on `localhost` or over HTTPS, so a phone needs a TLS proxy in front of the server.

## Benchmarks

```bash
bench/mina.sh 10000 20 90 20          # MINA workload on a fresh seeded database

cc -O2 -pthread -DWORKLOAD='"workload_health.h"' -Ibench -o bin/loadgen bench/loadgen.c
MINA_DB=mina.db MINA_SECRET="$(openssl rand -hex 32)" MINA_PORT=3000 \
  bench/run.sh bin/loadgen 10000 20 60 25 -- bin/mina-server
```

Needs unprivileged user namespaces, a systemd user session and `jq`. Loopback results from one machine are not comparable with a two-machine measurement.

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
