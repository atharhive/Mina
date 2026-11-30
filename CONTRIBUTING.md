# Contributing to MINA

MINA is a research system, but the code is treated as production: small signed commits, tests
for every change, and no claim without a command behind it. This file says how to get a change
merged.

## Before you start

- Read [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) and the part of [docs/PROOFS.md](docs/PROOFS.md)
  that covers what you are touching.
- For anything larger than a typo, open a discussion or a draft pull request first. The design
  constraints (one writer, append-only events, generated application layer) are not negotiable
  without a proof or a measurement.
- Never test against <https://mina.shipped.live>. Run your own server.

## Set up

Requirements: Linux 6.1 or newer with `io_uring` on x86-64, a C compiler, `curl`, `unzip`,
`sha256sum`, Lean 4.35.0 through [elan](https://github.com/leanprover/elan), and for the tests
`sqlite3`, `jq` and `openssl`. The web applications need Node 22 and pnpm 10.33.1.

```bash
git clone https://github.com/<you>/Mina.git
cd Mina
./build.sh
tests/unit.sh
tests/contract.sh
```

For the web applications:

```bash
cd frontend
pnpm install --frozen-lockfile
pnpm -r typecheck
pnpm test
```

`pnpm test` runs the shared sync engine tests, including an integration test that starts
`bin/mina-server` if it has been built. Build the server first, or that test fails.

## Change the specification, not only the output

`gen/` is generated from `spec/`. If a change affects the data model, the schema, the queries,
the routes, the constants or the serialisers, make it in Lean and regenerate:

```bash
(cd spec && lake exe derive ../gen)
./build.sh
```

`./build.sh` fails when a checked-in file in `gen/` differs from what the specification derives.
Do not edit `gen/` by hand.

## Tests

Run the gate that covers your change, and paste the command and result in the pull request.

| Change | Minimum gate |
|---|---|
| `runtime/`, `tools/` C | `tests/unit.sh` under ASan and UBSan, then `tests/contract.sh` |
| Parsers or transport | the above plus `tests/fuzz.sh 60` or `node tests/netfuzz.mjs` |
| `spec/` | `./build.sh`, `tests/proofs.sh`, `tests/diff.sh`, `node tests/oracle.mjs` |
| `frontend/` | `pnpm -r typecheck`, `pnpm test`, and the matching Playwright suite |
| Docs only | no test, but check every link you touched |

An oracle difference is a bug in the server or in the specification. Say which one in the pull
request.

## Pull requests

- One concern per pull request. A feature, its tests, and its documentation belong together;
  an unrelated refactor does not.
- Title: `type(scope): what changed`, in the imperative, with types `feat`, `fix`, `docs`,
  `test`, `bench`, `build`, `refactor`, `perf` and scopes `spec`, `gen`, `runtime`, `server`,
  `tools`, `frontend`, `bench`, `deploy`, `docs`.
- Commit messages say why, not only what. Sign commits if you can (`git commit -S`); the
  maintainer does.
- Plain English, no emojis, no em dashes. Use a comma, a colon or a hyphen.
- Include the measured effect if the change is a performance change, and the failing case if it
  is a correctness change.

## Review and response

The maintainer answers every issue and pull request within **24 hours**, usually sooner. That is
a first-response promise, not a merge promise: a change to the specification or the transport
may take several rounds.

## Security

Do not open a public issue for a vulnerability. Follow [SECURITY.md](SECURITY.md).

## Conduct

Participation is covered by [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md).

## Licence

By contributing you agree that your contribution is licensed under the GNU Affero General Public
License, version 3.
