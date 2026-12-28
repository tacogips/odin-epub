package epub

import "core:strings"

// s starts at "&#". Stop at the first invalid byte so rejected references
// cannot cause repeated scans over the rest of the chapter.
@(private)
numeric_reference :: proc(s: []byte) -> (rune, int) {
	i := 2
	base: rune = 10
	if i < len(s) && ascii_lower(s[i]) == 'x' {
		base = 16
		i += 1
	}
	if i < len(s) && s[i] == '+' {i += 1}
	start := i
	c: rune
	for ; i < len(s); i += 1 {
		if s[i] == ';' {
			if i > start && xml_character(c) {return c,i+1}
			break
		}
		d, ok := hex_digit(s[i])
		if !ok || rune(d) >= base {break}
		// The previous value was at most 0x10ffff, so this fits in a rune.
		c = c*base + rune(d)
		if c > 0x10ffff {break}
	}
	return 0,0
}

// s is nonempty. On failure return the length of its maximal ill-formed
// subpart, leaving the first byte that cannot belong to this sequence.
@(private)
utf8_part :: proc(s: []byte) -> (int, bool) {
	lead := s[0]
	n := 0
	lo, hi := byte(0x80), byte(0xbf)
	switch {
	case lead < 0x80: return 1,true
	case 0xc2 <= lead && lead <= 0xdf: n = 2
	case 0xe0 <= lead && lead <= 0xef:
		n = 3
		if lead == 0xe0 {lo = 0xa0}
		if lead == 0xed {hi = 0x9f}
	case 0xf0 <= lead && lead <= 0xf4:
		n = 4
		if lead == 0xf0 {lo = 0x90}
		if lead == 0xf4 {hi = 0x8f}
	case: return 1,false
	}
	for k in 1..<n {
		if k == len(s) || s[k] < lo || s[k] > hi {return k,false}
		lo, hi = 0x80, 0xbf
	}
	return n,true
}

// src is at most one admitted chapter. A nil dst measures; otherwise dst
// must be a separate buffer of the measured size, owned by the caller.
@(private)
repair_utf8 :: proc(dst, src: []byte) -> (size: int, valid: bool) {
	valid = true
	for i := 0; i < len(src); {
		n, ok := utf8_part(src[i:])
		if ok {
			if dst != nil {copy(dst[size:size+n],src[i:i+n])}
			size += n
		} else {
			valid = false
			if dst != nil {copy(dst[size:size+3],"\xef\xbf\xbd")}
			size += 3
		}
		i += n
	}
	return
}

// Skip one DOCTYPE, including any internal subset. No declaration content
// escapes this scanner or enters the entity decoder.
@(private)
doctype_end :: proc(data: []byte, at: int) -> int {
	subset, declaration := false, false
	quote: byte
	for i := at; i < len(data); i += 1 {
		b := data[i]
		if quote != 0 {
			if b == quote {quote = 0}
		} else if !subset || declaration {
			switch b {
			case '"', '\'': quote = b
			case '>':
				if !subset {return i+1}
				declaration = false
			case '[':
				if !subset {subset = true}
			case '<': return -1
			}
		} else if b == '<' {
			tail := string(data[i:])
			switch {
			case strings.has_prefix(tail,"<!--"):
				end := strings.index(tail[4:],"-->")
				if end < 0 {return -1}
				i += end+6
			case strings.has_prefix(tail,"<?"):
				end := strings.index(tail[2:],"?>")
				if end < 0 {return -1}
				i += end+3
			case strings.has_prefix(tail,"<!"):
				declaration = true
				i += 1
			case: return -1
			}
		} else if b == ']' {
			i += 1
			for i < len(data) && control_space(data[i]) {i += 1}
			if i < len(data) && data[i] == '>' {return i+1}
			return -1
		}
	}
	return -1
}
