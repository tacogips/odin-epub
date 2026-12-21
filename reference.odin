package epub

import "core:strings"
import "core:unicode/utf8"

@(private)
Reference_Use :: enum {Rootfile, Manifest, Image, Navigation, Link}

// Canonical archive names are literal UTF-8. Only a new reference is decoded.
// Returned strings borrow caller-owned storage and never point into markup.
@(private)
Reference_Buffer :: struct {
	name, fragment: [MAX_REFERENCE_BYTES]byte,
}

@(private)
Reference :: struct {
	name, fragment: string,
	has_fragment: bool,
}

@(private)
hex_digit :: proc(b: byte) -> (byte, bool) {
	switch b {
	case '0' ..= '9': return b-'0', true
	case 'a' ..= 'f': return b-'a'+10, true
	case 'A' ..= 'F': return b-'A'+10, true
	}
	return 0, false
}

@(private)
decode_reference :: proc(raw: string, dest: []byte, path: bool) -> (string, bool) {
	if len(raw) > len(dest) || !utf8.valid_string(raw) {return "", false}
	n := 0
	for i := 0; i < len(raw); i += 1 {
		b := raw[i]
		if b == '%' && i+2 < len(raw) {
			hi, a := hex_digit(raw[i+1])
			lo, z := hex_digit(raw[i+2])
			if a && z {
				b = hi << 4 | lo
				i += 2
			}
		}
		if b < 0x20 || b == 0x7f || b == '\\' || (path && b == ':') {return "", false}
		dest[n] = b
		n += 1
	}
	s := string(dest[:n])
	return s, utf8.valid_string(s)
}

@(private)
resolve_reference :: proc(buf: ^Reference_Buffer, base, href: string, use: Reference_Use) -> (Reference, bool) {
	if buf == nil || len(href) > len(buf.name) || !utf8.valid_string(href) {return {}, false}
	if use != .Rootfile {
		key, ok := zip_name_key(base)
		if !ok || key != base {return {}, false}
	}
	raw := strings.trim_space(href)
	ref: Reference
	if mark := strings.index_byte(raw, '#'); mark >= 0 {
		frag, ok := decode_reference(raw[mark+1:], buf.fragment[:], false)
		if !ok {return {}, false}
		ref.fragment, ref.has_fragment = frag, true
		raw = raw[:mark]
	}
	if query := strings.index_byte(raw, '?'); query >= 0 {raw = raw[:query]}
	if len(raw) == 0 {
		if !ref.has_fragment || (use != .Navigation && use != .Link) {return {}, false}
		n := copy(buf.name[:], base)
		ref.name = string(buf.name[:n])
		return ref, true
	}

	decoded: [MAX_REFERENCE_BYTES]byte
	path, valid := decode_reference(raw, decoded[:], true)
	if !valid || path[0] == '/' {return {}, false}
	// Permit a temporarily long path when a later .. removes a component.
	joined: [2 * MAX_REFERENCE_BYTES + 1]byte
	n := 0
	if use != .Rootfile {
		last := strings.last_index_byte(base, '/')
		if last > 0 {n = copy(joined[:], base[:last])}
	}
	for start := 0; start < len(path); {
		rest := path[start:]
		end := strings.index_byte(rest, '/')
		last := end < 0
		if last {end = len(rest)}
		part := rest[:end]
		start += end + 1
		switch part {
		case "": return {}, false
		case ".":
			if last {return {}, false}
		case "..":
			if last || n == 0 {return {}, false}
			n = max(0, strings.last_index_byte(string(joined[:n]), '/'))
		case:
			if n > 0 {
				joined[n] = '/'
				n += 1
			}
			n += copy(joined[n:], part)
		}
	}
	if path[len(path)-1] == '/' || n == 0 || n > len(buf.name) {return {}, false}
	copy(buf.name[:], joined[:n])
	ref.name = string(buf.name[:n])
	return ref, true
}
