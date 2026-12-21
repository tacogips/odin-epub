#+test
package reader

import e "../../.."
import "core:fmt"
import "core:mem"
import "core:os"
import "core:strings"
import "core:strconv"
import "core:testing"

ROOT :: #config(EPUB_REPLAY_DIR,"")
Budget :: struct {
	a: mem.Allocator,
	fail: bool,
}
allocator :: proc(data: rawptr, mode: mem.Allocator_Mode, size, alignment: int,
                 old: rawptr, old_size: int, loc := #caller_location) -> ([]byte, mem.Allocator_Error) {
	b := (^Budget)(data)
	#partial switch mode {
	case .Alloc, .Alloc_Non_Zeroed, .Resize, .Resize_Non_Zeroed:
		if b.fail {return nil,.Out_Of_Memory}
	}
	return b.a.procedure(b.a.data,mode,size,alignment,old,old_size,loc)
}

Harness :: struct {
	b: e.Book,
	j, spare: e.Job,
	pins: [4]e.Lease,
	budget: Budget,
	delivered, token: u64,
	published: int,
}

drain :: proc(h: ^Harness) -> bool {
	if e.info(&h.b).serial == 0 {return true}
	if e.close(&h.b).code != .None {return false}
	if h.j.phase != .Empty {
		st, _ := e.abandon(&h.b,&h.j)
		if st != .Stale {return false}
	}
	for &pin in h.pins {
		if pin != {} && e.release(&pin).code != .None {return false}
	}
	return e.destroy(&h.b).code == .None
}

apply :: proc(h: ^Harness, op: string, i: u32, k: int) -> (e.Status,e.Cause) {
	b,j := &h.b,&h.j
	switch op {
	case "top","search":
		target: e.Target
		if op == "search" {target = {kind=.Search,token=e.inspect(b).generation+1}}
		st, err := e.request(b,i,target)
		if st != .Rejected {h.token = target.token}
		return st, err
	case "begin":
		// Each begin asks for a fresh output. Reusing a populated handle
		// is an API error before the single-worker admission check.
		if j.phase != .Empty {
			return e.begin(b,&h.spare)
		}
		return e.begin(b,j)
	case "run","fault":
		h.budget.fail = op == "fault"
		defer h.budget.fail = false
		return e.run(j)
	case "finish":
		id := j.ticket.attempt
		st, err := e.finish(b,j)
		if st == .Ready {h.published |= 1 << id}
		return st, err
	case "abandon": return e.abandon(b,j)
	case "cancel": return e.cancel(b)
	case "close": return .Done,e.close(b)
	case "refresh": return e.refresh(b,i)
	case "retry": return e.retry(b,i)
	case "acquire": return e.acquire(b,i,&h.pins[k])
	case "release": return .Done,e.release(&h.pins[k])
	case "take":
		before := e.inspect(b)
		pending, code, why := e.peek_jump(b)
		if e.inspect(b) != before {return .Rejected,{code=.Corrupt}}
		jump, st, err := e.take_jump(b)
		if pending != jump || code != st || why != err {return .Rejected,{code=.Corrupt}}
		if st == .Ready {
			if jump.token != h.token || jump.book != e.info(b).serial || jump.index != e.inspect(b).focus {
				return .Rejected,{code=.Corrupt}
			}
			h.delivered = jump.generation
		}
		return st,err
	}
	return .Rejected,{code=.Corrupt}
}

observe :: proc(h: ^Harness, op: string, st: e.Status, why: e.Cause, buf: []byte) -> string {
	s := e.inspect(&h.b)
	code := fmt.tprintf("%v",st)
	if why.code != .None && st != .Failed {code = fmt.tprintf("%v",why.code)}
	if op == "take" && st == .Ready {code = "Delivered"}
	vec: [5]int
	for slot in s.slots {
		switch slot.state {
		case .Empty:
		case .Wanted: vec[slot.index] = -1
		case .Running: vec[slot.index] = -2
		case .Failed: vec[slot.index] = -3
		case .Ready: vec[slot.index] = int(slot.payload)
		}
	}
	pins: [4]u64
	for &pin,k in h.pins {
		if pin == {} {continue}
		section, err := e.view(&pin)
		if err.code != .None || section.display == "" || len(section.blocks) != 1 {return "bad lease"}
		pins[k] = section.payload
	}
	phase := "empty"
	if h.j.phase == .Issued {phase = "issued"}
	if h.j.phase == .Completed {
		phase = "success"
		if h.j.err.code == .Cancelled {phase = "cancelled"}
		else if h.j.err.code == .Out_Of_Memory {phase = "fault"}
		else if h.j.err.code != .None {return "unexpected job error"}
	}
	// On this fixture every first publication replaces the provisional label.
	// Compare the actual title cells with the model's ever-published pages.
	titles,lines := 0,0
	nav_labels := [5]string{"頁0","頁1","頁2","頁3","頁4"}
	headings := [5]string{"第0章","第1章","第2章","第3章","第4章"}
	for i in 0..<5 {
		label, err := e.title(&h.b,u32(i))
		row, toc_err := e.toc_at(&h.b,u32(i))
		nav := nav_labels[i]
		final := headings[i]
		if err.code != .None || toc_err.code != .None || row.label != nav {return "bad navigation"}
		if row.fragment != "here" || row.line_index != (2 if row.has_line else 0) {return "bad TOC line"}
		if row.has_line {lines |= 1 << uint(i)}
		if label == final {titles |= 1 << uint(i)} else if label != nav {return "bad title"}
	}
	target := "none"
	if s.pending {target = "search" if s.kind == .Search else "top"}
	return fmt.bprintf(buf,"%s %t %d %d %d %d %d %d %d %d %s %d %d %t %d %d %d %d %s %t %d %d %d %d %d %d",
		code,!s.closed,int(s.focus) if s.focused else -1,s.generation,s.attempt,
		vec[0],vec[1],vec[2],vec[3],vec[4],phase,int(s.held.index) if s.held.book != 0 else -1,
		s.held.generation,s.active.book != 0,pins[0],pins[1],pins[2],pins[3],target,s.resolved,h.delivered,
		h.published,s.reads+u64(h.j.read),s.discards,lines,titles)
}

@(test)
replay :: proc(t: ^testing.T) {
	data, err := os.read_entire_file(fmt.tprintf("%s/book.epub",ROOT), context.allocator)
	if !testing.expect(t, err == nil) {return}
	defer delete(data)
	commands, ioerr := os.read_entire_file(fmt.tprintf("%s/steps",ROOT), context.allocator)
	if !testing.expect(t, ioerr == nil) {return}
	defer delete(commands)
	h: Harness
	defer testing.expect(t,drain(&h))
	text := string(commands)
	total, traces := 0,0
	for line in strings.split_lines_iterator(&text) {
		if line == "" {continue}
		fields := strings.split(line,"|")
		defer delete(fields)
		if !testing.expect(t,len(fields) == 5) {return}
		op := fields[1]
		i, ok := strconv.parse_u64_of_base(fields[2],10)
		k, valid := strconv.parse_u64_of_base(fields[3],10)
		if !testing.expect(t,ok && valid && i <= 5 && k < 4) {return}
		st,why := e.Status.Done,e.Cause{}
		if op == "init" {
			if !testing.expect(t,drain(&h)) {return}
			h = {}
			h.budget.a = context.allocator
			why = e.open_bytes(&h.b,data,"sample.epub",{},mem.Allocator{procedure=allocator,data=&h.budget})
			if !testing.expectf(t,why.code == .None && e.count(&h.b) == 5,"open %v",why) {return}
			traces += 1
		} else {
			st,why = apply(&h,op,u32(i),int(k))
		}
		buf: [512]byte
		actual := observe(&h,op,st,why,buf[:])
		if !testing.expectf(t,strings.equal_fold(actual,fields[4]),"%s %s: got %s expected %s",fields[0],op,actual,fields[4]) {return}
		total += 1
	}
	testing.expect(t,traces > 0 && total > traces)
	fmt.printf("Compared %d states from %d traces\n",total,traces)
}
