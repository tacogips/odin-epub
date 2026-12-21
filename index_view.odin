package epub

import "core:strings"
import "core:unicode/utf8"
import "base:runtime"
import "policy"

Asset_Mode :: enum u8 {Disabled, Cache}

// A borrowed import record. No page text or section storage is retained by
// this view. The caller guarantees provenance; open validates the shape and
// archive binding and copies the record before returning.
Index_View :: struct {
	version, count: u32,
	digest: [32]byte,
	asset_mode: Asset_Mode,
	paths, titles: []string,
	source: Navigation_Kind,
	rows: []Toc_Row,
}

@(private)
PERSIST_LIMIT :: 8*1024*1024

@(private)
persist_toc :: proc(rows: []Toc_Row, a: runtime.Allocator) -> Cause {
	compact: []policy.Toc_Size_Row
	if !allocate(&compact,len(rows),a) {return {code=.Out_Of_Memory,phase=.Persist}}
	defer delete(compact,a)
	for r,i in rows {compact[i] = {r.label,r.index,u16(r.depth),r.has_line,r.line_index}}
	if _,ok := policy.toc_json_size(compact,PERSIST_LIMIT); !ok {return {code=.Limit,phase=.Persist}}
	return {}
}

@(private)
index_text :: proc(s: string, limit: int) -> bool {
	return len(s) <= limit && utf8.valid_string(s) && !strings.contains(s,"\x00")
}

@(private)
restore_index :: proc(o: ^Owner, v: ^Index_View) -> Cause {
	stale := Cause{code=.Stale_Record,phase=.Index}
	oom := Cause{code=.Out_Of_Memory,phase=.Index}
	n := len(o.index.rows)
	if v.version != 1 || v.digest != o.info.digest || v.asset_mode != .Disabled ||
	   v.count != u32(n) || len(v.titles) != n || len(v.paths) != n ||
	   len(v.rows) == 0 || len(v.rows) > 16384 ||
	   (v.source != .Spine && v.source != .Nav && v.source != .Ncx) ||
	   (v.source == .Spine && len(v.rows) != n) {return stale}
	for r,i in o.index.rows {
		if v.paths[i] != r.member.key || v.titles[i] == "" || !index_text(v.titles[i],MAX_TEXT_FIELD_BYTES) {return stale}
	}
	size: u64
	for r,i in v.rows {
		if r.index >= v.count || r.depth > 15 || r.label == "" || !index_text(r.label,MAX_TEXT_FIELD_BYTES) ||
		   !index_text(r.fragment,MAX_REFERENCE_BYTES) || (!r.has_line && r.line_index != 0) ||
		   r.line_index > 16*1024*1024 {return stale}
		if v.source == .Spine && (r.index != u32(i) || r.label != v.titles[i] || r.depth != 0 || r.fragment != "") {return stale}
		sum,ok := policy.charge(size,u64(len(r.label)+len(r.fragment)),32*1024*1024)
		if !ok {return stale}
		size = sum
	}
	a := o.allocator
	if why := persist_toc(v.rows,a); why.code != .None {
		if why.code == .Out_Of_Memory {return oom}
		return stale
	}
	if !allocate(&o.toc,len(v.rows),a) || !allocate(&o.labels,int(size),a) {return oom}
	at := 0
	for r,i in v.rows {
		begin := at
		at += copy(o.labels[at:],r.label)
		mid := at
		at += copy(o.labels[at:],r.fragment)
		o.toc[i] = {label=string(o.labels[begin:mid]),fragment=string(o.labels[mid:at]),
		            index=r.index,depth=r.depth,ordinal=u32(i)}
	}
	o.table = {source=v.source,rows=o.toc,used=at}
	if why := init_titles(o); why.code != .None {return why}
	for t,i in v.titles {
		if !allocate(&o.titles[i].final,len(t),a) {return oom}
		copy(o.titles[i].final,t)
	}
	if why := index_lines(o); why.code != .None {return why}
	for r,i in v.rows {o.lines[i] = {r.line_index,r.has_line}}
	o.imported = true
	return {}
}
