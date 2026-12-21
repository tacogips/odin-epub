package epub

import "policy"

// Keep admission checks and the storage they protect in sync.
@(private) MAX_ARCHIVE_BYTES :: 256 << 20
@(private) MAX_COMPRESSED_BYTES :: 20 << 20
@(private) MAX_ENTRY_BYTES :: 16 << 20
@(private) MAX_FILENAME_BYTES :: 4096
@(private) MAX_REFERENCE_BYTES :: policy.MAX_FRAGMENT_BYTES
@(private) MAX_TEXT_FIELD_BYTES :: 4096
@(private) MAX_XML_EVENTS :: 2_000_000
@(private) MAX_XML_DEPTH :: 96
@(private) MAX_CHAPTER_IMAGES :: 512
@(private) WINDOW_SIZE :: 3 // previous, current and next chapter

// Independent limits even where the defaults coincide.
@(private) MAX_ZIP_MEMBERS :: 16_384
@(private) MAX_MANIFEST_ITEMS :: 16_384
@(private) MAX_SPINE_ROWS :: 8_192
@(private) MAX_SPINE_BYTES :: 128 << 20
@(private) MAX_TOC_ROWS :: 16_384
@(private) TOC_LEVELS :: 16 // depth is zero based
@(private) MAX_TOC_TEXT_BYTES :: 32 << 20
@(private) MAX_LINE_INDEX :: 16 << 20
@(private) MAX_CHAPTER_ITEMS :: 65_536
@(private) MAX_CHAPTER_BYTES :: 8 << 20
@(private) MAX_LIST_DEPTH :: 16
@(private) MAX_XML_ATTRIBUTES :: 128
@(private) MAX_RASTER_INPUT_BYTES :: 64 << 20
@(private) MAX_RASTER_OUTPUT_BYTES :: 64 << 20
@(private) PERSIST_LIMIT :: 8 << 20
