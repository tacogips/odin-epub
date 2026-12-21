#+test
package epub

import "core:testing"

@(test)
zip_features :: proc(t: ^testing.T) {
	for flags in ([]u16{0, 0x0008, 0x0800, 0x0808}) {
		testing.expect(t, zip_features_supported(0, flags))
		testing.expect(t, zip_features_supported(8, flags | 0x0006))
	}
	testing.expect(t, !zip_features_supported(0, 2))
	testing.expect(t, !zip_features_supported(8, 1))
	testing.expect(t, !zip_features_supported(8, 0x1000))
	testing.expect(t, !zip_features_supported(9, 0))
}

@(test)
zip_types :: proc(t: ^testing.T) {
	for creator in ([]u16{3, 19}) {
		for kind in ([]u32{0, 0x8000, 0x4000}) {
			directory, ok := zip_entry_kind(false, creator << 8, kind << 16)
			testing.expect(t, ok && directory == (kind == 0x4000))
		}
		for kind in ([]u32{0x1000, 0x2000, 0x6000, 0xa000, 0xc000, 0xf000}) {
			_, ok := zip_entry_kind(false, creator << 8, kind << 16)
			testing.expect(t, !ok)
		}
	}
	directory, ok := zip_entry_kind(true, 0, 0)
	testing.expect(t, ok && directory)
	directory, ok = zip_entry_kind(false, 0, 0x10)
	testing.expect(t, ok && directory)
	directory, ok = zip_entry_kind(false, 0, 0xa000 << 16)
	testing.expect(t, ok && !directory)
}
