package epub

import "policy"

// BKEP v1 uses little-endian u32 tags, lengths and offsets, a raw SHA-256
// archive digest, and length-prefixed UTF-8. No native pointers or page text.
// 8192 path/title pairs + 32 MiB TOC strings and fixed rows fit this cap.
MAX_INDEX_BYTES :: 96*1024*1024
@(private) INDEX_MAGIC :: "BKEP"
@(private) INDEX_VERSION :: 1
@(private) DIGEST_BYTES :: 32
@(private) HEADER_BYTES :: len(INDEX_MAGIC) + 5*size_of(u32) + DIGEST_BYTES
// Even empty strings have length prefixes. Reject impossible counts before allocation.
@(private) MIN_SPINE_BYTES :: 2*size_of(u32)
@(private) MIN_TOC_ROW_BYTES :: 4*size_of(u32) + 2*size_of(u32)

@(private)
Index_Writer :: struct {
	buf: []byte,
	n: u64,
	failed: bool,
}

@(private)
emit_bytes :: proc(w: ^Index_Writer, data: string) {
	if w.failed {return}
	next,ok := policy.charge(w.n,u64(len(data)),MAX_INDEX_BYTES)
	if !ok || (w.buf != nil && next > u64(len(w.buf))) {w.failed = true;return}
	if w.buf != nil {copy(w.buf[w.n:next],data)}
	w.n = next
}

@(private)
emit_number :: proc(w: ^Index_Writer, value: u32) {
	b := [4]byte{byte(value),byte(value>>8),byte(value>>16),byte(value>>24)}
	emit_bytes(w,string(b[:]))
}

@(private)
emit_field :: proc(w: ^Index_Writer, s: string, ceiling: int) {
	if len(s) > ceiling {w.failed = true;return}
	emit_number(w,u32(len(s)))
	emit_bytes(w,s)
}

@(private)
emit_index :: proc(w: ^Index_Writer, v: Index_View) {
	emit_bytes(w,INDEX_MAGIC)
	emit_number(w,v.version)
	emit_number(w,u32(v.source))
	emit_number(w,u32(v.asset_mode))
	emit_number(w,v.count)
	emit_number(w,u32(len(v.rows)))
	digest := v.digest
	emit_bytes(w,string(digest[:]))
	for path,i in v.paths {
		emit_field(w,path,MAX_REFERENCE_BYTES)
		emit_field(w,v.titles[i],MAX_TEXT_FIELD_BYTES)
	}
	for row in v.rows {
		emit_number(w,row.index)
		emit_number(w,u32(row.depth))
		emit_number(w,u32(row.has_line))
		emit_number(w,row.line_index)
		emit_field(w,row.label,MAX_TEXT_FIELD_BYTES)
		emit_field(w,row.fragment,MAX_REFERENCE_BYTES)
	}
}

// Caller owns the result with a. The source summary is borrowed read-only.
encode_index :: proc(summary: ^Summary, a := context.allocator) -> ([]byte,Cause) {
	v := summary_index_view(summary)
	if v.count == 0 || v.count > MAX_SPINE_ROWS || len(v.paths) != int(v.count) || len(v.titles) != int(v.count) ||
	   len(v.rows) == 0 || len(v.rows) > MAX_TOC_ROWS {return nil,{code=.Invalid,phase=.API}}
	size: Index_Writer
	emit_index(&size,v)
	if size.failed {return nil,{code=.Limit,phase=.Persist}}
	w: Index_Writer
	if !allocate(&w.buf,int(size.n),a) {return nil,{code=.Out_Of_Memory,phase=.Persist}}
	emit_index(&w,v)
	if w.failed || w.n != size.n {delete(w.buf,a);return nil,{code=.Invalid,phase=.Persist}}
	return w.buf,{}
}

@(private)
Index_Reader :: struct {
	buf: []byte,
	at: int,
	failed: bool,
}

@(private)
read_field :: proc(r: ^Index_Reader, size, ceiling: u32) -> string {
	if r.failed || size > ceiling || !policy.extent_fits(u64(r.at),u64(size),u64(len(r.buf))) {
		r.failed = true
		return ""
	}
	start := r.at
	r.at += int(size)
	return string(r.buf[start:r.at])
}

@(private)
read_number :: proc(r: ^Index_Reader) -> u32 {
	s := read_field(r,4,4)
	if r.failed {return 0}
	return u32(s[0]) | u32(s[1])<<8 | u32(s[2])<<16 | u32(s[3])<<24
}

// Caller verifies the sidecar digest against its trusted manifest first.
// Keep the decoded strings borrowed only through open_bytes, which validates
// the actual archive, ordered paths, title/TOC bounds and persistence sizes.
open_indexed :: proc(dst: ^Book, data: []byte, filename: string, record: []byte,
                     expected: [32]byte, a := context.allocator, lenient := false) -> Cause {
	if why := valid_input(dst,filename); why.code != .None {return why}
	stale := Cause{code=.Stale_Record,phase=.Index}
	oom := Cause{code=.Out_Of_Memory,phase=.Index}
	if len(record) < HEADER_BYTES || len(record) > MAX_INDEX_BYTES {return stale}
	r := Index_Reader{buf=record}
	if read_field(&r,len(INDEX_MAGIC),len(INDEX_MAGIC)) != INDEX_MAGIC || read_number(&r) != INDEX_VERSION {return stale}
	source := read_number(&r)
	mode := read_number(&r)
	n := read_number(&r)
	rows := read_number(&r)
	digest := expected
	if source > u32(Navigation_Kind.Ncx) || mode != 0 || n == 0 || n > MAX_SPINE_ROWS || rows == 0 || rows > MAX_TOC_ROWS ||
	   read_field(&r,DIGEST_BYTES,DIGEST_BYTES) != string(digest[:]) {return stale}
	if u64(n)*MIN_SPINE_BYTES + u64(rows)*MIN_TOC_ROW_BYTES > u64(len(record)-r.at) {return stale}
	v := Index_View{version=INDEX_VERSION,count=n,digest=expected,source=Navigation_Kind(source)}
	if !allocate(&v.paths,int(n),a) {return oom}
	defer delete(v.paths,a)
	if !allocate(&v.titles,int(n),a) {return oom}
	defer delete(v.titles,a)
	if !allocate(&v.rows,int(rows),a) {return oom}
	defer delete(v.rows,a)
	for i in 0..<int(n) {
		v.paths[i] = read_field(&r,read_number(&r),MAX_REFERENCE_BYTES)
		v.titles[i] = read_field(&r,read_number(&r),MAX_TEXT_FIELD_BYTES)
		if r.failed {return stale}
	}
	for &row in v.rows {
		row.index = read_number(&r)
		depth := read_number(&r)
		present := read_number(&r)
		if depth >= TOC_LEVELS || present > 1 {return stale}
		row.depth,row.has_line = u8(depth),present == 1
		row.line_index = read_number(&r)
		row.label = read_field(&r,read_number(&r),MAX_TEXT_FIELD_BYTES)
		row.fragment = read_field(&r,read_number(&r),MAX_REFERENCE_BYTES)
		if r.failed {return stale}
	}
	if r.at != len(record) {return stale}
	// lifetime: open_indexed owns v and open_bytes only borrows it during this call.
	return open_bytes(dst,data,filename,{index=&v,has_expected_hash=true,expected_hash=expected,lenient=lenient},a)
}
