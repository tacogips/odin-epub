package epub

// zip_end locates exactly one classic end record whose comment reaches EOF
// and whose central directory ends at the record. All offsets are checked
// before slicing. ZIP64 and multi-disk archives are outside this contract.
@(private)
Zip_End :: struct {
	count: u16,
	directory_offset: u32,
	directory_size: u32,
}

@(private)
zip_u16 :: proc(b: []u8, i: int) -> u16 {
	return u16(b[i]) | u16(b[i+1]) << 8
}

@(private)
zip_u32 :: proc(b: []u8, i: int) -> u32 {
	return u32(zip_u16(b, i)) | u32(zip_u16(b, i+2)) << 16
}

@(private)
zip_end :: proc(data: []u8) -> (result: Zip_End, ok: bool) {
	if len(data) < 22 {return {}, false}
	start := max(0, len(data) - 65557)
	found := false
	for i := start; i <= len(data) - 22; i += 1 {
		if zip_u32(data, i) != 0x06054b50 {continue}
		if int(zip_u16(data, i+20)) != len(data) - i - 22 {continue}
		disk, directory_disk := zip_u16(data, i+4), zip_u16(data, i+6)
		disk_count, count := zip_u16(data, i+8), zip_u16(data, i+10)
		size, offset := zip_u32(data, i+12), zip_u32(data, i+16)
		if disk != 0 || directory_disk != 0 || disk_count != count || count == 0xffff || size == 0xffffffff || offset == 0xffffffff {continue}
		if u64(offset) + u64(size) != u64(i) {continue}
		if found {return {}, false}
		result = {count, offset, size}
		found = true
	}
	return result, found
}
