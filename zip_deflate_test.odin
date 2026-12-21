#+test
package epub

import "core:testing"
import "core:mem"
import "core:io"

@(test)
zip_deflated_payload_test :: proc(t: ^testing.T) {
 // Raw deflate, independently generated for "123456789".
 data := []u8{0x33, 0x34, 0x32, 0x36, 0x31, 0x35, 0x33, 0xb7, 0xb0, 0x04, 0x00}
 entry := Zip_Central{method = 8, compressed = 11, inflated = 9, crc = 0xcbf43926}
 out, ok := zip_deflated_payload(entry, data, 9)
 testing.expect(t, ok && string(out[:]) == "123456789")
 delete(out)
 _, over := zip_deflated_payload(entry, data, 8)
 testing.expect(t, !over)
 entry.crc = 0
 _, bad_crc := zip_deflated_payload(entry, data, 9)
 testing.expect(t, !bad_crc)
 entry.crc = 0xcbf43926
 _, truncated := zip_deflated_payload(entry, data[:10], 9)
 testing.expect(t, !truncated)
}

@(test)
zip_inflate_boundaries :: proc(t: ^testing.T) {
	empty := []u8{3, 0}
	zero := Zip_Central{method = 8, compressed = 2}
	out, ok := zip_deflated_payload(zero, empty, 0)
	defer delete(out)
	testing.expect(t, ok && len(out) == 0)
	// A real raw DEFLATE stream followed by an unrelated extra byte.
	data := []u8{0x33,0x34,0x32,0x36,0x31,0x35,0x33,0xb7,0xb0,0x04,0,0x42}
	entry := Zip_Central{method = 8, compressed = 11, inflated = 9, crc = 0xcbf43926}
	for n in 0 ..= len(data) {
		if n == 11 {continue}
		bad := entry
		bad.compressed = u32(n)
		buf, accepted := zip_deflated_payload(bad, data[:n], 9)
		testing.expectf(t, !accepted && buf == nil, "stream length %d", n)
		delete(buf)
	}
	for n in ([?]u32{0,1,8,10}) {
		bad := entry
		bad.inflated = n
		if n == 0 {bad.crc = 0}
		buf, accepted := zip_deflated_payload(bad, data[:11], 10)
		testing.expect(t, !accepted && buf == nil)
		delete(buf)
	}
	failed, allocated := zip_deflated_payload(entry, data[:11], 9, mem.nil_allocator())
	testing.expect(t, !allocated && failed == nil)
	entry.inflated = 16*1024*1024+1
	_, large := zip_deflated_payload(entry, data[:11], max(u64), mem.panic_allocator())
	testing.expect(t, !large)
}

@(test)
zip_sink_rejects_whole_overflowing_chunk :: proc(t: ^testing.T) {
	buf := [3]u8{0,0,77}
	sink := Zip_Sink{bytes = buf[:2]}
	writer := io.Writer{procedure = zip_write, data = &sink}
	n, err := io.write(writer, []byte{1})
	testing.expect(t, n == 1 && err == nil)
	n, err = io.write(writer, []byte{2,3})
	testing.expect(t, n == 0 && err == .Buffer_Full && sink.written == 1 && buf == [3]u8{1,0,77})
	sink = {}
	n, err = io.write(writer, []byte{9})
	testing.expect(t, n == 0 && err == .Buffer_Full && sink.written == 0)
}
