package epub

import "base:intrinsics"
import "base:runtime"
import "policy"

@(private)
Anchor :: struct {name: string, line: u32}

@(private)
Section :: struct {
	a: runtime.Allocator,
	resident: bool,
	refs: u32,
	id: u64,
	bytes, markup, staged_title: []byte,
	text: string,
	spans: []Text_Span,
	nspans: int,
	blocks: []Text_Block,
	nblocks: int,
	last_line: u32,
	marks: []Anchor,
	nmarks: int,
	updates: []Row_Update,
	index: u32,
	links: []Link,
	nlinks: int,
	images: []Image_Issue,
	nimages: int,
}

Section_View :: struct {
	payload: u64,
	display, plain: string,
	// Borrowed read-only slices, valid until the lease is released.
	spans: []Text_Span,
	blocks: []Text_Block,
	index: u32,
	title: string,
	links: []Link,
	images: []Image_Issue,
}

@(private)
free_section :: proc(s: ^Section) {
	a := s.a
	delete(s.spans,a)
	delete(s.blocks,a)
	delete(s.staged_title,a)
	for link in s.links[:s.nlinks] {if link.fragment != "" {delete(link.fragment,a)}}
	delete(s.links,a)
	delete(s.images,a)
	delete(s.marks,a)
	delete(s.updates,a)
	delete(s.markup,a)
	delete(s.bytes,a)
	free(s,a)
}

Lease :: struct {
	book: ^Book,
	section: ^Section,
	slot: int,
	visiting: bool,
}

acquire :: proc(b: ^Book, i: u32, dst: ^Lease) -> (Status,Cause) {
	o := owner(b)
	if o == nil || dst == nil || dst^ != {} {return reject(.Invalid)}
	c := &o.control
	if c.closed {return reject(.Closed)}
	if i >= count(b) {return reject(.Invalid)}
	if o.covering {return reject(.Busy)}
	s := lookup(c,i)
	if s == nil {return .Absent,{}}
	if s.state == .Failed {return .Failed,s.cause}
	if s.state != .Ready {return .Pending,{}}
	for pin, j in c.pins {
		if pin == nil {
			dst^ = {b,s.section,j,false}
			c.pins[j] = dst
			s.section.refs += 1
			return .Ready,{}
		}
	}
	return reject(.Busy)
}

view :: proc(lease: ^Lease) -> (Section_View,Cause) {
	if lease == nil || lease.section == nil || owner(lease.book) == nil ||
	   lease.slot < 0 || lease.slot >= len(lease.book.state.control.pins) || lease.book.state.control.pins[lease.slot] != lease {
		return {},{code=.Invalid,phase=.API}
	}
	s := lease.section
	label,_ := title(lease.book,s.index)
	return {payload=s.id,display=s.text,plain=s.text,spans=s.spans[:s.nspans],blocks=s.blocks[:s.nblocks],index=s.index,title=label,links=s.links[:s.nlinks],images=s.images[:s.nimages]},{}
}

release :: proc(lease: ^Lease) -> Cause {
	if _, err := view(lease); err.code != .None {return err}
	if lease.visiting || lease.book.state.covering {return {code=.Busy,phase=.API}}
	lease.book.state.control.pins[lease.slot] = nil
	s := lease.section
	lease^ = {}
	s.refs -= 1
	if !s.resident && s.refs == 0 {free_section(s)}
	return {}
}

Job_Phase :: enum u8 {Empty, Issued, Completed}
Job :: struct {
	address: ^Job,
	ticket: policy.Ticket,
	phase: Job_Phase,
	member: ^Zip_Member,
	stop: ^u32,
	result: ^Section,
	has_title: bool,
	positions: ^[]Spine_Position,
	mapping: ^Row_Map,
	err: Cause,
	read, converted: bool,
	lenient: bool,
}

@(private)
next_slot :: proc(c: ^Controller) -> ^Slot {
	if !c.focused {return nil}
	main := lookup(c,c.focus)
	if main.state == .Wanted {return main}
	if main.state != .Ready {return nil}
	if c.focus > 0 {
		if left := lookup(c,c.focus-1); left != nil && left.state == .Wanted {return left}
	}
	if right := lookup(c,c.focus+1); right != nil && right.state == .Wanted {return right}
	return nil
}

begin :: proc(b: ^Book, job: ^Job) -> (Status,Cause) {
	o := owner(b)
	if o == nil || job == nil || job^ != {} {return reject(.Invalid)}
	c := &o.control
	if c.closed {return reject(.Closed)}
	if c.physical != nil || o.covering {return reject(.Busy)}
	s := next_slot(c)
	if s == nil {return .Idle,{}}
	attempt, ok := policy.issue(c.attempt,SERIAL_LIMIT)
	if !ok {return reject(.Exhausted)}
	payload, err := new(Section,o.allocator)
	if err != .None || payload == nil {return reject(.Out_Of_Memory)}
	payload.a, payload.id, payload.index = o.allocator,attempt,s.index
	t := policy.Ticket{o.info.serial,c.generation,attempt,s.index}
	intrinsics.atomic_store_explicit(&c.stop,0,.Release)
	// lifetime: the caller owns job, the book owns stop, positions and mapping, and job holds payload until consumed.
	job^ = {address=job,ticket=t,phase=.Issued,member=o.index.rows[s.index].member,stop=&c.stop,result=payload,
	        positions=&o.positions,mapping=&o.mapping,has_title=len(o.titles[s.index].final) != 0,lenient=o.lenient}
	c.held,c.active,c.physical,c.attempt = t,t,job,attempt
	s.state = .Running
	return .Issued,{}
}

@(private)
cancelled :: proc(j: ^Job) -> bool {
	return intrinsics.atomic_load_explicit(j.stop,.Acquire) != 0
}

// Worker touches only the immutable member and position table, its own private section and
// the stable atomic stop word. Caller synchronizes transfer in both directions.
run :: proc(j: ^Job) -> (Status,Cause) {
	if j == nil || j.address != j || j.phase != .Issued {return reject(.Invalid)}
	if cancelled(j) {
		j.err = {code=.Cancelled,phase=.Chapter}
	} else {
		j.read = true
		data, err := zip_load(j.member,MAX_ENTRY_BYTES,j.result.a)
		if err == .None {
			defer zip_release(&data)
			j.converted = true
			j.err = convert(j,data.bytes)
		} else {
			j.err = control_cause(err,.Chapter)
		}
	}
	if j.err.code != .None {j.err.index,j.err.has_index = j.ticket.index,true}
	j.phase = .Completed
	return .Completed,{}
}

@(private)
consume :: proc(b: ^Book, j: ^Job, drop: bool) -> (Status,Cause) {
	o := owner(b)
	if o == nil || j == nil {return reject(.Invalid)}
	if o.covering {return reject(.Busy)}
	c := &o.control
	if c.physical != j || j.address != j || j.ticket != c.held ||
	   (j.phase != .Completed && !(drop && j.phase == .Issued)) {return reject(.Invalid)}
	s := lookup(c,j.ticket.index)
	accept := policy.authoritative(!c.closed,c.active.book != 0,s != nil && s.state == .Running,
	                               s != nil,o.info.serial,c.generation,c.active,j.ticket)
	c.physical,c.held,c.active = nil,{},{}
	count_work(o,j,false)
	if j.read {c.reads += 1}
	defer {
		if j.result != nil {free_section(j.result)}
		j^ = {}
	}
	if !policy.publishes(accept,drop,j.err.code != .None) {
		if !accept {
			c.discards += 1
			return .Stale,{}
		}
		if drop {s.state = .Wanted;return .Abandoned,{}}
		s.state,s.cause = .Failed,j.err
		return .Failed,s.cause
	}
	s.state,s.payload,s.section = .Ready,j.ticket.attempt,j.result
	o.counters.installs += 1
	s.section.resident = true
	publish_lines(o,s.section)
	if !j.has_title {
		o.titles[s.index].final = s.section.staged_title
		s.section.staged_title = nil
	}
	j.result = nil
	if s.index == c.focus && c.pending {c.resolved = true}
	return .Ready,{}
}

finish :: proc(b: ^Book, j: ^Job) -> (Status,Cause) {return consume(b,j,false)}
abandon :: proc(b: ^Book, j: ^Job) -> (Status,Cause) {return consume(b,j,true)}
