---
name: raven-quint
description: Specify transitions in Quint and reproduce ITF divergences in Odin.
---

Write the invariant independently of the implementation. Record the operation and
all inputs in the post-state, using op = "init" initially. For an invariant that must hold, use
`bin/raven quint verify MODEL --invariant NAME`. For a witness or mutant that
must violate an invariant, use `bin/raven quint refute MODEL NAME`. Exit 3 means
no verdict. Run `mise run verify:formal` for the project's models and proofs. Add typed dispatch callbacks
in replay and compare every observable after initialization and each action.
Never populate actual outputs from expected fields. Run the owning native replay gate and
retain the failing ITF path and seed. Use `bin/raven quint shrink INPUT NEW_FILE` for
deterministic step failures. Replay the shortened file before and after fixing
the implementation and keep it as a regression case.

For typed models, read `vendor/raven/examples/kv_lease/raven.model.json` as an example.
Write your own `PACKAGE/raven.model.json` and map every input and observable to its
Quint declaration. After editing it, run
`mise exec -- bin/raven quint codegen PACKAGE/raven.model.json`. Review the generated
types and adapters, then use `check-codegen` with the same manifest to detect drift.
Use the Driver callbacks to apply only decoded inputs and compare actual fields
with the expected state. Copy borrowed strings and collections before retaining
them across steps. Run the owning native replay gate with the generated traces. For a typed
failure, pass the compiled failing runner to `shrink INPUT NEW_FILE --runner BIN`
and verify the reduced trace also passes under the corrected runner.
