#+test
package epub

import "core:testing"

@(test)
zip_extra_fields :: proc(t: ^testing.T) {
	testing.expect(t, zip_extra_valid({}))
	testing.expect(t, zip_extra_valid({0x55, 0x54, 1, 0, 42, 0x75, 0x78, 0, 0}))
	testing.expect(t, !zip_extra_valid({1, 0, 0, 0}))
	testing.expect(t, !zip_extra_valid({0x55, 0x54, 2, 0, 42}))
	testing.expect(t, !zip_extra_valid({0x55, 0x54, 0}))
	testing.expect(t, !zip_extra_valid({0x55, 0x54, 0, 0, 1}))
}
