## What changed

<!-- One paragraph, plain English. Why this change, not only what it does. -->

## Evidence

<!-- The command you ran and its result. A test that failed before and passes after. -->

```text

```

## Areas

- [ ] runtime (C transport, HTTP, JSON, tokens, buffers)
- [ ] generated layer (`gen/`, regenerated from `spec/`)
- [ ] Lean specification (`spec/`)
- [ ] citizen app or responder dashboard
- [ ] Observatory
- [ ] backup, restore or deploy
- [ ] benchmarks or load generator
- [ ] documentation only

## Checks

- [ ] `./build.sh` passes, and `gen/` matches what `spec/` derives
- [ ] `tests/unit.sh` passes for C changes
- [ ] `tests/contract.sh` passes for route, validation or transition changes
- [ ] `tests/proofs.sh`, `tests/diff.sh` and `node tests/oracle.mjs` pass for specification changes
- [ ] `pnpm -r typecheck` and the matching Playwright suite pass for web changes
- [ ] No emojis and no em dashes in code, tests, documentation or commit messages
- [ ] I did not test against the live deployment
