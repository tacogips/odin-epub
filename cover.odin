package epub

import "base:intrinsics"
import "policy"

// The caller decides whether an offered image is usable. A signature cannot
// certify decoding or rendering. Decline moves on to the next candidate,
// Accept stops with Done and Cancel stops with Abandoned.
Cover_Decision :: enum u8 {Decline, Accept, Cancel}

// Data is borrowed read-only for this synchronous call. Copy it before
// returning if it must live longer. The key matches visit_rasters.
Cover_Visitor :: #type proc(user: rawptr, key: u64, data: []byte) -> Cover_Decision

// visit_cover_rasters offers candidate cover images in priority order. Tier one
// is the first nonempty legacy `cover` metadata target, tier two is an item with
// a `cover-image` property and tier three is any other image item. Manifest
// order breaks ties and each archive member is offered once. Only validated
// bytes are offered, within 64 MiB of compressed and of expanded work.
//
// Done means the visitor accepted. Abandoned with Cancelled means it stopped.
// Absent means no candidate was accepted and none was damaged. Failed reports
// Corrupt in Asset when every candidate was declined or damaged and one was
// damaged, and Limit or Out_Of_Memory when a hard limit stopped the visit.
// Rejected reports Invalid, Closed or Busy before any work.
visit_cover_rasters :: proc(b: ^Book, user: rawptr, visit: Cover_Visitor) -> (Status, Cause) {
	if visit == nil || b == nil || b.state == nil || b.state.handle != b {return reject(.Invalid)}
	o := b.state
	if !policy.cover_may_enter(o.importing || o.covering || o.rastering != 0) {return reject(.Busy)}
	if o.control.closed {return reject(.Closed)}
	o.covering = true
	defer o.covering = false
	return cover_scan(o, user, visit)
}

@(private)
cover_scan :: proc(o: ^Owner, user: rawptr, visit: Cover_Visitor) -> (Status, Cause) {
	a := o.allocator
	candidates: []policy.Cover_Candidate
	order: []u32
	seen: []u64
	defer delete(candidates, a)
	defer delete(order, a)
	defer delete(seen, a)
	n := len(o.index.items)
	if !allocate(&candidates, n, a) || !allocate(&order, n, a) || !allocate(&seen, (len(o.members)+63)/64, a) {
		return .Failed, {code=.Out_Of_Memory, phase=.Asset}
	}
	for item in o.index.items {
		member: i32 = -1
		if item.member != nil {member = i32(intrinsics.ptr_sub(item.member, cast(^Zip_Member)raw_data(o.members)))}
		candidates[item.ordinal] = {item.rank, member}
	}
	picked, ok := policy.cover_order(candidates, seen, order)
	if !ok {return .Failed, {code=.Invalid, phase=.Asset}}
	w := policy.cover_walk(MAX_RASTER_INPUT_BYTES, MAX_RASTER_OUTPUT_BYTES)
	fault: Cause
	for position in order[:picked] {
		if w.end != .Running {break}
		member := &o.members[candidates[position].member]
		attempt: policy.Cover_Attempt
		attempt, fault = cover_offer(o, &w, member, user, visit)
		policy.cover_settle(&w, attempt)
	}
	policy.cover_exhaust(&w)
	switch w.end {
	case .Running, .Absent: return .Absent, {}
	case .Accepted: return .Done, {}
	case .Cancelled: return .Abandoned, {code=.Cancelled, phase=.Visit}
	case .Corrupt: return .Failed, {code=.Corrupt, phase=.Asset}
	case .Limit: return .Failed, {code=.Limit, phase=.Asset}
	case .Fault: return .Failed, fault
	}
	return .Failed, {code=.Invalid, phase=.Asset}
}

// One candidate. Budgets are debited before the member is opened and never
// refunded, so failed and declined attempts still count. Every exit releases
// the loaded bytes.
@(private)
cover_offer :: proc(o: ^Owner, w: ^policy.Cover_Walk, member: ^Zip_Member, user: rawptr,
                    visit: Cover_Visitor) -> (policy.Cover_Attempt, Cause) {
	format := raster_format(member.key)
	if format == .Unknown {return .Skipped, {}}
	size, compressed := u64(member.entry.inflated), u64(member.entry.compressed)
	if size == 0 {return .Damaged, {}}
	if !policy.cover_admit(w, compressed, size, MAX_COMPRESSED_BYTES, MAX_ENTRY_BYTES) {return .Over_Limit, {}}
	data, err := zip_load(member, size, o.allocator)
	defer zip_release(&data)
	switch err {
	case .None:
	case .Limit: return .Over_Limit, {}
	case .Out_Of_Memory: return .Fault, {code=.Out_Of_Memory, phase=.Asset}
	case .Corrupt, .Markup, .Unsafe_Path, .Invalid_Spine: return .Damaged, {}
	}
	if !matches_raster(format, data.bytes) {return .Damaged, {}}
	switch visit(user, u64(member.entry.local_offset)+1, data.bytes) {
	case .Accept: return .Accepted, {}
	case .Cancel: return .Cancelled, {}
	case .Decline: return .Declined, {}
	}
	return .Declined, {}
}
