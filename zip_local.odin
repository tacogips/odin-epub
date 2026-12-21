package epub

// Validate a local record against its central record. data ends no later than
// the central directory; returned offsets are relative to data. The caller
// checks that all local extents are disjoint.
@(private)
zip_local :: proc(data: []u8, entry: Zip_Central) -> (payload_start, extent_end: int, ok: bool) {
 if len(data) < 30 || zip_u32(data, 0) != 0x04034b50 {return 0, 0, false}
 name_len, extra_len := int(zip_u16(data, 26)), int(zip_u16(data, 28))
 remaining := len(data) - 30
 if name_len > remaining {return 0, 0, false}
 remaining -= name_len
 if extra_len > remaining {return 0, 0, false}
 start := 30 + name_len + extra_len
 if string(data[30:30+name_len]) != entry.name ||
    zip_u16(data, 6) != entry.flags || zip_u16(data, 8) != entry.method ||
    !zip_extra_valid(data[30+name_len:start]) {return 0, 0, false}
 crc, compressed, inflated := zip_u32(data, 14), zip_u32(data, 18), zip_u32(data, 22)
 if entry.flags & 8 == 0 {
  if crc != entry.crc || compressed != entry.compressed || inflated != entry.inflated {return 0, 0, false}
 } else {
  if (crc != 0 && crc != entry.crc) || (compressed != 0 && compressed != entry.compressed) ||
     (inflated != 0 && inflated != entry.inflated) {return 0, 0, false}
 }
 if u64(entry.compressed) > u64(len(data)-start) {return 0, 0, false}
 end := start + int(entry.compressed)
 if entry.flags & 8 != 0 {
  size, valid := zip_descriptor_size(data[end:], entry.crc, entry.compressed, entry.inflated)
  if !valid {return 0, 0, false}
  end += size
 }
 return start, end, true
}
