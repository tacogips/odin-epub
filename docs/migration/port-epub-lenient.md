# Lenient EPUB chapters

Opt-in reading of chapter damage that the old Rust reader tolerated. The unoptimized `verify:epub-lenient` gate passed all ten tests and detected all four mutations. The task is included in `mise run test`.
"Rust" is `src/ingest/epub_adapter/` in the frozen Bukko tree (`entities.rs`, `mod.rs`).

## Verified gap

| Input | Rust | Strict Odin behavior |
|---|---|---|
| `&#` + zeros + `65;` with `;` more than 33 bytes after `&` | `A`, any length (roxmltree `consume_reference`, or `decode_references`) | literal: `xml_decode` looks at 33 bytes, `entities.odin:40` |
| `&#+65;`, `&#x+41;` | `A`: roxmltree refuses the document, `strip_tags` then calls `decode_references`, and `u32` parsing accepts one `+`, never `-` | literal: `entity_value`, `entities.odin:14` |
| `<!DOCTYPE html [<!ENTITY boom "X">]>` and `&boom;` | see below | declaration cut at its first `>`, a stray `]>` is shown, `&boom;` literal: `chapter_html.odin:155` |
| `>` inside a quoted DOCTYPE identifier | skipped | rest of the declaration shown as text, same line |
| invalid UTF-8 in a chapter | `decode_text`: `from_utf8_lossy` | `.Markup/.Decode`: `control_init`, `control_xml.odin:31`. One such chapter fails the whole `import_all` |

**The brief and Rust differ on declared entities.** Rust never expanded one. `parse_xml` (`mod.rs:167`) refuses any
text holding both `<!DOCTYPE` and `<!ENTITY`, "because repeated expansion can exhaust memory", and `normalize_entities` has by
then escaped every unknown name. The reader therefore saw `&boom;` literally, and so it does here. Not expanding is also the
strongest bound: a reference can only produce its own source bytes, so recursion, exponential growth and external entities cannot
occur. A name from the fixed HTML table keeps its table value even when the book redeclares it, as in Rust. Rust also printed
fragments of the declaration (`<!DOCTYPE html []>`). That is an accident of `strip_tags` and is deliberately not copied.
Bounded expansion would be a new feature, see "Left open".

## Behaviour

Lenient is off by default. Off means byte-identical results to today. On changes chapters only:

1. A numeric reference is `&#`, optional `x` or `X`, optional single `+`, one or more digits of that base, `;`. There is no length
   limit. A value that `xml_character` refuses (0, surrogates, U+FFFE, above 10FFFF) stays literal, as today. Decoding is one
   pass and output is never scanned again: `&#+38;lt;` shows `&lt;`. Applies to text and attribute values.
2. The first DOCTYPE outside any element is skipped as a whole, with quotes, comments, processing instructions and the internal subset
   respected. Nothing in it is stored, expanded or opened. If its end is not found, today's rule (skip to the first `>`) applies,
   so lenient never refuses more. Later DOCTYPEs always use today's rule, so many broken ones cannot cost quadratic time.
3. Each maximal ill-formed UTF-8 subpart (Unicode table 3-7, what `from_utf8_lossy` does) becomes one U+FFFD. A byte that can start a
   valid sequence is never consumed: `E3 3C` gives U+FFFD and `<`. The repaired chapter may have at most `MAX_ENTRY_BYTES`, otherwise
   `.Limit/.Decode`. Characters XML forbids, such as NUL, still refuse the chapter.
User journey: a book has a Latin-1 `é` in chapter 7. Today its import fails with Markup. Lenient completes it and shows `caf\uFFFD`.

## Public API

```odin
Options :: struct { /* existing fields */ lenient: bool }   // last field, zero value is today's behaviour
open_indexed :: proc(dst, data, filename, record, expected, a := context.allocator, lenient := false) -> Cause
Job :: struct { /* existing fields */ lenient: bool }       // set by the library, callers do not write it
```
No new error code, package or dependency.

## Ownership and failure

- `Owner.lenient` is written once, before `init_index`. `begin` and `import_one` copy it into the Job by value, so the worker shares nothing new.
- Repaired text is written into `Section.markup`, which `free_section` already releases on every path. No second buffer: `control_init`
  then normalizes that buffer in place (`raw` and `scratch` the same slice). This is safe because its write index never passes its read
  index. Say so in a `// lifetime:` comment.
- Peak memory stays one entry plus one markup buffer, each at most 16 MiB. Failure is as today: typed Cause, Failed slot, rollback.

## What callers must do

- Use one mode per stored record. Text, byte offsets, titles and line numbers of a chapter can differ between modes, and the BKEP V1 index
  does not record the mode. A record imported strictly is reopened strictly or imported again.
- Bukko: pass `{lenient=true}` in `project_epub` (`odin/pdf_import/local/epub.odin`) and `lenient=true` to `open_indexed` in `open_saved`
  (`odin/epub_import/index.odin`), and decide about existing records. All its `Options` literals name their fields, so it compiles unchanged.

## Files

New: `lenient.odin` (four helpers), `lenient_test.odin`, `tests/epub/check_lenient.py`.
Changed: `entities.odin`, `control_xml.odin`, `chapter_html.odin`, `chapter.odin`, `book.odin`, `jobs.odin`, `import_all.odin`, `index_codec.odin`, `README.md`.
Gate registration: `mise.toml` and `tests/epub/test_mise_tasks.py`.

## Implementation steps

1. `lenient.odin`, all `@(private)`:
   - `numeric_reference :: proc(s: []byte) -> (c: rune, n: int)`. `s` starts with `&#`. Parse as in Behaviour 1 with `hex_digit`. Return `0,0` at
     the first wrong digit, as soon as the value passes 0x10FFFF, without digits, without `;`, or if `!xml_character(c)`. `n` includes the `;`.
   - `utf8_part :: proc(s: []byte) -> (n: int, ok: bool)` for nonempty `s`. ASCII: `1,true`. Lead byte gives the number of
     continuation bytes and the range of the first: C2..DF 1; E0 2, A0..BF; E1..EC, EE, EF 2; ED 2, 80..9F; F0 3, 90..BF; F1..F3 3; F4 3, 80..8F;
     otherwise 80..BF. Other leads: `1,false`. At the first missing or out of range byte at offset k: `return k,false`.
   - `repair_utf8 :: proc(dst, src: []byte) -> (size: int, valid: bool)`. A nil `dst` only measures, so both passes share one rule.
   - `doctype_end :: proc(data: []byte, at: int) -> int`. `at` follows `<!DOCTYPE`. Returns the index after the closing `>`, or -1. Forward only:
     - head: a quote skips to its match, `[` enters the subset, `>` ends, `<` fails. End of data fails in every state.
     - subset: `<!--` to `-->`; `<?` to `?>`; `<!` to an unquoted `>` (unquoted `<` fails); other `<` fails; `]` then optional space then `>` ends,
       anything else after `]` fails; other bytes are skipped.
2. `xml_decode(data, lenient := false)`: at `&#` in lenient mode use only `numeric_reference(data[i:])`; the in-place write stays valid because every
   reference is at least as long as its UTF-8. All other input takes the present path.
3. `Control_XML` gets `lenient: bool`. `control_init` keeps its signature. `convert` sets `x.lenient` after it succeeds. `chapter_html.odin` passes
   `x.lenient` to both `xml_decode` calls. The strict calls in `control_xml.odin` stay as they are.
4. `chapter_next`, in the `!`/`?` branch: if `x.lenient && !x.doctype && x.depth == 0` and the tail starts with `!DOCTYPE` in any case, set `x.doctype`,
   call `doctype_end`, and on success set `x.pos` and continue. Otherwise fall through to the present code.
5. `convert`: in lenient mode measure with `repair_utf8(nil,data)`, return `limit` above `MAX_ENTRY_BYTES`, allocate `s.markup` with that size, and if the
   input was not valid repair into it and give `control_init` that slice as `raw` and `scratch`. Strict mode runs the present lines.
6. Add the option fields and copies: `publish_book` before `init_index`, `begin`, `import_one`, `open_indexed`.
7. Write the tests and the checker below. Add a short "Lenient chapters" section to `README.md` with Behaviour and "What callers must do".
8. Run the workflow prebuild check after edits and the Odin safety checker before delivery. Run `mise run --jobs 2 verify:epub-lenient` once the code compiles.

## Acceptance tests

The chapter decoder leaves the demand lifecycle intact. Python's `bytes.decode("utf-8", "replace")` supplies an independent
oracle for maximal subpart repair. The design requires no new Lean proof or Quint model.

`lenient_test.odin` (`#+test`, names start with `lenient_`): helper tests for steps 1 and 2; strict defaults of `xml_decode`; a failing allocator at
every allocation while a lenient chapter with invalid UTF-8 is read, without a leak. Under `when LENIENT_DIR != ""` (`#config(EPUB_LENIENT_DIR,"")`)
it compares `repair_utf8` with the vector file and reads every generated archive through `open_bytes`, `request`, `begin`, `run`, `finish`, `acquire`,
`view`, once strict and once lenient. One damaged book also goes through `import_all` and `open_indexed` in both modes.

The file is also compiled without `EPUB_LENIENT_DIR`: `verify:epub-zip` tests the root package and `verify:epub-demand` tests a package
that imports it, both with `-vet`. Every import must pass vet with the define empty and with it set. `core:os` is used only inside the
`when` blocks, so it is imported with `@(require)`.

Vectors: all 1 and 2 byte inputs, and all 3 and 4 byte inputs over `41 3C 7F 80 8F 90 9F A0 BF C0 C2 E0 E3 ED F0 F4 F5 FF`, with Python's result.
Chapters, expected text written by hand from the rules above (`!X` is a failed chapter with that code; `=` means same as strict):

| Chapter | Strict | Lenient |
|---|---|---|
| `<p>&#`, 40 zeros, `65;</p>`, also with `x`/`X` and `41` | literal | `A` |
| `<p>&#+65;&#x+41;&#X+41; &#-65;&#++65;&#+;&#+x41;</p>` | literal | `AAA &#-65;&#++65;&#+;&#+x41;` |
| `<p>&#+0;&#x110000;&#xD800;&#xFFFE;&#x;&#;&#12a;&#65</p>` | literal | = |
| `<p>&#+38;lt;</p>` | literal | `&lt;` |
| `<p><img src="x.png" alt="&#+65;"/></p>` | `[Image: &#+65;]` | `[Image: A]` |
| `<!DOCTYPE html [<!ENTITY boom "EXPANDED">]><p>&boom; subset</p>` | `]>⏎⏎&boom; subset` | `&boom; subset` |
| ten nested entities of ten references each, `<p>&lol9;</p>` | `]>⏎⏎&lol9;` | `&lol9;` |
| subset with `SYSTEM` general and parameter entities and `%p;`, `<p>&x;</p>` | not compared | `&x;` |
| `<!DOCTYPE html [<!-- don't ]> --><?p ]>?><!ATTLIST p a CDATA "]>">]><p>x</p>` | not compared | `x` |
| `<!DOCTYPE html [<!ENTITY a "x"><p>y</p>` | `y` | = |
| `<!DOCTYPE html><!DOCTYPE html [<!ENTITY a "x">]><p>y</p>` | `]>⏎⏎y` | = |
| `<p>caf\xE9</p>`; `<p>\xE3\x81<b>x</b></p>`; `<p id="\xFF">ok</p>` | `!Markup` | `caf\uFFFD`; `\uFFFDx`; `ok` |
| `<p>\x00\xFF</p>` | `!Markup` | = |
| `<!--`, N bytes `FF`, `--><p>x</p>` for N = 5592400 and 5592401 | `!Markup` | `x`; `!Limit` (3N + 15 against 16777216) |

`check_lenient.py` writes these files, stages the production sources plus `lenient_test.odin` in its run directory, and runs `odin test` there with
`-vet`, both memory defines and the modes of `check_modes.modes()`. It builds each mutation in its own unoptimized staging copy. Each mutation
target must occur exactly once, the named test must fail, and the staged sources must match the originals after restoration. The retained
baseline executable runs the ten tests again after that comparison.
1. `return k,false` to `return 1,false` in `utf8_part`: the vector test.
2. the `+` step in `numeric_reference` removed: the signed chapter.
3. `!x.doctype` removed in `chapter_next`: the two-DOCTYPE chapter.
4. `o.lenient = options.lenient` to `o.lenient = true`: every strict refusal.

## Bukko parity follow-up

These results apply to this library checkout. Bukko's pinned library and caller adoption remain open.

| Bukko parity row | Verified here | Still open |
|---|---|---|
| 532, `entities.rs` | Lenient chapter text and attributes decode long zero padding and one leading plus. | XML-forbidden scalars remain literal. The HTML named table still differs from Rust's. |
| 533, `mod.rs` | Lenient chapters repair invalid UTF-8 with a 16 MiB repaired-size cap. Demand reading, import rollback and indexed reopening were exercised. | Control documents remain strict. Bukko needs to opt in at both entry points and handle existing records. |
| 534, `tests.rs` | The first complete top-level DOCTYPE is skipped. Nested declarations and external entity references remain inert. | Rust's stray declaration fragments and other fallback differences listed below remain outside this slice. |

## Left open

- Expanding declared entities. Rust did not, so it needs an owner decision. It would need a byte budget and a depth limit.
- Rust also repaired UTF-8 in container, package and navigation files, and accepted a package subset without `<!ENTITY`. These stay strict.
- Rust read chapters holding forbidden control characters, an unterminated CDATA section or a DOCTYPE with no closing `>`, and decoded `&#0;` and
  `&#xFFFE;` in its fallback. Here these chapters fail with `Markup` and the references stay literal.

## Gekko gaps

No Gekko API was needed. This slice found no duplicated Emaki and Bukko code in the chapter decoding path.
