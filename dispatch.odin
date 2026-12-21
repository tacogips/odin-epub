package epub

// supports_path checks the ASCII case-insensitive EPUB extension without I/O.
// Opening a path separately verifies that it names a regular file.
supports_path :: proc(path: string) -> bool {
	if len(path) < 5 {return false}
	suffix := path[len(path)-5:]
	if suffix[0] != '.' {return false}
	return (suffix[1] == 'e' || suffix[1] == 'E') &&
		(suffix[2] == 'p' || suffix[2] == 'P') &&
		(suffix[3] == 'u' || suffix[3] == 'U') &&
		(suffix[4] == 'b' || suffix[4] == 'B')
}
