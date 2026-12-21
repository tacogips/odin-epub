# Archive and reference checks

Run `mise run verify:epub-zip`; it runs `odin test .` on the root package in
`-o:none` and `-o:speed` builds. Python writes three synthetic ZIPs under
the active Raven directory and validates their entries with `zipfile`.
One stream allows seeks during construction. The second forces signed
data descriptors and the third omits the descriptor signatures. Each contains a Japanese chapter, a stored header,
a directory, a mimetype and a deflated empty member. The runner requires
all fixture names in each build's test output.

`zip_directory` validates every header and byte extent before returning
the populated prefix of the supplied member array. Retain that array
and the immutable book bytes together. The extent scratch array can be
reused immediately. Search the sorted index with `zip_lookup`. A returned
member borrows its original payload range. Call `zip_release` after every
successful `zip_read`, including stored and empty members. A bad CRC or
stream fails the requested read. Opening the directory does not inflate
unused entries.

`resolve_reference` takes the literal archive name of the containing
file. Supply `.Rootfile` for paths relative to the archive root. The
result borrows a separate caller-owned `Reference_Buffer`. Copy retained
names and fragments before reusing it. The resolver splits the fragment
at a literal hash, strips the path query and decodes each component
once. It leaves malformed percent escapes literal and rejects invalid
UTF-8. ZIP member names themselves are never URL-decoded.

## Package index

`open_bytes` owns the snapshot and indexes the optional mimetype, container
and OPF before selecting the cold TOC. On macOS `open_file` reads into
the same owner. Both publish a Book only after validation. The OPF index
borrows metadata, directory, normalized XML, item and row arrays from
the owner. The scanner uses a fixed stack of 96 frames
and accepts at most 128 quoted attributes per element. It never resolves
external declarations. Manifest IDs are sorted once for binary lookup.
Each spine occurrence reserves its own share of the 128 MiB chapter
budget, even when two rows point to one ZIP member.

Each ZIP layout also has a Japanese EPUB with a damaged chapter CRC.
Indexing must succeed and a subsequent read of that chapter must fail.
A refused allocation during OPF inflation must produce an allocation error.
Chapter conversion, asset accounting and the reader lifecycle have separate
acceptance requirements.

## Cold navigation

Build `position_index` over the retained spine. It sorts a separate array
of path and occurrence pairs. A lower-bound lookup selects the first
occurrence for each TOC link without changing reading order.
`read_navigation` tries the NAV document first, then NCX, then a numbered
spine table. It needs separate XML scratch so OPF IDs remain valid.
Labels and fragments borrow `Navigation_Buffer.text`. Neither the
decompressed navigation document nor its XML scratch needs to stay alive.
Malformed optional documents fall through with a diagnostic. Allocation
failure aborts the operation. A failed attempt can modify the output
buffers, so consumers must use only the rows returned on success.
