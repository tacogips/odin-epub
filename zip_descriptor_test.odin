#+test
package epub

import "core:testing"

@(test)
zip_descriptor_layouts :: proc(t: ^testing.T) {
	plain := [12]u8{1, 0, 0, 0, 2, 0, 0, 0, 3, 0, 0, 0}
	signed := [16]u8{0x50, 0x4b, 0x07, 0x08, 1, 0, 0, 0, 2, 0, 0, 0, 3, 0, 0, 0}
	for n in 0..<len(plain) {
		_, ok := zip_descriptor_size(plain[:n], 1, 2, 3)
		testing.expect(t, !ok)
	}
	n, ok := zip_descriptor_size(plain[:], 1, 2, 3)
	testing.expect(t, ok && n == 12)
	n, ok = zip_descriptor_size(signed[:], 1, 2, 3)
	testing.expect(t, ok && n == 16)
	_, ok = zip_descriptor_size(signed[:15], 1, 2, 3)
	testing.expect(t, !ok)
	_, ok = zip_descriptor_size(signed[:], 1, 2, 4)
	testing.expect(t, !ok)
	// Both interpretations match only when all four words equal the marker.
	ambiguous := [16]u8{0x50, 0x4b, 0x07, 0x08, 0x50, 0x4b, 0x07, 0x08, 0x50, 0x4b, 0x07, 0x08, 0x50, 0x4b, 0x07, 0x08}
	_, ok = zip_descriptor_size(ambiguous[:], 0x08074b50, 0x08074b50, 0x08074b50)
	testing.expect(t, !ok)
}
