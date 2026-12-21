#+test
package epub

import "core:testing"

@(test)
zip_local_validation :: proc(t: ^testing.T) {
 data: [36]u8
 data[0], data[1], data[2], data[3] = 0x50, 0x4b, 0x03, 0x04
 data[18], data[22], data[26], data[28] = 1, 1, 1, 4
 data[30], data[31], data[32], data[35] = 'a', 0x55, 0x54, 42
 entry := Zip_Central{name = "a", compressed = 1, inflated = 1}
 start, end, ok := zip_local(data[:], entry)
 testing.expect(t, ok && start == 35 && end == 36)
 for n in 0..<len(data) {
  _, _, valid := zip_local(data[:n], entry)
  testing.expect(t, !valid)
 }
 data[31], data[32] = 1, 0
 _, _, ok = zip_local(data[:], entry)
 testing.expect(t, !ok) // ZIP64 in local extra, independent of central extra.
 data[31], data[32] = 0x55, 0x54
 data[30] = 'b'
 _, _, ok = zip_local(data[:], entry)
 testing.expect(t, !ok)
}

@(test)
zip_local_descriptor :: proc(t: ^testing.T) {
 data: [44]u8
 data[0], data[1], data[2], data[3] = 0x50, 0x4b, 0x03, 0x04
 data[6], data[26], data[30] = 8, 1, 'a'
 data[31], data[32], data[36], data[40] = 42, 7, 1, 1
 entry := Zip_Central{name = "a", flags = 8, crc = 7, compressed = 1, inflated = 1}
 start, end, ok := zip_local(data[:], entry)
 testing.expect(t, ok && start == 31 && end == 44)
 data[14] = 8
 _, _, ok = zip_local(data[:], entry)
 testing.expect(t, !ok)
 data[14] = 7
 _, _, ok = zip_local(data[:], entry)
 testing.expect(t, ok)
 data[40] = 2
 _, _, ok = zip_local(data[:], entry)
 testing.expect(t, !ok)
}
