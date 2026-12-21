package epub

import "core:slice"

// Keys, original names and compressed spans borrow one immutable book
// snapshot. Lookups never walk headers or inflate neighboring chapters.
@(private)
Zip_Member :: struct {
	key: string,
	entry: Zip_Central,
	payload: []byte,
}

// Caller supplies space for all central records. Only use the sorted
// prefix returned on success. Scratch extents can then be discarded.
@(private)
zip_directory :: proc(data: []u8, storage: []Zip_Member, scratch: []u64) -> ([]Zip_Member, bool) {
	if len(data) > MAX_ARCHIVE_BYTES {return nil, false}
	ending, ok := zip_end(data)
	if !ok || ending.count > MAX_ZIP_MEMBERS || ending.directory_size > MAX_ENTRY_BYTES {return nil, false}
	count := int(ending.count)
	if len(storage) < count || len(scratch) < count {return nil, false}
	members, extents := storage[:count], scratch[:count]
	directory_start := int(ending.directory_offset)
	directory_end := directory_start + int(ending.directory_size)
	cursor := directory_start
	for &member, i in members {
		entry, consumed, valid := zip_central(data[cursor:directory_end])
		if !valid {return nil, false}
		cursor += consumed
		offset := int(entry.local_offset)
		if offset >= directory_start {return nil, false}
		start, end, local_ok := zip_local(data[offset:directory_start], entry)
		if !local_ok {return nil, false}
		key, key_ok := zip_name_key(entry.name)
		if !key_ok {return nil, false}
		first := offset + start
		member = {key, entry, data[first:first+int(entry.compressed)]}
		// Both absolute offsets fit 32 bits under the snapshot cap.
		extents[i] = u64(offset) << 32 | u64(offset + end)
	}
	if cursor != directory_end {return nil, false}
	slice.sort_by(members, proc(a, b: Zip_Member) -> bool {return a.key < b.key})
	slice.sort(extents)
	for i in 1 ..< count {
		if members[i-1].key == members[i].key || u32(extents[i-1]) > u32(extents[i] >> 32) {
			return nil, false
		}
	}
	return members, true
}
