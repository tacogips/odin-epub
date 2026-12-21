package epub

// A single central directory record borrows its name from data. The caller
// must check the directory's record count, uniqueness, and local extents.
@(private)
Zip_Central :: struct {
 name: string,
 flags, method: u16,
 crc, compressed, inflated, local_offset: u32,
 directory: bool,
}

// Only complete classic records are accepted. No allocation or unchecked
// variable-length addition is performed before the ranges are bounded.
@(private)
zip_central :: proc(data: []u8) -> (entry: Zip_Central, consumed: int, ok: bool) {
 if len(data) < 46 || zip_u32(data, 0) != 0x02014b50 {return {}, 0, false}
 name_len := int(zip_u16(data, 28))
 extra_len := int(zip_u16(data, 30))
 comment_len := int(zip_u16(data, 32))
 remaining := len(data) - 46
 if name_len > remaining {return {}, 0, false}
 remaining -= name_len
 if extra_len > remaining {return {}, 0, false}
 remaining -= extra_len
 if comment_len > remaining {return {}, 0, false}
 end := 46 + name_len + extra_len + comment_len
 name := string(data[46:46+name_len])
 _, name_ok := zip_name_key(name)
 flags, method := zip_u16(data, 8), zip_u16(data, 10)
 compressed, inflated := zip_u32(data, 20), zip_u32(data, 24)
 offset := zip_u32(data, 42)
 if !name_ok || !zip_features_supported(method, flags) ||
    !zip_extra_valid(data[46+name_len:46+name_len+extra_len]) ||
    zip_u16(data, 34) != 0 || compressed == 0xffffffff ||
    inflated == 0xffffffff || offset == 0xffffffff ||
    (method == 0 && compressed != inflated) {return {}, 0, false}
 directory, kind_ok := zip_entry_kind(name[len(name)-1] == '/', zip_u16(data, 4), zip_u32(data, 38))
 if !kind_ok {return {}, 0, false}
 return {name, flags, method, zip_u32(data, 16), compressed, inflated, offset, directory}, end, true
}
