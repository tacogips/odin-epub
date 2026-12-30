package epub

import "core:strings"

// Chapter-only cursor. Container, package and navigation still require XML.
// A closing tag can unwind multiple frames. Return each exit to the renderer
// before entering the next element so block and hidden state stay in sync.
@(private)
Chapter_Cursor :: struct {
	unwind: int,
	// Count excess frames, without allocating a stack from untrusted depth.
	overflow, hidden_at: int,
}

@(private)
ascii_lower :: proc(c: byte) -> byte {
	if 'A' <= c && c <= 'Z' {return c+('a'-'A')}
	return c
}

@(private)
chapter_raw :: proc(x: ^Control_XML, name: string) {
	// Do not parse strings, entities or markup inside script/style.
	for x.pos+len(name)+3 <= len(x.data) {
		start := x.pos
		x.pos += 1
		if x.data[start] != '<' || x.data[start+1] != '/' {continue}
		i := 0
		for i < len(name) && ascii_lower(x.data[start+2+i]) == name[i] {i += 1}
		if i != len(name) {continue}
		end := start+2+i
		for end < len(x.data) && control_space(x.data[end]) {end += 1}
		if end < len(x.data) && x.data[end] == '>' {
			x.pos = end+1
			return
		}
	}
	x.pos = len(x.data)
}

@(private)
chapter_implicit :: proc(x: ^Control_XML, name: string) -> int {
	switch name {
	case "body":
		for i in 0..<x.depth {
			n := control_local(x.stack[i])
			if n == "head" || n == "title" {return x.depth-i}
		}
	case "li","p","div","blockquote","section","article","ol","ul","pre","h1","h2","h3","h4","h5","h6":
		for i := x.depth-1; i >= 0; i -= 1 {
			n := control_local(x.stack[i])
			if n == "ul" || n == "ol" || n == "table" {break}
			if n == "p" || (name == "li" && n == "li") {return x.depth-i}
		}
	}
	return 0
}

@(private)
chapter_start :: proc(x: ^Control_XML) -> Control_Error {
	x.nattrs = 0
	for {
		control_skip(x)
		if x.pos == len(x.data) || x.data[x.pos] == '<' {return .Markup}
		if x.data[x.pos] == '>' {
			x.pos += 1
			// Decode attributes only after the tag closes. Otherwise a malformed
			// tail must still be available as literal UTF-8 text.
			for &a in x.attrs[:x.nattrs] {
				a.value = xml_decode(transmute([]byte)a.value,x.lenient)
			}
			return .None
		}
		if x.data[x.pos] == '/' {
			x.pos += 1
			x.pop = x.pos < len(x.data) && x.data[x.pos] == '>'
			continue
		}
		if x.nattrs == len(x.attrs) {return .Limit}
		key := x.pos
		for x.pos < len(x.data) {
			b := x.data[x.pos]
			if control_space(b) || b == '=' || b == '>' || b == '<' || b == '/' {break}
			x.data[x.pos] = ascii_lower(b)
			x.pos += 1
		}
		if key == x.pos {x.pos += 1;continue}
		attr := &x.attrs[x.nattrs]
		x.nattrs += 1
		attr^ = {key=string(x.data[key:x.pos])}
		control_skip(x)
		if x.pos == len(x.data) || x.data[x.pos] != '=' {continue}
		x.pos += 1
		control_skip(x)
		if x.pos == len(x.data) {return .Markup}
		q := x.data[x.pos]
		if q == '"' || q == '\'' {
			x.pos += 1
			begin := x.pos
			for x.pos < len(x.data) && x.data[x.pos] != q {x.pos += 1}
			if x.pos == len(x.data) {return .Markup}
			attr.value = string(x.data[begin:x.pos])
			x.pos += 1
		} else {
			begin := x.pos
			for x.pos < len(x.data) {
				b := x.data[x.pos]
				if control_space(b) || b == '>' || b == '<' {break}
				x.pos += 1
			}
			attr.value = string(x.data[begin:x.pos])
		}
	}
}

// At the depth limit, render void elements without pushing another frame.
@(private)
Chapter_Event :: enum {Done, Enter, Text, Exit, Image, SVG_Image, Line_Break}

@(private)
chapter_next :: proc(x: ^Control_XML, c: ^Chapter_Cursor) -> (Chapter_Event, Control_Error) {
	for {
		if !x.pop && x.pos == len(x.data) && x.depth == 0 {return .Done,.None}
		if x.events >= MAX_XML_EVENTS {return .Done,.Limit}
		x.events += 1
		if x.pop || c.unwind > 0 || x.pos == len(x.data) {
			x.pop = false
			if c.unwind > 0 {c.unwind -= 1}
			x.depth -= 1
			return .Exit,.None
		}
		start := x.pos
		x.pos += 1
		if x.data[start] != '<' {
			for x.pos < len(x.data) && x.data[x.pos] != '<' {x.pos += 1}
			if c.hidden_at != 0 {continue}
			x.text = xml_decode(x.data[start:x.pos],x.lenient)
			return .Text,.None
		}
		tail := string(x.data[x.pos:])
		if strings.has_prefix(tail,"!--") {
			end := strings.index(tail[3:],"-->")
			if end < 0 {x.pos = len(x.data)} else {x.pos += end+6}
			continue
		}
		if strings.has_prefix(tail,"![CDATA[") {
			end := strings.index(tail[8:],"]]>")
			if end < 0 {return .Done,.Markup}
			x.text = tail[8:8+end]
			x.pos += end+11
			if c.hidden_at != 0 {continue}
			return .Text,.None
		}
		if len(tail) > 0 && (tail[0] == '!' || tail[0] == '?') {
			if x.lenient && !x.doctype && x.depth == 0 && len(tail) >= 8 &&
			   strings.equal_fold(tail[:8],"!DOCTYPE") {
				x.doctype = true
				if end := doctype_end(x.data,x.pos+8); end >= 0 {
					x.pos = end
					continue
				}
			}
			end := strings.index_byte(tail,'>')
			if end < 0 {return .Done,.Markup}
			x.pos += end+1
			continue
		}
		closing := len(tail) > 0 && tail[0] == '/'
		if closing {x.pos += 1}
		key := x.pos
		full := control_name(x)
		if full == "" || x.pos == len(x.data) {
			if c.hidden_at != 0 {continue}
			x.text = string(x.data[start:x.pos])
			return .Text,.None
		}
		for &ch in x.data[key:x.pos] {ch = ascii_lower(ch)}
		name := control_local(full)
		if closing {
			control_skip(x)
			if x.pos == len(x.data) || x.data[x.pos] != '>' {
				if c.hidden_at != 0 {continue}
				x.text = string(x.data[start:x.pos])
				return .Text,.None
			}
			x.pos += 1
			if c.overflow > 0 {
				if c.hidden_at == c.overflow {c.hidden_at = 0}
				c.overflow -= 1
				continue
			}
			for i := x.depth-1; i >= 0; i -= 1 {
				if x.stack[i] == full {c.unwind = x.depth-i;break}
			}
			continue
		}
		if n := chapter_implicit(x,name); c.overflow == 0 && n > 0 {
			x.pos,c.unwind = start,n
			continue
		}
		if err := chapter_start(x); err != .None {
			if err == .Limit {return .Done,err}
			x.pop = false
			if c.hidden_at != 0 {continue}
			x.text = string(x.data[start:x.pos])
			return .Text,.None
		}
		switch name {
		case "area","base","br","col","embed","hr","img","input","link","meta","param","source","track","wbr":
			x.pop = true
		case "script","style":
			if !x.pop {chapter_raw(x,full)}
			x.pop = true
		}
		if x.depth == len(x.stack) {
			if !x.pop {
				c.overflow += 1
				switch name {
				case "title","head","rt","rp":
					if c.hidden_at == 0 {c.hidden_at = c.overflow}
				}
			}
			x.pop = false
			if c.hidden_at == 0 {
				switch name {
				case "img": return .Image,.None
				case "image": return .SVG_Image,.None
				case "br": return .Line_Break,.None
				}
			}
			continue
		}
		x.stack[x.depth] = full
		x.depth += 1
		return .Enter,.None
	}
}
