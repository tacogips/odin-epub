package epub

import "core:slice"

// The owner builds the immutable occurrence -> row lists once. Zero is the
// end sentinel. Workers never read the mutable published line cells.
@(private)
Row_Map :: struct {
	first, next: []u32,
	rows: []Navigation_Row,
}

@(private)
Line_Cell :: struct {line: u32, present: bool}

@(private)
Row_Update :: struct {row: u32, cell: Line_Cell}

@(private)
index_lines :: proc(o: ^Owner) -> Cause {
	m := &o.mapping
	m.rows = o.table.rows
	if !allocate(&m.first,len(o.index.rows),o.allocator) ||
	   !allocate(&m.next,len(m.rows),o.allocator) ||
	   !allocate(&o.lines,len(m.rows),o.allocator) {return {code=.Out_Of_Memory,phase=.Index}}
	for r,i in m.rows {
		if r.fragment == "" {continue}
		m.next[i] = m.first[r.index]
		m.first[r.index] = u32(i)+1
	}
	return {}
}

@(private)
anchor_line :: proc(s: ^Section, name: string) -> (u32,bool) {
	lo,hi := 0,s.nmarks
	for lo < hi {
		mid := lo+(hi-lo)/2
		if s.marks[mid].name < name {lo = mid+1} else {hi = mid}
	}
	if lo == s.nmarks || s.marks[lo].name != name {return 0,false}
	return s.marks[lo].line,true
}

@(private)
stage_lines :: proc(j: ^Job) -> Cause {
	s := j.result
	// Lines are nondecreasing in source order. Earliest rendered line wins
	// when a malformed book reuses the same ID.
	slice.sort_by(s.marks[:s.nmarks], proc(a,b: Anchor) -> bool {
		return a.name < b.name || (a.name == b.name && a.line < b.line)
	})
	m := j.mapping
	first := m.first[j.ticket.index]
	n := 0
	for it := first; it != 0; it = m.next[it-1] {n += 1}
	if !allocate(&s.updates,n,s.a) {return {code=.Out_Of_Memory,phase=.Decode}}
	at := 0
	for it := first; it != 0; it = m.next[it-1] {
		row := it-1
		line,found := anchor_line(s,m.rows[row].fragment)
		s.updates[at] = {row,{line,found}}
		at += 1
	}
	return {}
}

@(private)
publish_lines :: proc(o: ^Owner, s: ^Section) {
	for change in s.updates {o.lines[change.row] = change.cell}
	delete(s.updates,s.a)
	s.updates = nil
}
