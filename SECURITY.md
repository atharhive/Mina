# Security policy

MINA is a disaster communication system and holds reports from people in danger. Treat a
vulnerability here as a safety issue, not a code review comment.

## Supported versions

Only `main` is supported. There are no maintained release branches yet.

## Report a vulnerability

Use GitHub's private vulnerability reporting:
<https://github.com/atharhive/Mina/security/advisories/new>

Do not open a public issue, a discussion, or a pull request that demonstrates the problem. Do
not test against <https://mina.shipped.live> or any deployment you do not own; run the server
locally from `main`.

Include, as far as you can:

- the affected route, binary or module, and the commit you tested;
- the smallest request or input that shows the problem;
- what an attacker gains (for example reading another region's reports, forging a responder
  token, denying submissions, or an acknowledged write that is lost);
- whether the problem is in the C runtime, the generated layer, the Lean specification, or the
  web applications.

## What to expect

- Acknowledgement within **24 hours**, including weekends.
- An initial assessment within 3 working days, and a fix or a mitigation plan for confirmed
  issues as fast as the severity requires.
- Credit in the advisory if you want it, and a copy of the fix before publication.

## Scope

In scope: the server (`runtime/`, `gen/`, `tools/`), the Lean specification (`spec/`), the
three web applications (`frontend/`), the backup and restore scripts, and the deployment
scripts in `deploy/`.

Out of scope: findings that require a compromised host or root, denial of service from raw
traffic volume without exploiting a defect, missing hardening headers on a local development
server, and reports produced only by an automated scanner without a demonstrated impact.

## Known limitations, stated plainly

These are documented, not secrets:

- there is no TLS in the server; it belongs behind a TLS proxy;
- the system has had no independent security review and no field testing;
- the default `MINA_SYNC=normal` can lose recent acknowledged writes in a power cut, and
  `full` is the setting for deployments where power may fail;
- a restore loses writes accepted after the backup from devices that never reconnect.

See [docs/PENDING.md](docs/PENDING.md) for the current list of blocked work.
