package epub

import "core:strings"

@(private) EPUB_EXTENSION :: ".epub"

// valid_input checks supports_path before the package title fallback.
@(private)
filename_stem :: proc(path: string) -> string {
	return path[strings.last_index_byte(path,'/')+1:len(path)-len(EPUB_EXTENSION)]
}

// supports_path checks the ASCII case-insensitive EPUB extension without I/O.
// Opening a path separately verifies that it names a regular file.
supports_path :: proc(path: string) -> bool {
	return suffix_is(path,EPUB_EXTENSION)
}
