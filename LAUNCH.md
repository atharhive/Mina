# Launch handoff

What is done in the repository, and the few steps only the owner can do. No issues were opened as
part of this launch, by instruction; the good-first-issues item is deliberately omitted and the
repository points contributors at the implementation plan instead.

## Done in the tree

- Hero banner and 1280x640 social card in the product's own palette (warm paper `#f6f1e8`, ink
  `#1f1b16`, alarm `#a8201a`, trace `#1d5f73`), generated as SVG and PNG in `assets/images/`.
- README restructured: one-line description, one-command install, live link, honest static
  badges, measured results table, Mermaid architecture, API tables and deep detail under
  `<details>` drawers. Existing documentation was preserved, not replaced.
- `CONTRIBUTING.md` with setup, the gate per area, commit conventions, the 24-hour response SLA
  and the rule that `gen/` is regenerated, never hand-edited.
- `SECURITY.md` with private reporting and the known limitations stated plainly.
- `CODE_OF_CONDUCT.md`, issue forms, issue chooser and pull request template.
- `.github/workflows/ci.yml`: runtime unit tests under ASan and UBSan, and the web typecheck plus
  the four shared engine test files. The integration test that needs a built server is run
  locally by `pnpm test`, because CI does not build Lean or the server.
- `docs/SHOW_HN.md` draft.
- Repository description, homepage, topics and Discussions.

## Owner steps

1. **Social preview.** GitHub has no API for it. Open
   <https://github.com/atharhive/Mina/settings>, scroll to Social preview, upload
   `assets/images/social-preview.png` (1280x640).
2. **Pin the repository** on the profile, above the older pinned projects.
3. **Check the first CI run** at
   <https://github.com/atharhive/Mina/actions/workflows/ci.yml>. Both jobs must be green before
   the badge is believed.
4. **Post the Show HN draft** from `docs/SHOW_HN.md` on a weekday morning, US Pacific time, and
   stay in the thread for the first four hours.
5. **Optional: a demo video.** A 60 to 90 second recording of the citizen app filing a report in
   airplane mode, reconnecting, and the responder resolving it. Attach it to the release and add
   it under the hero image.
6. **Good first issues.** Not opened, by instruction. When wanted, the first three are: add a
   `--json` flag to `mina-admin token`, add a Hindi string review checklist to
   `docs/PENDING.md`, and document the Observatory's counters in `docs/ARCHITECTURE.md`.

## Facts to keep straight in public

- 250,000 virtual users for 5 minutes without per-commit sync; 200,000 for 3 minutes with every
  acknowledgement synced. 300,000 was not reached.
- The Lean proofs are about a model, not about the generated C.
- The system has no independent review and no field testing.
- MINA is not a replacement for official emergency services.
