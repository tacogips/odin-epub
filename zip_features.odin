package epub

// zip_features_supported admits only classic stored and deflated entries.
// Descriptor and UTF-8 flags apply to either method; compression-option bits
// apply only to deflate. All other general-purpose flags are unsupported.
@(private)
zip_features_supported :: proc(method, flags: u16) -> bool {
	allowed: u16 = 0x0808 // UTF-8, data descriptor
	switch method {
	case 0:
	case 8:
		allowed |= 0x0006
	case:
		return false
	}
	return flags & ~allowed == 0
}

// zip_entry_kind rejects Unix special files and combines the independent
// directory indicators used by classic ZIP writers. A zero Unix type is
// unspecified and is accepted, as are regular files and directories.
@(private)
zip_entry_kind :: proc(name_is_directory: bool, version_made_by: u16, external_attributes: u32) -> (directory, ok: bool) {
	directory = name_is_directory || (external_attributes & 0x10 != 0)
	creator := version_made_by >> 8
	if creator == 3 || creator == 19 {
		kind := (external_attributes >> 16) & 0xf000
		switch kind {
		case 0, 0x8000:
		case 0x4000:
			directory = true
		case:
			return false, false
		}
	}
	return directory, true
}
