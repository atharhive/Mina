# Pending: what cannot be done yet

Only work that is **blocked** is listed here, with what would unblock it. Work that can be done
now belongs in [IMPLEMENTATION_PLAN.md](IMPLEMENTATION_PLAN.md) instead. Remove an entry when it
is done.

| Item | Blocked because | Unblocked by |
|---|---|---|
| 300,000 users sustained | a 2 GB server runs out of memory seconds after the last connection arrives (bench/reports/aws/README.md) | less kernel memory per connection, or a machine with more memory, then a new paid run |
| CloudFront in front of the deployment | AWS refuses new distributions until the account is verified | verification by AWS Support |
| Kernel CPU profile of the loaded server (about two thirds of its time is in the kernel) | `perf` is restricted on the development machine | `sudo sysctl kernel.perf_event_paranoid=1`, which needs the machine owner's password |
| Testing on real phones and slow mobile networks | no organised test yet | devices and a test plan; HTTPS is in place |
| Coverage-guided fuzzing of the parsers | clang with libFuzzer is not installed on the development machine | installing it, which needs the machine owner's password (for example `sudo apt install clang`) |
| Power cuts on real hardware | no machine and drive that may be cut; `tests/powerloss.mjs` simulates the drive's cache only | a test machine whose power can be switched off |
| Checked Hindi and Marathi wording, and further languages | the translations were written by an AI assistant and not yet checked | a speaker of each language reviews every string |
| Review by someone other than the author, including security | all code and tests so far come from one author | a human reviewer, or an externally run review |
