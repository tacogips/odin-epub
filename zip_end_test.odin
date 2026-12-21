#+test
package epub

import "core:testing"

@(test)
zip_end_boundaries :: proc(t: ^testing.T) {
	// Empty directory, followed by a two-byte comment.
	data := [24]u8{0x50, 0x4b, 0x05, 0x06, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2, 0, 0x61, 0x62}
	end, ok := zip_end(data[:])
	testing.expect(t, ok && end.count == 0 && end.directory_offset == 0 && end.directory_size == 0)
	for n in 0..<len(data) {
		_, valid := zip_end(data[:n])
		testing.expect(t, !valid)
	}
	data[4] = 1
	_, ok = zip_end(data[:])
	testing.expect(t, !ok)
	data[4] = 0
	data[12] = 1
	_, ok = zip_end(data[:])
	testing.expect(t, !ok)
}
