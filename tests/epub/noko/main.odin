// Minimal in-memory caller for a text consumer such as Noko. It converts one
// bounded EPUB into ordered chapter text without extracting any archive member
// to a host path. Usage: noko BOOK.epub. Each output line is
// `PAGE index|archive path|title|text` with backslash and newline escaped.
package main

import epub "../../.."
import "core:fmt"
import "core:os"
import "core:strings"

escape :: proc(sb: ^strings.Builder, s: string) {
	for i in 0..<len(s) {
		switch s[i] {
		case '\\': strings.write_string(sb, "\\\\")
		case '\n': strings.write_string(sb, "\\n")
		case: strings.write_byte(sb, s[i])
		}
	}
}

main :: proc() {
	if len(os.args) != 2 {os.exit(2)}
	data, read_err := os.read_entire_file(os.args[1], context.allocator)
	if read_err != nil {os.exit(2)}
	defer delete(data)

	summary: epub.Summary
	defer epub.summary_destroy(&summary) // the summary owns its text, not the book

	{
		book: epub.Book // keep the address stable until destroy
		if epub.open_bytes(&book, data, "book.epub").code != .None {os.exit(1)}
		defer {
			epub.close(&book)
			epub.destroy(&book)
		}
		if epub.import_all(&book, &summary).code != .None {os.exit(1)}
	}

	view := epub.summary_view(&summary)
	if len(view.pages) == 0 || len(view.pages) != len(view.index.paths) {os.exit(1)}
	out: strings.Builder
	defer strings.builder_destroy(&out)
	for page, i in view.pages {
		fmt.sbprintf(&out, "PAGE %d|", i)
		escape(&out, view.index.paths[i])
		strings.write_byte(&out, '|')
		escape(&out, view.index.titles[i])
		strings.write_byte(&out, '|')
		escape(&out, page)
		strings.write_byte(&out, '\n')
	}
	fmt.print(strings.to_string(out))
}
