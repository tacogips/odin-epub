package epub

// Work counters include failed and stale jobs once the owner consumes them.
// Import uses the same conversion path but never updates the lazy controller.
Stats :: struct {
	nav_reads, ncx_reads, chapter_reads, conversions, import_reads: u64,
	installs, discards: u64,
	resident, leases: u32,
	active, imported, overflow: bool,
}

stats :: proc(b: ^Book) -> Stats {
	o := owner(b)
	if o == nil {return {}}
	result := o.counters
	result.imported = o.imported
	result.active = o.control.physical != nil
	result.discards = o.control.discards
	for p in o.control.pins {if p != nil {result.leases += 1}}
	for s in o.control.slots {if s.state == .Ready {result.resident += 1}}
	return result
}

@(private)
count_work :: proc(o: ^Owner, j: ^Job, importing: bool) {
	c := &o.counters
	if j.read {
		if c.chapter_reads < max(u64) {c.chapter_reads += 1} else {c.overflow = true}
		if importing {
			if c.import_reads < max(u64) {c.import_reads += 1} else {c.overflow = true}
		}
	}
	if j.converted {
		if c.conversions < max(u64) {c.conversions += 1} else {c.overflow = true}
	}
}
