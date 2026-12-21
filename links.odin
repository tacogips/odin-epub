package epub

import "core:strings"

// Half-open display byte range. href borrows decoded markup. External,
// invalid and missing destinations are inert and never leave the archive.
Link :: struct {
	from, to: uint,
	href, fragment: string,
	index: u32,
	active: bool,
}

@(private)
open_link :: proc(w: ^Body, j: ^Job, href: string) -> int {
	if len(href) > MAX_REFERENCE_BYTES {w.err = .Limit;return 0}
	s := w.s
	if !body_room(w,&s.links,s.nlinks,1,MAX_CHAPTER_ITEMS) {return 0}
	row := &s.links[s.nlinks]
	s.nlinks += 1
	row.href = href
	buf: Reference_Buffer
	ref, ok := resolve_reference(&buf,j.member.key,href,.Link)
	if !ok {return s.nlinks}
	if strings.has_prefix(strings.trim_space(href),"#") {
		row.index,row.active = j.ticket.index,true
	} else {
		row.index,row.active = first_occurrence(j.positions^,ref.name)
	}
	if row.active && ref.fragment != "" {
		fragment: []byte
		if !allocate(&fragment,len(ref.fragment),s.a) {w.err = .Out_Of_Memory;return 0}
		copy(fragment,ref.fragment)
		row.fragment = string(fragment)
	}
	return s.nlinks
}

// Follow a link only while its source section is leased. request copies
// the fragment before scheduling any replacement of the source payload.
request_link :: proc(lease: ^Lease, i: u32) -> (Status,Cause) {
	v,err := view(lease)
	if err.code != .None || i >= u32(len(v.links)) {return reject(.Invalid)}
	row := v.links[i]
	if !row.active || row.from == row.to {return reject(.Invalid)}
	if row.fragment == "" {return request(lease.book,row.index)}
	return request(lease.book,row.index,{kind=.Fragment,fragment=row.fragment})
}
