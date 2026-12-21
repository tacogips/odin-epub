package epub

import "core:unicode/utf8"

// zip_name_key validates a literal ZIP member name and returns its borrowed
// collision key. A single trailing slash marks a directory and is excluded
// from the key, so a directory and file with the same name collide.
@(private)
zip_name_key :: proc(name: string) -> (key: string, ok: bool) {
	if len(name) == 0 || len(name) > MAX_REFERENCE_BYTES || !utf8.valid_string(name) {return "", false}
	end := len(name)
	if name[end-1] == '/' {end -= 1}
	if end == 0 {return "", false}
	start := 0
	for i in 0..<end {
		b := name[i]
		if b < 0x20 || b == 0x7f || b == ':' || b == '\\' {return "", false}
		if b == '/' {
			if i == start || name[start:i] == "." || name[start:i] == ".." {return "", false}
			start = i + 1
		}
	}
	if start == end || name[start:end] == "." || name[start:end] == ".." {return "", false}
	return name[:end], true
}
