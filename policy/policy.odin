package policy

import "core:unicode/utf8"

MAX_FRAGMENT_BYTES :: 2048

Target_Kind :: enum u8 { Top, Fragment, Line, Search }
Target :: struct {
	kind: Target_Kind,
	fragment: string,
	line: u32,
	token: u64,
}

// Reject malformed targets before changing demand or consuming a generation.
target_valid :: proc(target: Target) -> bool {
	switch target.kind {
	case .Top:
		return len(target.fragment) == 0 && target.line == 0 && target.token == 0
	case .Fragment:
		if len(target.fragment) == 0 || len(target.fragment) > MAX_FRAGMENT_BYTES || target.line != 0 || target.token != 0 || !utf8.valid_string(target.fragment) {return false}
		for b in transmute([]u8)target.fragment {
			if b == 0 {return false}
		}
		return true
	case .Line:
		return len(target.fragment) == 0 && target.token == 0
	case .Search:
		return len(target.fragment) == 0 && target.line == 0 && target.token != 0
	}
	return false
}

// charge leaves the previous total unchanged when the inclusive cap is exceeded.
charge :: proc(used, amount, cap: u64) -> (u64, bool) {
	if used > cap || amount > cap - used {return used, false}
	return used + amount, true
}

extent_fits :: proc(offset, length, end: u64) -> bool {
	return offset <= end && length <= end - offset
}

product_fits :: proc(count, stride, remaining: u64) -> bool {
	return stride == 0 || count <= remaining / stride
}

// window returns inclusive endpoints only for a valid focus.
window :: proc(focus, count: u32) -> (lo, hi: u32, ok: bool) {
	if focus >= count {return 0, 0, false}
	lo = focus
	if focus > 0 {lo = focus - 1}
	hi = focus
	if focus < count - 1 {hi = focus + 1}
	return lo, hi, true
}

Ticket :: struct {
	book, generation, attempt: u64,
	index: u32,
}

// Physical job validation is the caller's responsibility and precedes this gate.
authoritative :: proc(live, active_present, running, in_window: bool, current_book, current_generation: u64, active, ticket: Ticket) -> bool {
	return live && active_present && running && in_window &&
		ticket == active && ticket.book == current_book &&
		ticket.generation == current_generation
}

// Only an authoritative, unabandoned and successful completion may replace the
// resident semantic payload, final title and line hints, and then all together.
publishes :: proc(accepted, dropped, failed: bool) -> bool {
	return accepted && !dropped && !failed
}

issue :: proc(current, ceiling: u64) -> (u64, bool) {
	if current >= ceiling {return current, false}
	return current + 1, true
}

// json_string_size counts the encoded bytes of a JSON string, including its
// quotes. The caller validates UTF-8 and the field's text policy separately.
// On overflow or cap exhaustion it returns zero and false.
json_string_size :: proc(value: string, cap: u64) -> (u64, bool) {
	total, ok := charge(0, 2, cap)
	if !ok {return 0, false}
	for b in transmute([]u8)value {
		cost: u64 = 1
		switch b {
		case '"', '\\', '\b', '\f', '\n', '\r', '\t':
			cost = 2
		case:
			if b < 0x20 {cost = 6}
		}
		total, ok = charge(total, cost, cap)
		if !ok {return 0, false}
	}
	return total, true
}

// Toc_Size_Row contains the fields of a caller's compact TOC encoding
// (see encode_index). Titles must already satisfy the caller's UTF-8 and text policy.
Toc_Size_Row :: struct {
	title: string,
	page_index: u32,
	depth: u16,
	has_line: bool,
	line_index: u32,
}

@(private)
decimal_size :: proc(value: u32) -> u64 {
	n := value
	digits: u64 = 1
	for n >= 10 {
		n /= 10
		digits += 1
	}
	return digits
}

// toc_json_size counts the complete encoded array before allocating it. The
// cap is inclusive; rejection returns zero so no partial count is published.
toc_json_size :: proc(rows: []Toc_Size_Row, cap: u64) -> (u64, bool) {
	total, ok := charge(0, 2, cap) // brackets
	if !ok {return 0, false}
	for row, i in rows {
		if i > 0 {
			total, ok = charge(total, 1, cap) // comma
			if !ok {return 0, false}
		}
		// {"title":, "page_index":, "depth":} without spaces
		total, ok = charge(total, 33, cap)
		if !ok {return 0, false}
		title_size, title_ok := json_string_size(row.title, cap - total)
		if !title_ok {return 0, false}
		total, ok = charge(total, title_size, cap)
		if !ok {return 0, false}
		total, ok = charge(total, decimal_size(row.page_index), cap)
		if !ok {return 0, false}
		total, ok = charge(total, decimal_size(u32(row.depth)), cap)
		if !ok {return 0, false}
		if row.has_line {
			total, ok = charge(total, 14 + decimal_size(row.line_index), cap)
			if !ok {return 0, false}
		}
	}
	return total, true
}
