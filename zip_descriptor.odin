package epub

// A descriptor starts immediately after the compressed payload. Accept exactly
// one classic layout matching the central record; a CRC equal to the optional
// signature must not make an ambiguous byte sequence authoritative.
@(private)
zip_descriptor_size :: proc(data: []u8, crc, compressed, inflated: u32) -> (size: int, ok: bool) {
	unsigned := len(data) >= 12 && zip_u32(data, 0) == crc &&
		zip_u32(data, 4) == compressed && zip_u32(data, 8) == inflated
	signed := len(data) >= 16 && zip_u32(data, 0) == 0x08074b50 &&
		zip_u32(data, 4) == crc && zip_u32(data, 8) == compressed &&
		zip_u32(data, 12) == inflated
	if unsigned == signed {return 0, false}
	if signed {return 16, true}
	return 12, true
}
