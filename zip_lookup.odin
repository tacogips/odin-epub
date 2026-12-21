package epub

// Input must be the validated sorted result of zip_directory.
@(private)
zip_lookup :: proc(members: []Zip_Member, name: string) -> (^Zip_Member, bool) {
	lo, hi := 0, len(members)
	for lo < hi {
		mid := lo + (hi-lo)/2
		if members[mid].key < name {
			lo = mid + 1
		} else {
			hi = mid
		}
	}
	if lo == len(members) || members[lo].key != name || members[lo].entry.directory {return nil, false}
	return &members[lo], true
}

@(private)
Zip_Content :: struct {
	bytes: []byte,
	owned: [dynamic]byte,
}

@(private)
zip_release :: proc(content: ^Zip_Content) {
	delete(content.owned)
	content^ = {}
}

// Stored entries borrow the snapshot, compressed entries own exactly one
// decoded buffer. Consumers call zip_release after either kind of read.
@(private)
zip_read :: proc(member: ^Zip_Member, limit: u64, allocator := context.allocator) -> (Zip_Content, bool) {
	content, err := zip_load(member, limit, allocator)
	return content, err == .None
}

@(private)
zip_load :: proc(member: ^Zip_Member, limit: u64, allocator := context.allocator) -> (Zip_Content, Control_Error) {
	if member == nil {return {}, .Corrupt}
	e := member.entry
	if e.compressed > MAX_COMPRESSED_BYTES || e.inflated > MAX_ENTRY_BYTES || u64(e.inflated) > limit {return {}, .Limit}
	if e.method == 0 {
		data, ok := zip_stored_payload(e, member.payload, limit)
		if !ok {return {}, .Corrupt}
		return {bytes = data}, .None
	}
	buf, err := zip_inflate(e, member.payload, limit, allocator)
	if err != .None {return {}, err}
	return {bytes = buf[:], owned = buf}, .None
}
