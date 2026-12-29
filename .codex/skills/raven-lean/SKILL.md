---
name: raven-lean
description: Prove Lean 4 functions, maintain scalar Odin bindings and test native calls.
---

State the theorem at the design stage, before the Odin code. Prove it when that
part is finished; the other proofs wait for the final `mise run test`.

Use `raven lean audit-file axioms FILE` for a standalone proof audit and
`raven lean audit-file defs FILE` for definitions. The pinned Raven binary
embeds the audit program. This checkout runs both through `.raven/raven`
and checks the assumptions of each named theorem.

Define the full mathematical contract first. Prove it in proofs/Verified.lean
without sorry, admits or new axioms. Run `mise run prove`. Export a raven_ symbol
with unsigned fixed-width parameters and return type. Use
`mise exec -- raven-lean bindings` and inspect the generated ABI diff.
Call raven_initialize once from main before invoking exports. Exercise zero,
boundary and maximum inputs with `mise run run`. Review assumptions at the C
boundary separately from Lean theorems.
