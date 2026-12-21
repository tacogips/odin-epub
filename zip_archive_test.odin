#+test
package epub

import "core:fmt"
import "core:mem"
import "core:os"
import "core:testing"

ZIP_TEST_DIR :: #config(EPUB_ZIP_TEST_DIR, "")

when ZIP_TEST_DIR != "" {
	@(test)
	zip_archive_round_trip :: proc(t: ^testing.T) {
		verify_archive(t, ZIP_TEST_DIR)
	}
}

@(private)
verify_archive :: proc(t: ^testing.T, dir: string) {
	for name in ([?]string{"classic", "descriptors", "unsigned"}) {
		data, err := os.read_entire_file(fmt.tprintf("%s/%s", dir, name), context.allocator)
		if !testing.expect(t, err == nil) {return}
		defer delete(data)
		storage: [6]Zip_Member
		scratch: [6]u64
		members, valid := zip_directory(data, storage[:], scratch[:])
		if !testing.expect(t, valid && len(members) == 5) {return}
		for expected, i in ([?]string{"assets/header","empty","mimetype","text","text/第二章.xhtml"}) {
			if !testing.expect(t, members[i].key == expected) {return}
			if !testing.expect(t, (members[i].entry.flags & 8 != 0) == (name != "classic")) {return}
		}
		for missing in ([?]string{"", "assets", "assets/Header", "text", "text/", "text/第二章", "zzz"}) {
			_, found := zip_lookup(members, missing)
			if !testing.expect(t, !found) {return}
		}
		empty, present := zip_lookup(members, "empty")
		if !testing.expect(t, present) {return}
		zero, ok := zip_read(empty, 0)
		defer zip_release(&zero)
		if !testing.expect(t, ok && len(zero.bytes) == 0) {return}
		chapter, found := zip_lookup(members, "text/第二章.xhtml")
		if !testing.expect(t, found) {return}
		row :: "<p>日本語</p>"
		size :: len(row)*20000
		_, excess := zip_read(chapter, size-1, mem.panic_allocator())
		if !testing.expect(t, !excess) {return}
		content, decoded := zip_read(chapter, size)
		defer zip_release(&content)
		if !testing.expect(t, decoded && len(content.bytes) == size && len(content.owned) == size) {return}
		for i in 0 ..< 20000 {
			if !testing.expect(t, string(content.bytes[i*len(row):][:len(row)]) == row) {return}
		}
		// Corrupt a single compressed member before rebuilding the index.
		// The other member must remain readable without a scan or copy.
		chapter.payload[0] = 0xff
		members, valid = zip_directory(data, storage[:], scratch[:])
		if !testing.expect(t, valid) {return}
		header, has_header := zip_lookup(members, "assets/header")
		if !testing.expect(t, has_header) {return}
		borrow, stored := zip_read(header, 9, mem.panic_allocator())
		defer zip_release(&borrow)
		if !testing.expect(t, stored && string(borrow.bytes) == "unchanged" &&
		                   raw_data(borrow.bytes) == raw_data(header.payload) && borrow.owned == nil) {return}
		bad, exists := zip_lookup(members, "text/第二章.xhtml")
		invalid, accepted := zip_read(bad, size)
		defer zip_release(&invalid)
		if !testing.expect(t, exists && !accepted && invalid.bytes == nil && invalid.owned == nil) {return}
		for case_name in ([?]string{"truncated", "trailing", "symlink", "name", "crc"}) {
			path := fmt.tprintf("%s/%s-%s", dir, name, case_name)
			malformed, read_err := os.read_entire_file(path, context.allocator)
			if !testing.expect(t, read_err == nil) {return}
			defer delete(malformed)
			result, accepted_bad := zip_directory(malformed, storage[:], scratch[:])
			if !testing.expectf(t, !accepted_bad && result == nil, "accepted %s %s", name, case_name) {return}
		}
		fmt.println("ZIP verified", name)
	}
}
