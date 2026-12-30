---
name: raven-lean
description: Prove Lean 4 functions, maintain scalar Odin bindings and test native calls.
---

Define the full mathematical contract first. Prove it in tests/epub/proofs/EpubPolicy.lean
without sorry, admits or new axioms. Run
`mise exec -- bin/raven lean prove tests/epub/proofs/EpubPolicy.lean` for the
policy proof and `mise run verify:formal` for all discovered proofs and models.
Run `mise run verify:epub-policy` for the definition audit, the theorem inventory
and the Lean, Python and Odin vector comparison.
Review assumptions at the C boundary separately if a project exports Lean symbols.
