package epub

// zip_extra_valid checks one header's extra field independently. Every entry
// must have a complete little-endian tag and length and a bounded payload;
// classic ZIP readers must reject the ZIP64 extension even when empty.
@(private)
zip_extra_valid :: proc(extra: []u8) -> bool {
	offset := 0
	for offset < len(extra) {
		if len(extra) - offset < 4 {return false}
		tag := u16(extra[offset]) | (u16(extra[offset+1]) << 8)
		size := int(u16(extra[offset+2]) | (u16(extra[offset+3]) << 8))
		offset += 4
		if tag == 1 || size > len(extra) - offset {return false}
		offset += size
	}
	return true
}
