#+test
package epub

import "core:testing"

@(test)
zip_lookup_borrows_only_regular_member_payload :: proc(t: ^testing.T) {
 // One stored member named a containing x; central metadata agrees.
 data: [101]u8
 data[0], data[1], data[2], data[3] = 0x50, 0x4b, 0x03, 0x04
 data[18], data[22], data[26], data[30], data[31] = 1, 1, 1, 'a', 'x'
 c := 32
 data[c], data[c+1], data[c+2], data[c+3] = 0x50, 0x4b, 0x01, 0x02
 data[c+20], data[c+24], data[c+28], data[c+46] = 1, 1, 1, 'a'
 e := 79
 data[e], data[e+1], data[e+2], data[e+3] = 0x50, 0x4b, 0x05, 0x06
 data[e+8], data[e+10], data[e+12], data[e+16] = 1, 1, 47, 32
 keys: [1]Zip_Member
 extents: [1]u64
 testing.expect(t, zip_directory_valid(data[:], keys[:], extents[:]))
 member, ok := zip_lookup(keys[:], "a")
 testing.expect(t, ok && member.entry.name == "a" && len(member.payload) == 1 && member.payload[0] == 'x')
 _, missing := zip_lookup(keys[:], "b")
 testing.expect(t, !missing)
 // A directory marker prevents an entry from being returned as a file.
 data[c+38] = 0x10
 testing.expect(t, zip_directory_valid(data[:], keys[:], extents[:]))
 _, directory := zip_lookup(keys[:], "a")
 testing.expect(t, !directory)
}
