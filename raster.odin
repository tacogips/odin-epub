package epub

import "core:strings"

// Only the caller holding the chapter lease may inspect its image bytes.
// Data is borrowed for one synchronous call. No URL or filesystem fallback.
// Repeated references receive the original occurrence number and nil data.
Raster_Visitor :: #type proc(user: rawptr, occurrence,original: int, key: u64, data: []byte)
// Called after admission and validation. Keys are unique only within
// one immutable archive. A hit still pays its full per-view byte budget.
Raster_Cached :: #type proc(user: rawptr, occurrence: int, key: u64) -> bool

@(private)
suffix_is :: proc(name,ext: string) -> bool {
	if len(name) < len(ext) {return false}
	start := len(name)-len(ext)
	if name[start] != '.' {return false}
	for i in 1..<len(ext) {
		if ascii_lower(name[start+i]) != ext[i] {return false}
	}
	return true
}

@(private)
Raster_Format :: enum {Unknown, PNG, JPEG, GIF, WebP}

@(private)
raster_format :: proc(name: string) -> Raster_Format {
	if suffix_is(name, ".png") {return .PNG}
	if suffix_is(name, ".jpg") || suffix_is(name, ".jpeg") {return .JPEG}
	if suffix_is(name, ".gif") {return .GIF}
	if suffix_is(name, ".webp") {return .WebP}
	return .Unknown
}

@(private)
matches_raster :: proc(format: Raster_Format, data: []byte) -> bool {
	s := string(data)
	switch format {
	case .PNG: return strings.has_prefix(s,"\x89PNG\r\n\x1a\n")
	case .JPEG: return strings.has_prefix(s,"\xff\xd8\xff")
	case .GIF: return strings.has_prefix(s,"GIF87a") || strings.has_prefix(s,"GIF89a")
	case .WebP: return len(s) >= 12 && s[:4] == "RIFF" && s[8:12] == "WEBP"
	case .Unknown: return false
	}
	return false
}

visit_rasters :: proc(l: ^Lease,user: rawptr,visit: Raster_Visitor,cached: Raster_Cached = nil) {
	v,why := view(l)
	if why.code != .None || visit == nil || l.visiting {return}
	o := owner(l.book)
	if o.covering {return}
	l.visiting = true
	defer l.visiting = false
	o.rastering += 1
	defer o.rastering -= 1
	base := o.index.rows[v.index].member.key
	// Bound both compressed work and output, including failed loads.
	left := u64(MAX_RASTER_OUTPUT_BYTES)
	input := u64(MAX_RASTER_INPUT_BYTES)
	members: [MAX_CHAPTER_IMAGES]^Zip_Member
	accepted: [MAX_CHAPTER_IMAGES]bool
	if len(v.images) > len(members) {return}
	for row,i in v.images {
		buf: Reference_Buffer
		ref,valid := resolve_reference(&buf,base,row.source,.Image)
		if !valid {continue}
		m,found := zip_lookup(o.members,ref.name)
		if !found {continue}
		format := raster_format(m.key)
		if format == .Unknown {continue}
		key := u64(m.entry.local_offset)+1
		original := i
		for old,j in members[:i] {if m == old {original = j;break}}
		if original != i {
			if accepted[original] {visit(user,i,original,key,nil)}
			continue
		}
		members[i] = m
		size,compressed := u64(m.entry.inflated),u64(m.entry.compressed)
		if size == 0 || size > min(left,MAX_ENTRY_BYTES) || compressed > input {continue}
		left -= size
		input -= compressed
		data,err := zip_load(m,size,o.allocator)
		if err == .None && matches_raster(format,data.bytes) {
			accepted[i] = true
			if cached == nil || !cached(user,i,key) {visit(user,i,i,key,data.bytes)}
		}
		zip_release(&data)
	}
}
