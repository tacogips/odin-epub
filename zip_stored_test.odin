#+test
package epub

import "core:testing"

@(test)
zip_stored_requires_exact_size_limit_and_crc :: proc(t: ^testing.T) {
 bytes := []u8{'1','2','3','4','5','6','7','8','9'}
 entry := Zip_Central{compressed = 9, inflated = 9, crc = 0xcbf43926}
 result, ok := zip_stored_payload(entry, bytes, 9)
 testing.expect(t, ok && len(result) == 9)
 result, ok = zip_stored_payload(entry, bytes, 8)
 testing.expect(t, !ok && len(result) == 0)
 bytes[0] = '0'
 result, ok = zip_stored_payload(entry, bytes, 9)
 testing.expect(t, !ok && len(result) == 0)
 bytes[0] = '1'
 result, ok = zip_stored_payload(entry, bytes[:8], 9)
 testing.expect(t, !ok && len(result) == 0)
 entry.method = 8
 result, ok = zip_stored_payload(entry, bytes, 9)
 testing.expect(t, !ok && len(result) == 0)
}
