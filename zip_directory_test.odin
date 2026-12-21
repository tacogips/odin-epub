#+test
package epub

import "core:testing"

zip_directory_valid :: proc(data: []byte, members: []Zip_Member, scratch: []u64) -> bool {
	_, ok := zip_directory(data, members, scratch)
	return ok
}

@(test)
zip_directory_checks_global_structure :: proc(t: ^testing.T) {
 // Two empty stored members, each with a one-byte name.
 data: [178]u8
 for i in 0..<2 {
  local := i * 31
  data[local], data[local+1], data[local+2], data[local+3] = 0x50, 0x4b, 0x03, 0x04
  data[local+26] = 1
  data[local+30] = u8('a' + i)
  central := 62 + i * 47
  data[central], data[central+1], data[central+2], data[central+3] = 0x50, 0x4b, 0x01, 0x02
  data[central+28] = 1
  data[central+42] = u8(local)
  data[central+46] = u8('a' + i)
 }
 e := 156
 data[e], data[e+1], data[e+2], data[e+3] = 0x50, 0x4b, 0x05, 0x06
 data[e+8], data[e+10], data[e+12], data[e+16] = 2, 2, 94, 62
 keys: [2]Zip_Member
 extents: [2]u64
 testing.expect(t, zip_directory_valid(data[:], keys[:], extents[:]))
 testing.expect(t, !zip_directory_valid(data[:], keys[:1], extents[:]))
 // Both names match their own headers, but collide globally.
 data[61], data[155] = 'a', 'a'
 testing.expect(t, !zip_directory_valid(data[:], keys[:], extents[:]))
 data[61], data[155] = 'b', 'b'
 // A repeated local offset cannot validate as a distinct member.
 data[62+47+42] = 0
 testing.expect(t, !zip_directory_valid(data[:], keys[:], extents[:]))
 data[62+47+42] = 31
 // Declared count must consume exactly the central directory.
 data[e+8], data[e+10] = 1, 1
 testing.expect(t, !zip_directory_valid(data[:], keys[:], extents[:]))
}
