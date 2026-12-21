package epub

import "core:unicode/utf8"

// Source meaning of generated text. Appearance (palette, indentation,
// backgrounds) is chosen by the display adapter, never by this package.
Text_Role :: enum u8 {
	None,
	Heading_Major, // h1 and h2
	Heading_Minor, // h3 to h6
	Preformatted,
	Code,
	Link,
	Quote_Bar,    // generated "│ " prefix of a block quote level
	List_Marker,  // generated bullet or ordinal
	Rule,         // generated horizontal rule
	Image_Fallback,
}

// A half-open byte range in the chapter text. Ranges ascend, never overlap
// and begin and end on UTF-8 boundaries.
Text_Span :: struct {
	from, to: uint,
	bold, italic, strike, code, link: bool,
	role: Text_Role,
}

// Block metadata for the zero-based display line starting a heading or
// preformatted run. Lines ascend strictly.
Text_Block :: struct {
	line: uint,
	heading: u8,
	pre: bool,
}

// Check the published invariants once before a section can be installed.
@(private)
semantic_valid :: proc(text: string, spans: []Text_Span, blocks: []Text_Block) -> bool {
	if !utf8.valid_string(text) {return false}
	at := uint(0)
	for s in spans {
		if !(s.from < s.to && s.to <= uint(len(text))) || s.from < at {return false}
		if !utf8_edge(text,s.from) || !utf8_edge(text,s.to) {return false}
		at = s.to
	}
	for b, i in blocks {
		if i > 0 && b.line <= blocks[i-1].line {return false}
	}
	return true
}

@(private)
utf8_edge :: proc(text: string, at: uint) -> bool {
	if at == uint(len(text)) {return true}
	return utf8.rune_start(text[at])
}
