// Replays checked Quint cover traces through the production decisions of the
// policy package. The runner is driven only by each step's operation, its
// numeric inputs and the scenario given at init. It never reads an expected
// observation until it has computed its own, and then compares every field.
//
// Usage: cover STEPS_FILE
// Each line is name|n|op|a|b|items|members|status|phase|end|cursor|input|output|
// damaged|loads|order|seen|offers.
package main

import p "../../../policy"
import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"

CAP_INPUT :: 4
CAP_OUTPUT :: 4
ITEM_INPUT :: 3
ITEM_OUTPUT :: 3

Kind :: enum {Good, Bad, Empty, Skip}
Member :: struct {kind: Kind, compressed, inflated: u64}
Phase :: enum {Idle, Running, Done}

Model :: struct {
	items: [8]p.Cover_Candidate,
	member_count, item_count: int,
	members: [8]Member,
	order: [8]u32,
	count: int,
	phase: Phase,
	walk: p.Cover_Walk,
	cursor, loads, offered: int,
	seen: [8]bool,
	offers: [8]int,
}

fail :: proc(format: string, args: ..any) -> ! {
	fmt.eprintfln(format, ..args)
	os.exit(1)
}

number :: proc(text: string) -> int {
	value, ok := strconv.parse_int(text)
	if !ok {fail("bad number %q", text)}
	return value
}

reset :: proc(m: ^Model) {
	m.phase = .Idle
	m.walk = p.cover_walk(CAP_INPUT, CAP_OUTPUT)
	m.cursor, m.loads, m.offered = 0, 0, 0
	m.seen = {}
	m.offers = {}
}

// A scenario is a list of rank:member items and kind:compressed:inflated members.
scenario :: proc(m: ^Model, items, members: string) {
	m^ = {}
	for text in strings.split(items, ",", context.temp_allocator) {
		parts := strings.split(text, ":", context.temp_allocator)
		if len(parts) != 2 || m.item_count == len(m.items) {fail("bad item %q", text)}
		m.items[m.item_count] = {rank = u8(number(parts[0])), member = i32(number(parts[1]))}
		m.item_count += 1
	}
	for text in strings.split(members, ",", context.temp_allocator) {
		parts := strings.split(text, ":", context.temp_allocator)
		if len(parts) != 3 || m.member_count == len(m.members) {fail("bad member %q", text)}
		kind: Kind
		switch parts[0] {
		case "good": kind = .Good
		case "bad": kind = .Bad
		case "empty": kind = .Empty
		case "skip": kind = .Skip
		case: fail("bad kind %q", parts[0])
		}
		m.members[m.member_count] = {kind, u64(number(parts[1])), u64(number(parts[2]))}
		m.member_count += 1
	}
	seen: [1]u64
	ok: bool
	m.count, ok = p.cover_order(m.items[:m.item_count], seen[:], m.order[:])
	if !ok {fail("order scratch refused")}
	reset(m)
}

end_name :: proc(end: p.Cover_End) -> string {
	switch end {
	case .Running: return "running"
	case .Absent: return "absent"
	case .Accepted: return "accepted"
	case .Cancelled: return "cancelled"
	case .Corrupt: return "corrupt"
	case .Limit: return "limit"
	case .Fault: return "fault"
	}
	return "unknown"
}

// One visit step through the production guard, admission and settlement.
step :: proc(m: ^Model, op: string, decision: int) -> string {
	switch op {
	case "start", "reenter":
		if !p.cover_may_enter(m.phase == .Running) {return "busy"}
		if op == "reenter" {return "allowed"}
		reset(m)
		m.phase = .Running
		return "started"
	case "next":
	case: return "invalid"
	}
	if m.phase != .Running {return "invalid"}
	if m.cursor == m.count {
		p.cover_exhaust(&m.walk)
		m.phase = .Done
		return end_name(m.walk.end)
	}
	member := int(m.items[m.order[m.cursor]].member)
	m.cursor += 1
	m.seen[member] = true
	entry := m.members[member]
	attempt: p.Cover_Attempt
	switch entry.kind {
	case .Skip: attempt = .Skipped
	case .Empty: attempt = .Damaged
	case .Good, .Bad:
		if !p.cover_admit(&m.walk, entry.compressed, entry.inflated, ITEM_INPUT, ITEM_OUTPUT) {
			attempt = .Over_Limit
		} else {
			m.loads += 1
			if entry.kind == .Bad {
				attempt = .Damaged
			} else {
				m.offers[m.offered] = member
				m.offered += 1
				switch decision {
				case 1: attempt = .Accepted
				case 2: attempt = .Cancelled
				case: attempt = .Declined
				}
			}
		}
	}
	p.cover_settle(&m.walk, attempt)
	if m.walk.end != .Running {
		m.phase = .Done
		return end_name(m.walk.end)
	}
	switch attempt {
	case .Skipped: return "skipped"
	case .Damaged: return "damaged"
	case .Declined, .Accepted, .Cancelled, .Over_Limit, .Fault: return "declined"
	}
	return "declined"
}

join :: proc(values: []int) -> string {
	if len(values) == 0 {return "-"}
	text := ""
	for value, i in values {text = fmt.tprintf("%s%s%d", text, "," if i > 0 else "", value)}
	return text
}

observe :: proc(m: ^Model, status: string) -> [11]string {
	phase := "idle"
	end := "none"
	switch m.phase {
	case .Idle:
	case .Running: phase, end = "running", "running"
	case .Done: phase, end = "done", end_name(m.walk.end)
	}
	seen: [8]int
	seen_count := 0
	for taken, id in m.seen {
		if taken {
			seen[seen_count] = id
			seen_count += 1
		}
	}
	// The order is the list of manifest positions in visit order.
	positions: [8]int
	for i in 0 ..< m.count {positions[i] = int(m.order[i])}
	return {
		status, phase, end, fmt.tprint(m.cursor), fmt.tprint(m.walk.input), fmt.tprint(m.walk.output),
		"true" if m.walk.damaged else "false", fmt.tprint(m.loads),
		join(positions[:m.count]), join(seen[:seen_count]), join(m.offers[:m.offered]),
	}
}

FIELDS :: [11]string{"status", "phase", "end", "cursor", "input", "output", "damaged", "loads", "order", "seen", "offers"}

main :: proc() {
	if len(os.args) != 2 {fail("usage: cover STEPS")}
	data, err := os.read_entire_file(os.args[1], context.allocator)
	if err != nil {fail("cannot read steps")}
	defer delete(data)
	model: Model
	states, traces := 0, 0
	current := ""
	index := 0
	rest := string(data)
	for line in strings.split_lines_iterator(&rest) {
		if line == "" {continue}
		f := strings.split(line, "|", context.temp_allocator)
		if len(f) != 18 {fail("malformed step %q", line)}
		name, n := f[0], number(f[1])
		if n == 0 {
			if name == current {fail("trace %s repeated", name)}
			current = strings.clone(name)
			traces += 1
			index = 0
			scenario(&model, f[5], f[6])
		} else if name != current || n != index+1 {
			fail("trace %s step %d is out of order", name, n)
		}
		index = n
		status := "done"
		if n > 0 {status = step(&model, f[2], number(f[4]))}
		got := observe(&model, status)
		names := FIELDS
		for i in 0 ..< len(got) {
			if got[i] != f[7+i] {
				fail("MISMATCH %s/%d %s got %s want %s", name, n, names[i], got[i], f[7+i])
			}
		}
		states += 1
		free_all(context.temp_allocator)
	}
	fmt.printfln("Compared %d states from %d traces", states, traces)
}
