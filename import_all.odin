package epub

import "base:runtime"
import "policy"

Visitor :: #type proc(user: rawptr, section: Section_View) -> Error

Summary :: struct {state: ^Summary_Data}
Summary_View :: struct {
	info: Info,
	archive_size: u64,
	index: Index_View,
	pages: []string,
	metadata_json: string,
}

@(private)
Summary_Data :: struct {
	handle: ^Summary,
	a: runtime.Allocator,
	v: Summary_View,
	used: u64,
	err: Error,
}

summary_view :: proc(summary: ^Summary) -> Summary_View {
	if summary == nil || summary.state == nil || summary.state.handle != summary {return {}}
	return summary.state.v
}

summary_index_view :: proc(summary: ^Summary) -> Index_View {
	return summary_view(summary).index
}

@(private)
drop_summary :: proc(d: ^Summary_Data) {
	a := d.a
	v := &d.v
	for s in v.index.paths {delete(s,a)}
	for s in v.index.titles {delete(s,a)}
	for s in v.pages {delete(s,a)}
	for r in v.index.rows {
		delete(r.label,a)
		delete(r.fragment,a)
	}
	delete(v.index.rows,a)
	delete(v.index.paths,a)
	delete(v.index.titles,a)
	delete(v.pages,a)
	delete(v.metadata_json,a)
	delete(v.info.filename,a)
	delete(v.info.title,a)
	delete(v.info.creator,a)
	delete(v.info.language,a)
	free(d,a)
}

summary_destroy :: proc(summary: ^Summary) {
	if summary == nil || summary.state == nil || summary.state.handle != summary {return}
	drop_summary(summary.state)
	summary^ = {}
}

@(private)
summary_alloc :: proc(d: ^Summary_Data, dst: ^[]$T, n: int) -> bool {
	if d.err != .None {return false}
	cap :: MAX_ARCHIVE_BYTES
	if !policy.product_fits(u64(n),size_of(T),cap-d.used) {d.err = .Limit;return false}
	if !allocate(dst,n,d.a) {d.err = .Out_Of_Memory;return false}
	d.used += u64(n)*size_of(T)
	return true
}

@(private)
summary_string :: proc(d: ^Summary_Data, s: string) -> string {
	if d.err != .None || s == "" {return ""}
	if !index_text(s,PERSIST_LIMIT) {d.err = .Limit;return ""}
	tmp: []byte
	if !summary_alloc(d,&tmp,len(s)) {return ""}
	copy(tmp,s)
	return string(tmp)
}

// Stage one occurrence through the same ZIP reader and converter as demand.
// The temporary payload and all semantic rows die before the next chapter.
@(private)
import_one :: proc(o: ^Owner, d: ^Summary_Data, i: u32, visit: Visitor, user: rawptr) -> Cause {
	a := o.allocator
	payload,err := new(Section,a)
	if err != .None || payload == nil {return {code=.Out_Of_Memory,phase=.Chapter}}
	payload.a,payload.index,payload.id = a,i,u64(i)+1
	defer free_section(payload)
	member := o.index.rows[i].member
	stop: u32
	// lifetime: this call owns payload and stop, and the book owns positions and mapping.
	j := Job{phase=.Issued,member=member,result=payload,positions=&o.positions,mapping=&o.mapping,stop=&stop,lenient=o.lenient}
	j.address = &j
	j.ticket.index = i
	st,why := run(&j)
	count_work(o,&j,true)
	if st != .Completed {return why}
	if j.err.code != .None {return j.err}
	label := string(payload.staged_title)
	if visit != nil {
		v := Section_View{payload=payload.id,display=payload.text,plain=payload.text,spans=payload.spans[:payload.nspans],blocks=payload.blocks[:payload.nblocks],
		                  index=i,title=label,links=payload.links[:payload.nlinks],images=payload.images[:payload.nimages]}
		if code := visit(user,v); code != .None {return {code=code,phase=.Visit}}
	}
	v := &d.v
	v.index.paths[i] = summary_string(d,member.key)
	v.index.titles[i] = summary_string(d,label)
	v.pages[i] = summary_string(d,payload.text)
	for update in payload.updates {
		row := &v.index.rows[update.row]
		row.has_line,row.line_index = update.cell.present,update.cell.line
	}
	if d.err != .None {return {code=d.err,phase=.Persist}}
	return {}
}

import_all :: proc(b: ^Book, out: ^Summary, visit: Visitor = nil, user: rawptr = nil) -> Cause {
	o := owner(b)
	if o == nil || out == nil || out.state != nil {return {code=.Invalid,phase=.API}}
	if o.control.closed {return {code=.Closed,phase=.API}}
	if o.covering {return {code=.Busy,phase=.API}}
	if o.imported || o.control.generation != 0 || o.control.physical != nil || inspect(b).pins != 0 {
		return {code=.Busy,phase=.API}
	}
	o.importing = true
	defer o.importing = false
	d,err := new(Summary_Data,o.allocator)
	if err != .None || d == nil {return {code=.Out_Of_Memory,phase=.Persist}}
	d.a,d.used = o.allocator,size_of(Summary_Data)
	defer if out.state == nil {drop_summary(d)}
	v := &d.v
	n := len(o.index.rows)
	v.archive_size = u64(len(o.raw))
	v.info.digest = o.info.digest
	v.info.filename = summary_string(d,o.info.filename)
	v.info.title = summary_string(d,o.info.title)
	v.info.creator = summary_string(d,o.info.creator)
	v.info.language = summary_string(d,o.info.language)
	v.metadata_json = summary_metadata(d)
	idx := &v.index
	idx.version,idx.count,idx.digest,idx.source = INDEX_VERSION,u32(n),o.info.digest,o.table.source
	if !summary_alloc(d,&idx.paths,n) || !summary_alloc(d,&idx.titles,n) ||
	   !summary_alloc(d,&v.pages,n) || !summary_alloc(d,&idx.rows,len(o.table.rows)) {
		return {code=d.err,phase=.Persist}
	}
	for i in 0..<n {
		why := import_one(o,d,u32(i),visit,user)
		if why.code != .None {why.has_index,why.index = true,u32(i);return why}
	}
	for row,i in o.table.rows {
		dst := &idx.rows[i]
		dst.index,dst.depth = row.index,row.depth
		label := idx.titles[row.index] if idx.source == .Spine else row.label
		dst.label = summary_string(d,label)
		dst.fragment = summary_string(d,row.fragment)
		if d.err != .None {return {code=d.err,phase=.Persist}}
	}
	if why := persist_toc(idx.rows,d.a); why.code != .None {return why}
	d.handle,out.state = out,d
	return {}
}

@(private)
summary_metadata :: proc(d: ^Summary_Data) -> string {
	if d.err != .None {return ""}
	first :: "{\"creator\":"
	mid :: ",\"language\":"
	values := [2]string{d.v.info.creator,d.v.info.language}
	n := u64(len(first)+len(mid)+1)
	for s in values {
		cost,ok := policy.json_string_size(s,PERSIST_LIMIT-n)
		if !ok {d.err = .Limit;return ""}
		n += cost
	}
	buf: []byte
	if !summary_alloc(d,&buf,int(n)) {return ""}
	cursor := 0
	for s,i in values {
		cursor += copy(buf[cursor:],first if i == 0 else mid)
		buf[cursor] = '"'
		cursor += 1
		for b in transmute([]byte)s {
			escape: byte
			switch b {
			case '"','\\': escape = b
			case '\t': escape = 't'
			case '\r': escape = 'r'
			case '\n': escape = 'n'
			case '\b': escape = 'b'
			case '\f': escape = 'f'
			}
			if escape != 0 {
				buf[cursor],buf[cursor+1] = '\\',escape
				cursor += 2
			} else if b < 32 {
				hex := "0123456789abcdef"
				cursor += copy(buf[cursor:],"\\u00")
				buf[cursor],buf[cursor+1] = hex[b>>4],hex[b&15]
				cursor += 2
			} else {
				buf[cursor] = b
				cursor += 1
			}
		}
		buf[cursor] = '"'
		cursor += 1
	}
	buf[cursor] = '}'
	return string(buf)
}
