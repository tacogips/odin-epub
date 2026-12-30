# odin-epub

A bounded, on-demand EPUB reader for Odin. It indexes the archive, spine and
table of contents when a book is opened, converts a chapter only when it is
requested (or all chapters in one `import_all` pass), and hands the caller
plain UTF-8 text with semantic spans, blocks, internal links and inline image
placeholders. The library never executes markup, follows URLs, extracts
members or turns archive names into host paths. It has no renderer, database,
network, CLI or user state, and no dependency beyond Odin `core:` and `base:`.

Source provenance: tacogips/bukko 4ed141e, separated via ed18add. The root
package and its `policy` subpackage are the reviewed sources; this repository
adds the standalone gates described below.

## Using the library

Pin this repository as one submodule and import its root as the sole public
entry point, for example `import epub "vendor/odin-epub"` relative to the
consumer's package or collection. Do not import `policy` directly: it holds the
pure fixed-width decisions shared with verification and is reached through the
root. The root package builds with and without the test directories.

Platforms: the library, its tests and every gate here were written for and are
only exercised on macOS. `open_file` (`file_darwin.odin`) is the only code that
uses a macOS API; `open_bytes` is platform neutral Odin, but no other platform
is tested and none is claimed. No HTML or script is ever executed.

### Reading a book in memory (Noko and other text consumers)

`tests/epub/noko/main.odin` is a complete, tested caller that converts one
bounded Japanese book into ordered text without touching the filesystem beyond
reading the book file the caller names:

```odin
summary: epub.Summary
defer epub.summary_destroy(&summary)       // owns its text, outlives the book
{
	book: epub.Book                        // keep the address stable
	epub.open_bytes(&book, data, "book.epub").code == .None   // copies data
	defer { epub.close(&book); epub.destroy(&book) }
	epub.import_all(&book, &summary).code == .None            // all or nothing
}
view := epub.summary_view(&summary)        // pages, index.paths, index.titles
for page, i in view.pages { /* view.index.paths[i], view.index.titles[i], page */ }
```

Pages come in spine order, one per spine occurrence (a repeated spine entry
appears again). Copy any text you keep before `summary_destroy`. On failure no
partial summary is published and the destination stays empty with a typed
`Cause`. `check_core.py` compares this caller's output with independently
written Japanese pages, titles and paths for stored and deflated NAV and NCX
books.

## Reader API

Use `open_bytes` for an immutable copy of host-supplied data or `open_file`
for a local regular file on macOS. `supports_path` checks only the extension.
Pass `Options.has_expected_hash` and the expected SHA-256 digest when the caller
knows the book identity; a mismatch is refused before publication.
Open builds a cold index and TOC without reading ordinary chapters.
`info`, `count`, `title`, `toc_count` and `toc_at` borrow the book's metadata.
Before the first successful publication, `title(book, index)` returns the
first matching navigation label or Chapter N. The published title uses
the first visible nonempty heading, then the head title, then Chapter N.
It survives section eviction. Explicit NAV and NCX labels stay unchanged.
TOC rows retain their fragments. After conversion, `has_line` distinguishes
a resolved first line (zero) from a missing ID. Both the title and these
line hints survive eviction. A new jump resolves against the live section.

Keep the addresses of Book, Job and Lease stable for their whole lifetime.
Do not copy a live handle. The owner serializes all calls except `run`.
Supply an allocator usable on both the owner and worker threads.

1. Call `request_toc` or `request`. The focus and at most two immediate
   neighbors form the resident window (three residents, three leases and one
   physical job at most).
2. Give `begin` an empty Job. Transfer an Issued job to a worker for
   `run`. Join the worker before calling `finish` on the owner thread.
   `abandon` can consume an unstarted or joined job. Never access the
   Job concurrently with its worker.
3. A new request revokes the old authority immediately. The old Job still
   occupies the worker slot until consumed. A stale result cannot replace
   a resident section. Call `retry` to reschedule an accepted failure.
4. On Ready, `acquire` a Lease and borrow the text, semantic `Text_Span`
   and `Text_Block` slices via `view`. They are plain data: half-open UTF-8
   byte ranges, ascending and non-overlapping, with a `Text_Role` that
   names the source meaning. Colors, fonts and layout belong to the caller.
   Treat all view data as read-only. Each link carries its raw decoded href and
   a half-open display byte range. `request_link(&lease, i)` follows an
   internal target while the lease is valid. Fragment-only links keep the
   current spine occurrence, explicit paths select the first match. Missing,
   unsafe or external destinations stay inert. Consume `take_jump` once and
   match its book and generation to the current request before moving a view.
5. `release` each lease, including after eviction or close. `close` revokes
   remaining work. Drain the outstanding Job before `destroy`. Busy leaves
   the owner intact.

Chapter conversion handles paragraphs, headings, inline emphasis, code
and fragment anchors. Only chapter bodies recover HTML, including loose
text, implicit paragraph/list-item ends, raw script/style and missing
closing tags. After 96 structural frames the reader flattens deeper
content, preserving visible text and breaks. This is a bounded reader,
not a complete HTML parser. Lists use hanging indents and checked
decimal counters. Quotes, horizontal rules and preformatted lines carry
semantic roles and blocks.

### Lenient chapters

Set `Options.lenient` on `open_bytes` or `open_file` to accept zero-padded
numeric references of any length and references with a leading plus sign.
Invalid UTF-8 subparts become U+FFFD. Chapters that exceed 16 MiB after repair
fail with `Limit` at `Decode`. A complete first top-level DOCTYPE is skipped.
Custom entity references stay literal, and external entities are never loaded.
Container, package and navigation parsing use the strict rules in either mode.

Pass the same `lenient` setting to `open_indexed` that you used when creating
the record with `import_all`. The index format carries no mode flag. Reimport
before switching modes because titles, text offsets and line numbers can differ.
The default is strict.

### Inline images

For each visible image the converter emits an italic placeholder using alt
text or the title and records the reason in the borrowed `images` array. More
than 512 occurrences fail the chapter. `visit_rasters` lends validated bytes
(extension, magic and ZIP integrity checked) to a callback only for its
duration, identifies duplicate references by their original occurrence, and
budgets 64 MiB of compressed input and 64 MiB of expanded output per visit. The
library does no decoding and has no display dependency. Remote or malformed
images keep their text.

### Cover images

`visit_cover_rasters(&book, user, visit)` offers candidate cover images to a
synchronous callback `visit(user, key, data) -> Cover_Decision`. It needs only an
open book, so no chapter has to be demanded first. Candidates come in three
tiers. The first is the manifest item named by the first `meta` in the metadata
whose trimmed `name` is `cover` and whose trimmed `content` is nonempty. The
content must equal the trimmed manifest ID exactly and a missing target never
promotes a later `meta`. The second is every item whose `properties` contain a
whole `cover-image` token. The third is every other item with a trimmed media
type of `image/` and a nonempty subtype. Names, tokens and media types compare
ignoring ASCII case. IDs and paths stay exact. Manifest order breaks ties in
each tier and an archive member is offered once, at its best tier, however many
items name it. References resolve through the same checked, OPF-relative rules
as chapters. There is no raw path, filename or network fallback.

Only members with a PNG, JPEG, GIF or WebP name whose bytes carry the matching
signature are offered. The bytes are borrowed read-only for the call, so copy
them before returning if they must live longer. `key` equals the key
`visit_rasters` reports for the same member. The callback returns `Decline` to
move on, `Accept` to stop with `Done` or `Cancel` to stop with `Abandoned` and
`Cancelled`. A signature cannot certify decoding or rendering, so the caller
decides whether an image works.

| Result | Meaning |
| --- | --- |
| `Done` | the callback accepted an image |
| `Abandoned`, `Cancelled` | the callback cancelled |
| `Absent` | every candidate was declined or skipped and none was damaged |
| `Failed`, `Corrupt`, `Asset` | no acceptance and at least one empty, mislabeled or corrupt member |
| `Failed`, `Limit`, `Asset` | the per-member or total byte limit stopped the visit |
| `Failed`, `Out_Of_Memory`, `Asset` | scratch or the member buffer could not be allocated |
| `Rejected`, `Invalid`, `Closed` or `Busy` | refused before any work, with no callback |

Damage is only remembered, so a later acceptance, cancellation or hard failure
wins. A visit pays for each member before opening it, at most 20 MiB compressed
and 16 MiB expanded per member and 64 MiB of each in total, with no refunds for
damaged or declined members. Unresolved, unsafe, missing and unsupported items
are skipped. A cover hint adds no admission rule, so books that opened before
still open and indexes keep their version. A visit holds the owner for its whole
duration. From inside the callback, close, destroy, import, demand, job
publication, lease release, another cover visit and `visit_rasters` are refused
with `Busy`, while `run` on a worker and read-only views keep working. Leases and
jobs issued earlier stay valid.

## Full import and reopening

On an unused cold book call `import_all(&book, &summary)` on a worker.
Each occurrence passes through the same converter and its rich payload
is freed before the next. An optional visitor may inspect one borrowed
section synchronously. It must not reenter the book or publish partial
results. Cancellation and failure discard all staged pages.
The summary owns its strings independently of the book. Treat the
contents of `summary_view` and `summary_index_view` as read-only.

To reopen, pass `idx := summary_index_view(&summary)` as `Options{index=&idx}`.
Both open paths validate and copy it synchronously. The caller may then
call `summary_destroy(&summary)`. Only use indexes from a trusted import.
Digest, version, mode, dimensions, spine paths, bounds and encoded TOC
size are checked and stale records are rejected without fallback. The digest
alone cannot authenticate caller-supplied labels. An indexed open reads no
NAV, NCX or chapters. Use `stats` to distinguish full import reads from lazy
conversion.

`encode_index` output belongs to the caller. BKEP v1 starts with ASCII BKEP,
then five little-endian u32 values (version, navigation source, asset mode,
occurrence count, row count) and the raw 32-byte SHA-256 archive digest.
Strings are a u32 byte length followed by UTF-8. Each occurrence stores path
and title. Each row stores four u32 values (index, depth, line presence and line
number), then label and fragment. `open_indexed` expects caller-verified record
bytes, checks the archive digest and copies the accepted metadata.

## Limits

Extents and inclusive charges are checked before slicing, allocating or
inflating: 256 MiB archive, 16,384 entries, 16 MiB central directory, 20 MiB
compressed and 16 MiB expanded per entry, 8,192 spine occurrences, 128 MiB of
summed chapter reservations (repeats count), 8 MiB of text and of encoded TOC.
Refused charges leave totals unchanged. Archive names are never URL-decoded and
traversal, symlink, overlap, bad CRC, trailing-data and malformed deflate cases
are refused. A damaged unused chapter still indexes and fails only when read.

## Verification

A fresh checkout uses the pinned toolchain in `mise.toml` and the pinned
`vendor/raven` submodule.

```sh
git clone https://github.com/tacogips/odin-epub.git
cd odin-epub
git submodule update --init vendor/raven
mise trust
mise install
mise run build:raven
mise exec -- bin/raven veil install --check
mise run verify:formal
mise run --jobs 1 test          # all eight gates
```

The Veil check must report `ready` before verification. If setup is needed,
the operator runs `mise exec -- bin/raven veil install` once on the machine.

`bin/raven home` prints the checkout's output directory. The native gates
use private `bin/raven builds run` directories, which Raven removes on success
and retains on failure. For older checkouts, run `bin/raven builds unlink`
once to remove the `.raven` link and keep its output.

| Task | What it proves |
| --- | --- |
| `verify:packages` | `deps.py` on root, `policy` and two consumers lists exactly the expected local directories; production files import only Odin packages and `policy`, declare no `foreign` code and keep Apple imports in `file_darwin.odin`; a compiling staged transitive forbidden import is rejected by name between clean passes; native links are system libraries only |
| `verify:epub-core` | the public caller builds against this checkout and a vendor-free copy of the production sources (debug; the release check adds `-o:speed`); stored/deflated NAV/NCX books give exact T1,T2,T1 Japanese pages, ranges, blocks, image fallback, link targets and TOC lines; lazy, full import and indexed output agree; six malformed inputs, allocation sweep, handle refusals, oversize ID and deep nesting; the Noko caller above |
| `verify:epub-zip` | seekable, signed and unsigned descriptor archives, hostile headers, CRC, deflate and trailing data, OPF allocation failure, navigation fallback, in unoptimized builds, plus speed builds in the release check, with memory tracking |
| `verify:epub-demand` | Eight directed scenarios plus 100 traces of 40 steps for seeds 12345 and 67890, all 208 replayed through the public Odin API; image, link, HTML recovery, rollback and codec checks; three stale-publication mutants must each fail with one specific assertion after a pristine pass |
| `verify:epub-cover` | Ten directed runs and 100 traces of 30 steps for seeds 12345 and 67890, replayed state by state through the production policy decisions in debug builds, plus speed builds in the release check, then four disposable policy copies that each reverse priority, bypass deduplication, admit an overrun or ignore cancellation must fail with the intended mismatch before a clean restored replay |
| `verify:epub-policy` | Definition audit and assumption reports for 36 Lean theorems, including cover selection (every eligible member exactly once at its minimum rank, in rank order), checker negatives, and 2526 evaluations compared across Lean, independent Python and production Odin in both builds |
| `verify:formal` | Lean proofs with their axiom audit, 18 directed Quint runs, 1000 simulated histories per model and every reachable state of `cover.qnt`. Safety for `demand.qnt` is checked by simulation |
| `verify:epub-lenient` | Python UTF-8 replacement vectors, real EPUB fixtures in both decode modes, allocation failure cleanup, full import and indexed reopening, and four mutations checked against their intended failures |

`verify:epub-core` also drives the public cover visit on real archives with stored
and deflated images, Unicode and escaped paths, duplicates, missing, unsafe,
unsupported, empty, mislabeled and corrupt members, hint tiers, case and
whitespace variants, byte limits at their boundaries, reentry from the callback,
old leases and jobs, handle states and an allocation failure sweep. Root unit
tests under `verify:epub-zip` cover ranks, order, debits and outcomes.

The proofs cover arithmetic, windows, issuance and publication decisions. They
do not establish parser or allocator safety. See `tests/epub/archive.md`,
`tests/epub/demand.md` and `tests/epub/policy.md` for details. This checkout
records no gate results: run the tasks above to produce current evidence, and
treat any gate that did not run as unverified.
