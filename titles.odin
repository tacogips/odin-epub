package epub

import "core:strconv"

// First is borrowed from the immutable TOC or the cell's own number.
// Only an authoritative finish can move a worker allocation into final.
@(private)
Chapter_Title :: struct {
	number: [16]byte,
	first: string,
	final: []byte,
}

@(private)
numbered_title :: proc(buf: ^[16]byte, index: u32) -> string {
	n := copy(buf[:],"Chapter ")
	digits, ok := strconv.write_int(buf[n:],i64(index)+1,10)
	if !ok {return ""}
	return string(buf[:n+len(digits)])
}

@(private)
init_titles :: proc(o: ^Owner) -> Cause {
	if !allocate(&o.titles,len(o.index.rows),o.allocator) {return {code=.Out_Of_Memory,phase=.Index}}
	for row in o.table.rows {
		cell := &o.titles[row.index]
		if cell.first == "" {cell.first = row.label}
	}
	for &cell,i in o.titles {
		if cell.first == "" {cell.first = numbered_title(&cell.number,u32(i))}
	}
	return {}
}

// Borrowed until destruction. Does not schedule work or inflate a member.
title :: proc(b: ^Book, i: u32) -> (string,Cause) {
	if i >= count(b) {return "",{code=.Invalid,phase=.API}}
	cell := &b.state.titles[i]
	if len(cell.final) != 0 {return string(cell.final),{}}
	return cell.first,{}
}

@(private)
Title_Text :: struct {
	value: Package_Text,
	space: bool,
}

@(private)
title_append :: proc(t: ^Title_Text, text: string) -> bool {
	v := &t.value
	for i := 0; i < len(text); i += 1 {
		if control_space(text[i]) {t.space = v.n > 0;continue}
		if t.space {
			if v.n == len(v.bytes) {return false}
			v.bytes[v.n] = ' '
			v.n += 1
			t.space = false
		}
		if v.n == len(v.bytes) {return false}
		v.bytes[v.n] = text[i]
		v.n += 1
	}
	return true
}

@(private)
stage_title :: proc(j: ^Job, heading, head: ^Title_Text) -> Cause {
	if j.has_title {return {}}
	number: [16]byte
	v := &heading.value
	if v.n == 0 {v = &head.value}
	label := string(v.bytes[:v.n])
	if label == "" {label = numbered_title(&number,j.ticket.index)}
	s := j.result
	if !allocate(&s.staged_title,len(label),s.a) {return {code=.Out_Of_Memory,phase=.Decode}}
	copy(s.staged_title,label)
	return {}
}
