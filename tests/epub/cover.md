# Cover raster visit

Proposed contract for independent review. Implementation waits for approval.

## Public boundary

Add `visit_cover_rasters(book, user, visit)` to `epub`, returning the existing
`(Status, Cause)`. A live open Book suffices even before chapter demand.
The synchronous visitor receives the user pointer, the same archive-local
key as `visit_rasters` and read-only borrowed bytes. It returns Decline to
continue, Accept to stop with Done and no error, or Cancel to stop with
Abandoned and Cancelled. Only Accept yields Done. A signature cannot certify
decoding or rendering. The caller decides whether the image works.

Return Absent with no error after clean exhaustion, including all declines.
Skip unresolved, unsafe, missing and unsupported members. Remember the first
damaged candidate (empty, wrong signature or corrupt ZIP data), continue
to later candidates and return Failed with Corrupt in Asset if exhausted.
A later acceptance, cancellation or hard failure wins. Stop immediately on
Limit, allocation failure or other operational failure with Failed and the
specific cause. Reject nil visitor, invalid or destroyed book, closed book
and conflicting visits before loading, using Invalid, Closed or Busy as
appropriate. No callback or further load follows a terminal decision.

## Selection invariant

Each resolved member occurs once at its smallest eligible pair of tier and
original manifest position. Offers form the ordered sequence of successful
signature checks up to the first stop. Even failed loads and declined offers
consume their member. Identity is the validated ZIP member across aliases.
Distinct members may contain identical content.

1. Use the first direct metadata meta whose trimmed name equals cover and
   whose trimmed content is nonempty. Match that content to the trimmed
   manifest ID exactly. A missing target never promotes a later meta.
2. Select items with a whole cover-image token in properties, split on XML
   whitespace.
3. Select remaining items with trimmed image media types (`image/` with a
   nonempty subtype).

Fold ASCII case only for cover name, token and media comparisons. Keep XML
names, IDs and member paths case sensitive. Explicit hints need no media
match. Use the existing strict control parser and the member already found
by OPF-relative `resolve_reference` in Manifest mode and `zip_lookup`.
Never retry a raw path, scan filenames, fetch a URL or consult the filesystem.

Capture the legacy target and private item flags and ordinal during
`package_index`. Compute cover ranks after parsing all metadata. Keep
the existing ID sort, duplicate checks and spine lookup. Reconstruct order
in bounded visit scratch by ordinal and scan three tiers with a directory
index bitset. Keep no XML scratch references for cover lookup after indexing.
A cover hint adds no book admission rule. Rebuild hints on indexed open
without changing persistence, import, navigation or chapter behavior.

## Work and lifetime

Bound scratch and scans by MAX_MANIFEST_ITEMS and MAX_ZIP_MEMBERS.
Use `raster_format` before admission and `matches_raster` after successful
`zip_load`. For each distinct supported member check compressed and inflated
sizes against MAX_COMPRESSED_BYTES (20 MiB) and MAX_ENTRY_BYTES (16 MiB)
and independent remaining MAX_RASTER_INPUT_BYTES and MAX_RASTER_OUTPUT_BYTES
(64 MiB each). Compare unsigned sizes before subtraction, allocation or
opening. Equality fits. Stop on the first overrun. Debit both once before
loading with no refunds on damage or decline. No prefetch.

Serialize on the existing owner thread. Guard the whole visit before
allocation and through cleanup. Block same-book reentry and mutation,
including close, destroy, import, demand, job publication and lease release.
Prevent nested cover entry from other visitor callbacks too. Preserve
existing lease validity and worker `run` on immutable data. Keep guards
per owner and off worker paths. Live handles remain address stable and
noncopyable. Validate through the live book before reading owner storage.
Retain no callback, user pointer or image. The caller copies before return
if needed. Defer `zip_release` per attempt and free scratch with the book
allocator on every exit. Never free borrowed stored data.

## Acceptance plan

- Add small private helpers beside the public API. Keep pure decisions
  independent of IO. Extend README and `tests/epub/consumer`. Check actual
  imports, compiler closure and native links through `verify:packages`.
  Keep the standalone vendor-free consumer and all existing gates.
- Run tracked Odin units and the importing consumer in `-o:none` and
  `-o:speed`. Build ordinary local EPUB archives with stored and deflated
  images, Unicode and escaped aliases, reverse ID order, repeated and blank
  metadata, case differences, whitespace tokens and near misses. Assert
  exact keys, bytes, callback order and outcomes for missing targets,
  unsafe paths, no cover, duplicate aliases, bad signatures, corrupt data,
  decoder declines, later success and interruption.
- Observe load counts and debits at exact and one-over boundaries for
  each budget, including cumulative failed attempts. Exercise allocator
  failures, repeated visits, reentrant calls, old leases, concurrent jobs,
  independent books, close and destruction. Check unchanged import, index
  versions, navigation, spine order, chapter rasters and strict XML errors.
- Extend the existing Lean policy audit and cross-language vectors.
  For arbitrary finite ranked occurrences prove that stable tier selection
  with first-member deduplication contains every eligible member exactly
  once at its minimum rank and is ordered by that rank. Compare Lean,
  independent Python and production Odin on ties, aliases and empty tiers.
  Preserve existing theorem checks and axiom restrictions. Parsing, ZIP
  integrity and memory lifetime remain native test obligations.
- Model three members with aliases, small independent budgets and bounded
  visit states in Quint. Record init and each operation and inputs.
  Check priority, uniqueness, debit before load, callback authority,
  reentry exclusion and terminal stability. Replay directed cases and
  seeds 12345 and 67890 through production decisions from an importing
  runner. Drive only from inputs and compare every observable at init
  and after each step, including order, seen set, budgets and outcome.
  Require a pristine pass, then individually reverse priority, bypass
  deduplication, admit an overrun and ignore cancellation in disposable
  source copies. Require the intended assertion for each mutant, restore
  and replay cleanly. Retain seed and failing ITF, minimize and replay
  genuine regressions before adding them under tests.
- Integrate with the pinned `mise run test` gates. Keep temporary work
  in isolated Raven run directories and durable diagnostics under the
  checked Raven root. Verification owns `git diff --check HEAD` and
  `mise run --jobs 1 test`. Record final exit status and complete log
  path for each. Incomplete output cannot establish a pass.

## Implementation notes

Pure decisions live in `policy/cover.odin` so the reader, the Odin unit tests,
the Lean vectors and the Quint replay share one source. They are `cover_rank`,
`cover_order`, `cover_admit`, `cover_settle`, `cover_exhaust` and
`cover_may_enter`. `package_index` stores each item's manifest ordinal and
tier, and `cover.odin` rebuilds the order in bounded scratch. The guard is the
owner flag `covering`. Raster visits count in `rastering` so a cover visit
cannot start inside one. Gates are `verify:epub-core` for the public archives,
`verify:epub-zip` for root unit tests, `verify:epub-cover` for the model and
mutants and `verify:epub-policy` for the Lean proofs and vectors. Compressed
sizes cannot exceed the 20 MiB member cap while expanded sizes obey 16 MiB, so
the compressed boundaries are checked by the unit tests on claimed sizes only.
