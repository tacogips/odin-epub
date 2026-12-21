package epub

import "core:strconv"
import "core:strings"
import "policy"

@(private)
List_Level :: struct {
	ordered, item, marked: bool,
	number: u32,
	columns: int,
}

@(private)
Body :: struct {
	s: ^Section,
	spans: []Text_Span,
	blocks: []Text_Block,
	n, ns, nb, attached, breaks: int,
	link, last_link: int,
	space, pre_start, pre_lf: bool,
	lists: [MAX_LIST_DEPTH]List_Level,
	err: Error,
}

@(private)
body_room :: proc(w: ^Body, dst: ^[]$T, used, amount, ceiling: int) -> bool {
	if w.err != .None {return false}
	total, ok := policy.charge(u64(used),u64(amount),u64(ceiling))
	if !ok {w.err = .Limit;return false}
	if int(total) <= len(dst^) {return true}
	size := min(ceiling,max(32,len(dst^)*2,int(total)))
	tmp: []T
	if !allocate(&tmp,size,w.s.a) {w.err = .Out_Of_Memory;return false}
	copy(tmp,dst^[:used])
	delete(dst^,w.s.a)
	dst^ = tmp
	return true
}

// Only complete UTF-8 runs reach this sink. Offsets are bytes in the final
// display, including generated prefixes. Never keep pointers across growth.
@(private)
body_write :: proc(w: ^Body, text: string, style := Text_Span{}) {
	if len(text) == 0 || !body_room(w,&w.s.bytes,w.n,len(text),MAX_CHAPTER_BYTES) {return}
	start := w.n
	w.n += copy(w.s.bytes[w.n:],text)
	if style == {} {return}
	if w.link > 0 {
		row := &w.s.links[w.link-1]
		if row.from == row.to {row.from = uint(start)}
		row.to = uint(w.n)
	}
	if w.link == w.last_link && w.ns > 0 && w.spans[w.ns-1].to == uint(start) {
		prev := w.spans[w.ns-1]
		prev.from,prev.to = 0,0
		if prev == style {w.spans[w.ns-1].to = uint(w.n);return}
	}
	if !body_room(w,&w.spans,w.ns,1,MAX_CHAPTER_ITEMS) {return}
	row := style
	row.from,row.to = uint(start),uint(w.n)
	w.last_link = w.link
	w.spans[w.ns] = row
	w.ns += 1
}

@(private)
body_list :: proc(w: ^Body, f: Flow, name: string, x: ^Control_XML) {
	if f.level > len(w.lists) {w.err = .Limit;return}
	if f.level == 0 {return}
	l := &w.lists[f.level-1]
	if name == "ol" || name == "ul" {
		l^ = {ordered=name == "ol"}
		if l.ordered {
			if start := control_attr(x,"start"); start != "" {
				n,ok := strconv.parse_u64_of_base(start,10)
				if !ok || n > u64(max(u32)) {w.err = .Limit;return}
				l.number = u32(n)
			} else {l.number = 1}
		}
	} else if name == "li" {
		if l.item {
			if l.ordered {
				if l.number == max(u32) {w.err = .Limit;return}
				l.number += 1
			}
			if w.n > 0 {w.breaks = 1}
		}
		l.item,l.marked = true,false
	}
}

@(private)
body_prefix :: proc(w: ^Body, f: Flow) {
	for _ in 0..<f.quotes {
		body_write(w,"│ ",{role=.Quote_Bar})
	}
	if f.level == 0 {return}
	l := &w.lists[f.level-1]
	if !l.item {return}
	for _ in 1..<f.level {body_write(w,"  ")}
	if l.marked {
		for _ in 0..<l.columns {body_write(w," ")}
		return
	}
	l.marked = true
	marker := "•"
	l.columns = 2
	buf: [16]byte
	if l.ordered {
		digits,ok := strconv.write_int(buf[:],i64(l.number),10)
		if !ok {w.err = .Limit;return}
		buf[len(digits)] = '.'
		marker = string(buf[:len(digits)+1])
		l.columns = len(marker)+1
	}
	body_write(w,marker,{role=.List_Marker})
	body_write(w," ")
}

@(private)
body_line :: proc(w: ^Body, f: Flow) {
	s := w.s
	w.link = 0
	if w.breaks > 0 {
		if !body_room(w,&s.bytes,w.n,w.breaks,MAX_CHAPTER_BYTES) {return}
		for _ in 0..<w.breaks {s.bytes[w.n] = '\n';w.n += 1}
		s.last_line += u32(w.breaks)
		w.breaks = 0
		w.space = false
	}
	for w.attached < s.nmarks {
		s.marks[w.attached].line = s.last_line
		w.attached += 1
	}
	if w.n == 0 || s.bytes[w.n-1] == '\n' {
		body_prefix(w,f)
		w.space = false
	}
	if w.space {
		style: Text_Span
		if w.last_link == f.link && w.ns > 0 && w.spans[w.ns-1].to == uint(w.n) {
			prev := w.spans[w.ns-1]
			prev.from,prev.to = 0,0
			if prev == f.style {style = prev}
		}
		w.link = f.link
		body_write(w," ",style)
		w.space = false
	}
	w.link = f.link
	if (f.heading > 0 || f.pre) && (w.nb == 0 || w.blocks[w.nb-1].line != uint(s.last_line)) {
		if !body_room(w,&w.blocks,w.nb,1,MAX_CHAPTER_ITEMS) {return}
		w.blocks[w.nb] = {line=uint(s.last_line),heading=f.heading,pre=f.pre}
		w.nb += 1
	}
}

// A literal object marker in source text must not impersonate an embedded object.
@(private) OBJECT_MARKER :: "\ufffc"
@(private) REPLACEMENT_CHARACTER :: "\ufffd"

@(private)
body_text :: proc(w: ^Body, j: ^Job, f: Flow, text: string) {
	for i := 0; i < len(text) && w.err == .None; {
		if cancelled(j) {w.err = .Cancelled;return}
		if f.pre {
			first := w.pre_start
			w.pre_start = false
			if w.pre_lf {
				body_line(w,f)
				w.breaks += 1
				w.pre_lf = false
			}
			if text[i] == '\n' {
				w.pre_lf = !first
				i += 1
				continue
			}
		} else if control_space(text[i]) {
			w.space = true
			i += 1
			continue
		}
		body_line(w,f)
		if strings.has_prefix(text[i:],OBJECT_MARKER) {
			body_write(w,REPLACEMENT_CHARACTER,f.style)
			i += len(OBJECT_MARKER)
			continue
		}
		start := i
		for i < len(text) {
			if i%4096 == 0 && cancelled(j) {w.err = .Cancelled;return}
			if text[i] == '\n' || (!f.pre && control_space(text[i])) {break}
			if text[i] == OBJECT_MARKER[0] && strings.has_prefix(text[i:],OBJECT_MARKER) {break}
			i += 1
		}
		body_write(w,text[start:i],f.style)
	}
}
