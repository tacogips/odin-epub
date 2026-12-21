# EPUB policy verification

Run `mise run verify:epub-policy` from the checkout root. The command works in
a private `raven builds run` directory under the checkout's Raven home. Raven
removes it on success and keeps it, printing its path, when a check fails. The
reader uses the `policy` package without a Lean runtime. The gate also runs the
`policy` and `tests/epub/policy` Odin tests in `-o:none` and `-o:speed`
builds with memory tracking.

The proof covers inclusive limits and checked arithmetic, the bounds of a
charge fold with and without deduplication, focus windows, serial exhaustion,
and ticket authority. The finish model describes the owner decision after a
physical job identity check. Its unchanged outcome means that the running
slot stays running and publication is false. It does not prove the lifetime
of buffers, cancellation ordering in a worker, or the ZIP reader.

Cover selection adds 16 theorems. For every finite list of ranked
candidates (rank, member) in manifest order, scanning ranks 1 to 3 in order
and dropping a member already offered (`cover`) offers each eligible member
exactly once (`cover_nodup`, `cover_exact`), at its minimum rank
(`cover_min_rank`) and in nondecreasing rank (`cover_sorted`). `rank_spec`
gives legacy over hint over image. The rows below add 8 rank decisions and
1885 selections over every list of up to three candidates with ranks 0 to 3
and members 0 to 2, compared with an independent Python oracle that takes each
member's smallest (rank, position) pair and sorts. Parsing, ZIP integrity and
memory lifetime stay native test obligations.

The 633 original comparisons in each build exercise 343 arithmetic cases, 49 serial
cases, 121 window cases, 112 authority cases and 8 publication decisions. The
publication decision (`publishes`) is the production guard that lets one
accepted success replace the resident semantic payload, title and line hints
together; `install_spec` and `rejected_keeps_all` prove that every other
completion leaves all three untouched. Python uses unbounded
arithmetic. Lean evaluates the definitions in the audited module. Odin calls
the public policy functions. Reports must agree on all inputs and outputs,
including the rejected totals. The check rejects missing and duplicated
observations. The public and internal Odin tests also cover target shape
and serialized size estimates.

Archive, rich-content and demand-controller acceptance require their own
fixtures, models, replay and review. This check does not publish a reader
acceptance manifest.

## Proof audit in a consumer checkout

`raven lean prove` and `raven lean olean` locate `lean-odin/audit_axioms.py`
relative to the working directory, which only the Raven checkout has. This
checkout compiles `EpubPolicy.lean` with `lean -DwarningAsError=true`, then runs
the pinned `vendor/raven/lean-odin/audit_axioms.py` (`axioms`, then `defs` on
the compiled module) from the checkout root, so the audit's scratch directory
stays under `.raven`. The "axiom audit ok" and "definition audit ok" markers are
still required. This replaced the failing `raven lean` call in
`tests/epub/check_policy.py`; it has not been re-run by the implementer and is
pending the verifier.
