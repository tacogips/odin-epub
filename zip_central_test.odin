#+test
package epub

import "core:testing"

@(test)
zip_central_bounds :: proc(t: ^testing.T) {
 data: [51]u8
 data[0], data[1], data[2], data[3] = 0x50, 0x4b, 0x01, 0x02
 data[28] = 1
 data[30] = 4
 data[46] = 'a'
 data[47], data[48] = 0x55, 0x54
 data[48] = 0x54
 entry, consumed, ok := zip_central(data[:])
 testing.expect(t, ok && consumed == len(data) && entry.name == "a")
 for n in 0..<len(data) {
  _, _, valid := zip_central(data[:n])
  testing.expect(t, !valid)
 }
 data[47], data[48] = 1, 0 // ZIP64 extra, even empty, is forbidden.
 _, _, ok = zip_central(data[:])
 testing.expect(t, !ok)
 data[47], data[48] = 0x55, 0x54
 data[8] = 1 // encryption
 _, _, ok = zip_central(data[:])
 testing.expect(t, !ok)
 data[8] = 0
 data[20] = 1 // stored compressed and inflated sizes differ
 _, _, ok = zip_central(data[:])
 testing.expect(t, !ok)
}
