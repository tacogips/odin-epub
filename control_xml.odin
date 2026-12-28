package epub

import "core:strings"
import "core:unicode/utf8"

// Control documents are strict. The cursor never mutates ZIP storage.
// All event strings borrow the caller's writable, normalized scratch copy.
@(private)
Control_Error :: enum {None, Markup, Limit, Unsafe_Path, Invalid_Spine, Corrupt, Out_Of_Memory}

@(private)
Control_Kind :: enum {Done, Enter, Text, Exit}

@(private)
Control_Attr :: struct {key, value: string}

@(private)
Control_XML :: struct {
	data: []byte,
	pos, depth, events, nattrs: int,
	stack: [MAX_XML_DEPTH]string,
	attrs: [MAX_XML_ATTRIBUTES]Control_Attr,
	text: string,
	seen, doctype, pop: bool,
	lenient: bool,
}

@(private)
control_init :: proc(x: ^Control_XML, raw: []byte, scratch: []byte) -> Control_Error {
	if len(raw) > MAX_ENTRY_BYTES || len(scratch) < len(raw) {return .Limit}
	src := string(raw)
	if !utf8.valid_string(src) {return .Markup}
	if strings.has_prefix(src, "\xef\xbb\xbf") {src = src[3:]}
	for c in src {
		if !xml_character(c) {return .Markup}
	}
	// lifetime: src borrows raw. The chapter's markup may own both raw
	// and scratch; the write index never passes the current read index.
	n := 0
	for i := 0; i < len(src); i += 1 {
		c := src[i]
		if c == '\r' {
			if i+1 < len(src) && src[i+1] == '\n' {i += 1}
			c = '\n'
		}
		scratch[n] = c
		n += 1
	}
	x^ = {data = scratch[:n]}
	return .None
}

@(private)
control_space :: proc(c: byte) -> bool {
	return c == ' ' || c == '\t' || c == '\n' || c == '\r'
}

@(private)
control_skip :: proc(x: ^Control_XML) -> bool {
	start := x.pos
	for x.pos < len(x.data) && control_space(x.data[x.pos]) {x.pos += 1}
	return x.pos != start
}

@(private)
control_name :: proc(x: ^Control_XML) -> string {
	start := x.pos
	first, colon := true, false
	for x.pos < len(x.data) {
		c := x.data[x.pos]
		if c == ':' && !first && !colon {
			first, colon = true, true
		} else if c >= 128 || c == '_' || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
		          (!first && (c == '-' || c == '.' || (c >= '0' && c <= '9'))) {
			first = false
		} else {
			break
		}
		x.pos += 1
	}
	if first {return ""}
	return string(x.data[start:x.pos])
}

@(private)
control_local :: proc(name: string) -> string {
	return name[strings.index_byte(name, ':')+1:]
}

@(private)
control_attr :: proc(x: ^Control_XML, key: string) -> string {
	for a in x.attrs[:x.nattrs] {
		if a.key == key {return a.value}
	}
	return ""
}

@(private)
control_start :: proc(x: ^Control_XML) -> Control_Error {
	if x.depth == len(x.stack) {return .Limit}
	if x.depth == 0 && x.seen {return .Markup}
	name := control_name(x)
	if name == "" {return .Markup}
	x.nattrs = 0
	for {
		space := control_skip(x)
		if x.pos == len(x.data) {return .Markup}
		if x.data[x.pos] == '/' {
			x.pop = true
			x.pos += 1
			if x.pos == len(x.data) || x.data[x.pos] != '>' {return .Markup}
		}
		if x.data[x.pos] == '>' {
			x.pos += 1
			x.stack[x.depth] = name
			x.depth += 1
			x.seen = true
			return .None
		}
		if !space {return .Markup}
		if x.nattrs == len(x.attrs) {return .Limit}
		key := control_name(x)
		if key == "" {return .Markup}
		for a in x.attrs[:x.nattrs] {
			if key == a.key {return .Markup}
		}
		control_skip(x)
		if x.pos == len(x.data) || x.data[x.pos] != '=' {return .Markup}
		x.pos += 1
		control_skip(x)
		if x.pos == len(x.data) {return .Markup}
		q := x.data[x.pos]
		if q != '"' && q != '\'' {return .Markup}
		x.pos += 1
		start := x.pos
		for x.pos < len(x.data) && x.data[x.pos] != q {
			if x.data[x.pos] == '<' {return .Markup}
			x.pos += 1
		}
		if x.pos == len(x.data) {return .Markup}
		x.attrs[x.nattrs] = {key, xml_decode(x.data[start:x.pos])}
		x.nattrs += 1
		x.pos += 1
	}
}

// A closing event has already removed its frame. Enter and Text retain
// the current frame and its ancestors. Count skipped constructs too.
@(private)
control_next :: proc(x: ^Control_XML) -> (Control_Kind, Control_Error) {
	for {
		if !x.pop && x.pos == len(x.data) {
			if x.depth != 0 || !x.seen {return .Done, .Markup}
			return .Done, .None
		}
		if x.events >= MAX_XML_EVENTS {return .Done, .Limit}
		x.events += 1
		if x.pop {
			x.pop = false
			x.depth -= 1
			return .Exit, .None
		}
		if x.data[x.pos] != '<' {
			if x.depth == 0 {
				if !control_skip(x) {return .Done, .Markup}
				continue
			}
			start := x.pos
			for x.pos < len(x.data) && x.data[x.pos] != '<' {x.pos += 1}
			if strings.contains(string(x.data[start:x.pos]), "]]>") {return .Done, .Markup}
			x.text = xml_decode(x.data[start:x.pos])
			return .Text, .None
		}
		x.pos += 1
		tail := string(x.data[x.pos:])
		switch {
		case strings.has_prefix(tail, "!--"):
			stop := strings.index(tail[3:], "--")
			if stop < 0 || !strings.has_prefix(tail[3+stop:], "-->") {return .Done, .Markup}
			x.pos += 6 + stop
		case strings.has_prefix(tail, "![CDATA["):
			if x.depth == 0 {return .Done, .Markup}
			stop := strings.index(tail[8:], "]]>")
			if stop < 0 {return .Done, .Markup}
			x.text = tail[8:8+stop]
			x.pos += 11 + stop
			return .Text, .None
		case strings.has_prefix(tail, "?"):
			x.pos += 1
			if control_name(x) == "" {return .Done, .Markup}
			rest := string(x.data[x.pos:])
			stop := strings.index(rest, "?>")
			if stop < 0 || (stop > 0 && !control_space(rest[0])) {return .Done, .Markup}
			x.pos += stop+2
		case strings.has_prefix(tail, "!DOCTYPE"):
			if x.seen || x.doctype {return .Done, .Markup}
			x.doctype = true
			x.pos += 8
			if !control_skip(x) || control_name(x) == "" {return .Done, .Markup}
			quote: byte
			for {
				if x.pos == len(x.data) {return .Done, .Markup}
				c := x.data[x.pos]
				x.pos += 1
				if quote != 0 {
					if c == quote {quote = 0}
				} else if c == '"' || c == '\'' {
					quote = c
				} else if c == '[' || c == '<' {
					return .Done, .Markup
				} else if c == '>' {
					break
				}
			}
		case strings.has_prefix(tail, "/"):
			x.pos += 1
			if x.depth == 0 || control_name(x) != x.stack[x.depth-1] {return .Done, .Markup}
			control_skip(x)
			if x.pos == len(x.data) || x.data[x.pos] != '>' {return .Done, .Markup}
			x.pos += 1
			x.depth -= 1
			return .Exit, .None
		case:
			if err := control_start(x); err != .None {return .Done, err}
			return .Enter, .None
		}
	}
}

// Original import fixtures also allow rootfile directly under container.
@(private)
rootfile_position :: proc(x: ^Control_XML) -> bool {
	return x.depth == 2 || (x.depth == 3 && control_local(x.stack[1]) == "rootfiles")
}

// A selected rootfile is provisional until the entire container balances.
@(private)
container_path :: proc(data, scratch: []byte, out: ^Reference_Buffer) -> (string, Control_Error) {
	x: Control_XML
	if err := control_init(&x, data, scratch); err != .None {return "", err}
	selected := ""
	for {
		event, err := control_next(&x)
		if err != .None {return "", err}
		if event == .Done {
			if selected == "" {return "", .Corrupt}
			return selected, .None
		}
		if event != .Enter {continue}
		name := control_local(x.stack[x.depth-1])
		if x.depth == 1 && name != "container" {return "", .Markup}
		if name != "rootfile" || selected != "" {continue}
		if !rootfile_position(&x) {continue}
		kind := strings.trim_space(control_attr(&x, "media-type"))
		if kind != "" && kind != "application/oebps-package+xml" {continue}
		ref, ok := resolve_reference(out, "", control_attr(&x, "full-path"), .Rootfile)
		if !ok {return "", .Unsafe_Path}
		selected = ref.name
	}
}
