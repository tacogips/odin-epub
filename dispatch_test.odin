#+test
package epub

import "core:testing"

@(test)
dispatch_extension :: proc(t: ^testing.T) {
	accepted := []string{"book.epub", "BOOK.EPUB", "章.EpUb", ".epub"}
	for path in accepted {
		testing.expect(t, supports_path(path))
	}
	rejected := []string{"", "epub", "book.epub/", "book.epub.zip", "book.epu", "book.epub\x00"}
	for path in rejected {
		testing.expect(t, !supports_path(path))
	}
}
