# Show HN draft

**Title**

`Show HN: MINA - offline-first disaster comms on one C server`

**Body**

I built MINA because disaster apps assume the network works exactly when it does not. A report
written during an outage has to survive the phone dying, the retry, and the server crashing after
it says yes.

The server is one C translation unit: SQLite plus a runtime on Linux io_uring. The application
layer (data model, schema, SQL, routes, serialisers, transition rules) is specified in Lean 4 and
generated into C. The build fails if the checked-in generated files differ from what the
specification derives.

What is actually proved: native B-tree read plans equal the reference SQL, retries are idempotent,
cursors never skip an event, and a resolved incident is final. The kernel checks every theorem,
and a script confirms there is no `sorry` or extra axiom. That is a proof about the model. The C
is tested against the model and against SQL; it is not proved correct.

Measured on one AWS vCPU with 2 GB: 200,000 concurrent virtual users for 3 minutes with every
acknowledgement synced to disk, and 250,000 for 5 minutes without syncing each commit, no errors.
The 300,000 target was not reached: all 300,000 connected twice, then the 2 GB machine ran out of
memory seconds later. Logs, summaries and failures are in the repository.

Three web applications are served by the same binary: a citizen app that files reports offline,
a responder dashboard, and an engineering Observatory.

It is not ready for real use: no independent review, no field testing, and no claim to replace
official emergency services. The 250,000 number is virtual users on one machine, not people in a
city.

Live demo: https://mina.shipped.live
Source: https://github.com/atharhive/Mina

Happy to answer questions about the io_uring transport, the Lean generator, the sync protocol, or
why the 300,000 run failed.
