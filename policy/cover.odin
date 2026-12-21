package policy

// Pure cover decisions. Nothing here touches archives, allocators or
// callbacks, so the reader and the replay runner share the same code.

// Rank 1 is the legacy metadata target, 2 a cover-image property and 3 any
// other image item. Rank 0 is not a candidate. The smallest rank wins.
cover_rank :: proc(legacy, hint, image: bool) -> u8 {
	if legacy {return 1}
	if hint {return 2}
	if image {return 3}
	return 0
}

// One manifest item in manifest order. A negative member is unresolved.
Cover_Candidate :: struct {
	rank: u8,
	member: i32,
}

// cover_order lists candidate positions by tier, then manifest position, once
// per member. The caller supplies zeroed seen words covering every member and
// an out slice as long as the candidates. A short scratch gives ok false.
cover_order :: proc(candidates: []Cover_Candidate, seen: []u64, out: []u32) -> (n: int, ok: bool) {
	if len(out) < len(candidates) {return 0, false}
	for rank: u8 = 1; rank <= 3; rank += 1 {
		for c, position in candidates {
			if c.rank != rank || c.member < 0 {continue}
			word, bit := int(c.member) / 64, u64(c.member) % 64
			if word >= len(seen) {return 0, false}
			if seen[word] & (1 << bit) != 0 {continue}
			seen[word] |= 1 << bit
			out[n] = u32(position)
			n += 1
		}
	}
	return n, true
}

Cover_End :: enum u8 {Running, Absent, Accepted, Cancelled, Corrupt, Limit, Fault}

// What one candidate did. Damaged covers an empty, mislabeled or corrupt member.
Cover_Attempt :: enum u8 {Skipped, Damaged, Declined, Accepted, Cancelled, Over_Limit, Fault}

// Remaining budgets are independent. Damage is remembered, never final.
Cover_Walk :: struct {
	input, output: u64,
	damaged: bool,
	end: Cover_End,
}

cover_walk :: proc(input, output: u64) -> Cover_Walk {
	return {input = input, output = output}
}

// cover_admit debits both budgets once, before any load. Sizes are compared as
// unsigned values before subtraction and equality fits. An overrun ends the walk.
cover_admit :: proc(w: ^Cover_Walk, compressed, inflated, item_input, item_output: u64) -> bool {
	if w.end != .Running {return false}
	if compressed > item_input || inflated > item_output || compressed > w.input || inflated > w.output {
		w.end = .Limit
		return false
	}
	w.input -= compressed
	w.output -= inflated
	return true
}

// cover_settle records an attempt. A finished walk never changes again.
cover_settle :: proc(w: ^Cover_Walk, attempt: Cover_Attempt) {
	if w.end != .Running {return}
	switch attempt {
	case .Skipped, .Declined:
	case .Damaged: w.damaged = true
	case .Accepted: w.end = .Accepted
	case .Cancelled: w.end = .Cancelled
	case .Over_Limit: w.end = .Limit
	case .Fault: w.end = .Fault
	}
}

// cover_exhaust concludes a walk that ran out of candidates.
cover_exhaust :: proc(w: ^Cover_Walk) {
	if w.end != .Running {return}
	w.end = .Corrupt if w.damaged else .Absent
}

// A visit may start only when no visit or other visitor owns the book.
cover_may_enter :: proc(owned: bool) -> bool {
	return !owned
}
