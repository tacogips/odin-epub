package epub

import "base:intrinsics"
import "policy"

SERIAL_LIMIT :: #config(EPUB_SERIAL_LIMIT, max(u64))

Slot_State :: enum u8 {Empty, Wanted, Running, Ready, Failed}
Slot_Info :: struct {
	state: Slot_State,
	index: u32,
	payload: u64,
	cause: Cause,
}

@(private)
Slot :: struct {
	using info: Slot_Info,
	section: ^Section,
}

@(private)
Controller :: struct {
	closed, focused, pending, resolved: bool,
	focus: u32,
	generation, attempt: u64,
	slots: [WINDOW_SIZE]Slot,
	target: Target,
	fragment: [MAX_REFERENCE_BYTES]byte,
	active, held: policy.Ticket,
	physical: ^Job,
	stop: u32,
	pins: [WINDOW_SIZE]^Lease,
	reads, discards: u64,
}

Resolved_Jump :: struct {
	book, generation: u64,
	index: u32,
	kind: policy.Target_Kind,
	has_line: bool,
	line_index: u32,
	token: u64,
}

Snapshot :: struct {
	closed, focused, pending, resolved: bool,
	focus: u32,
	generation, attempt: u64,
	slots: [WINDOW_SIZE]Slot_Info,
	kind: policy.Target_Kind,
	token: u64,
	active, held: policy.Ticket,
	pins: u32,
	reads, discards: u64,
}

inspect :: proc(b: ^Book) -> Snapshot {
	o := owner(b)
	if o == nil {return {}}
	c := &o.control
	s := Snapshot{closed=c.closed,focused=c.focused,pending=c.pending,resolved=c.resolved,
		focus=c.focus,generation=c.generation,attempt=c.attempt,kind=c.target.kind,token=c.target.token,
		active=c.active,held=c.held,reads=c.reads,discards=c.discards}
	for slot, i in c.slots {s.slots[i] = slot.info}
	for pin in c.pins {if pin != nil {s.pins += 1}}
	return s
}

@(private)
reject :: proc(code: Error) -> (Status,Cause) {
	return .Rejected, {code=code,phase=.API}
}

@(private)
lookup :: proc(c: ^Controller, i: u32) -> ^Slot {
	for &s in c.slots {
		if s.state != .Empty && s.index == i {return &s}
	}
	return nil
}

@(private)
revoke :: proc(c: ^Controller) {
	c.active = {}
	if c.physical != nil {intrinsics.atomic_store_explicit(&c.stop,1,.Release)}
}

@(private)
retire :: proc(s: ^Slot) {
	if s.section != nil {
		s.section.resident = false
		if s.section.refs == 0 {free_section(s.section)}
	}
	s^ = {}
}

@(private)
clear_target :: proc(c: ^Controller) {
	c.target = {}
	c.pending, c.resolved = false, false
}

request :: proc(b: ^Book, i: u32, target := Target{}) -> (Status,Cause) {
	o := owner(b)
	if o == nil {return reject(.Invalid)}
	c := &o.control
	if c.closed {return reject(.Closed)}
	if o.covering {return reject(.Busy)}
	lo, hi, valid := policy.window(i,count(b))
	if !valid || !policy.target_valid(target) {return reject(.Invalid)}
	generation, ok := policy.issue(c.generation,SERIAL_LIMIT)
	if !ok {return reject(.Exhausted)}
	revoke(c)
	c.generation, c.focus, c.focused = generation, i, true
	c.target = target
	if target.kind == .Fragment {
		n := copy(c.fragment[:],target.fragment)
		c.target.fragment = string(c.fragment[:n])
	}
	for &s in c.slots {
		if s.state == .Empty {continue}
		if s.index < lo || s.index > hi {retire(&s)}
		else if s.state == .Running {s.state = .Wanted}
	}
	for j in lo ..= hi {
		if lookup(c,j) != nil {continue}
		for &s in c.slots {
			if s.state == .Empty {s.index,s.state = j,.Wanted; break}
		}
	}
	s := lookup(c,i)
	c.pending, c.resolved = true, s.state == .Ready
	if c.resolved {return .Ready,{}}
	if s.state == .Failed {return .Failed,s.cause}
	return .Pending,{}
}

request_toc :: proc(b: ^Book, row: u32) -> (Status,Cause) {
	if o := owner(b); o != nil && o.control.closed {return reject(.Closed)}
	r, err := toc_at(b,row)
	if err.code != .None {return .Rejected,err}
	if r.fragment != "" {return request(b,r.index,{kind=.Fragment,fragment=r.fragment})}
	if r.has_line {return request(b,r.index,{kind=.Line,line=r.line_index})}
	return request(b,r.index)
}

retry :: proc(b: ^Book, i: u32) -> (Status,Cause) {
	o := owner(b)
	if o == nil {return reject(.Invalid)}
	c := &o.control
	if c.closed {return reject(.Closed)}
	if i >= count(b) {return reject(.Invalid)}
	if c.physical != nil || o.covering {return reject(.Busy)}
	s := lookup(c,i)
	if s == nil || s.state != .Failed {return reject(.Invalid)}
	s.state, s.cause = .Wanted, {}
	return .Pending,{}
}

refresh :: proc(b: ^Book, i: u32) -> (Status,Cause) {
	o := owner(b)
	if o == nil {return reject(.Invalid)}
	c := &o.control
	if c.closed {return reject(.Closed)}
	s := lookup(c,i)
	if s == nil || s.state != .Ready {return reject(.Invalid)}
	if c.physical != nil || o.covering {return reject(.Busy)}
	if i == c.focus {
		gen, ok := policy.issue(c.generation,SERIAL_LIMIT)
		if !ok {return reject(.Exhausted)}
		c.generation, c.resolved = gen,false
	}
	retire(s)
	s.state,s.index = .Wanted,i
	return .Pending,{}
}

// Inspect a resolved navigation target without acknowledging it. A reader
// can retry a failed layout while retaining the pending fragment.
peek_jump :: proc(b: ^Book) -> (Resolved_Jump,Status,Cause) {
	o := owner(b)
	if o == nil {return {},.Rejected,{code=.Invalid,phase=.API}}
	c := &o.control
	if c.closed {return {},.Rejected,{code=.Closed,phase=.API}}
	if !c.resolved {return {},.Absent,{}}
	j := Resolved_Jump{book=o.info.serial,generation=c.generation,index=c.focus,
		kind=c.target.kind,token=c.target.token}
	section := lookup(c,c.focus).section
	switch c.target.kind {
	case .Line: j.has_line, j.line_index = true,min(c.target.line,section.last_line)
	case .Fragment:
		j.line_index,j.has_line = anchor_line(section,c.target.fragment)
	case .Top,.Search:
	}
	return j,.Ready,{}
}

take_jump :: proc(b: ^Book) -> (Resolved_Jump,Status,Cause) {
	if o := owner(b); o != nil && o.covering {return {},.Rejected,{code=.Busy,phase=.API}}
	j,st,why := peek_jump(b)
	if st == .Ready {clear_target(&owner(b).control)}
	return j,st,why
}

cancel :: proc(b: ^Book) -> (Status,Cause) {
	o := owner(b)
	if o == nil {return reject(.Invalid)}
	c := &o.control
	if c.closed {return reject(.Closed)}
	if o.covering {return reject(.Busy)}
	revoke(c)
	c.focused,c.focus = false,0
	clear_target(c)
	for &s in c.slots {retire(&s)}
	return .Done,{}
}

close :: proc(b: ^Book) -> Cause {
	o := owner(b)
	if o == nil {return {code=.Invalid,phase=.API}}
	if o.covering {return {code=.Busy,phase=.API}}
	if !o.control.closed {
		_, _ = cancel(b)
		o.control.closed = true
	}
	return {}
}

destroy :: proc(b: ^Book) -> Cause {
	o := owner(b)
	if o == nil {return {code=.Invalid,phase=.API}}
	if o.covering || !o.control.closed || o.control.physical != nil || inspect(b).pins != 0 {return {code=.Busy,phase=.API}}
	free_owner(o)
	b^ = {}
	return {}
}
