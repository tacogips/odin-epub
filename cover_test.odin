#+test
package epub

import "core:hash"
import "core:testing"
import "policy"

@(test)
cover_ranks_follow_metadata_and_manifest :: proc(t: ^testing.T) {
	members := [?]Zip_Member{
		{key="OPS/a.png"}, {key="OPS/b.jpg"}, {key="OPS/c.gif"}, {key="OPS/ch.xhtml"},
		{key="OPS/d.png"}, {key="OPS/e.png"}, {key="OPS/l.png"}, {key="OPS/opf"},
	}
	items: [8]Package_Item
	rows: [4]Package_Row
	metadata: Package_Metadata
	scratch: [4096]byte
	xml := `<package><metadata>
	<meta name="creator" content="L"/><meta name="cover" content="  "/><meta content="L"/>
	<meta name=" COVER " content=" L "/><meta name="cover" content="a"/></metadata>
	<manifest><item id="ch" href="ch.xhtml" media-type="application/xhtml+xml"/>
	<item id="a" href="a.png" media-type=" IMAGE/PNG "/>
	<item id="b" href="b.jpg" properties="x Cover-Image y" media-type="text/plain"/>
	<item id="c" href="c.gif" media-type=" image/ "/><item id="d" href="d.png"/>
	<item id="e" href="e.png" properties="cover-imagex" media-type="image/png"/>
	<item id="L" href="l.png" media-type="text/plain"/></manifest>
	<spine><itemref idref="ch"/></spine></package>`
	p, err := package_index(transmute([]byte)xml, scratch[:], "OPS/opf", "stem", members[:], items[:], rows[:], &metadata)
	if !testing.expect(t, err == .None && len(p.items) == 7) {return}
	want := [?]struct {id: string, ordinal: u32, rank: u8}{
		{"ch", 0, 0}, {"a", 1, 3}, {"b", 2, 2}, {"c", 3, 0}, {"d", 4, 0}, {"e", 5, 3}, {"L", 6, 1},
	}
	for w in want {
		item := package_find(p.items, w.id)
		if !testing.expectf(t, item != nil && item.ordinal == w.ordinal && item.rank == w.rank, "item %s: %v", w.id, item) {return}
	}
	// A target that names no manifest ID promotes nobody and IDs keep their case.
	for target in ([?]string{"l", "missing"}) {
		raw := [?]string{`<package><metadata><meta name="cover" content="`, target, `"/></metadata><manifest>
		<item id="L" href="l.png" media-type="image/png"/><item id="ch" href="ch.xhtml"/></manifest>
		<spine><itemref idref="ch"/></spine></package>`}
		text := make([dynamic]byte, context.temp_allocator)
		for part in raw {append(&text, part)}
		q, why := package_index(text[:], scratch[:], "OPS/opf", "stem", members[:], items[:], rows[:], &metadata)
		if !testing.expect(t, why == .None) {return}
		item := package_find(q.items, "L")
		testing.expect(t, item != nil && item.rank == 3)
	}
}

@(private="file")
Cover_Log :: struct {
	keys: [8]u64,
	lengths: [8]int,
	n: int,
	script: string,
}

@(private="file")
log_visit :: proc(user: rawptr, key: u64, data: []byte) -> Cover_Decision {
	log := (^Cover_Log)(user)
	log.keys[log.n], log.lengths[log.n] = key, len(data)
	decision: Cover_Decision
	if log.n < len(log.script) {
		switch log.script[log.n] {
		case 'a': decision = .Accept
		case 'c': decision = .Cancel
		}
	}
	log.n += 1
	return decision
}

@(private="file")
stored :: proc(key: string, data: []byte, offset: u32) -> Zip_Member {
	size := u32(len(data))
	return {key=key, entry={method=0, crc=hash.crc32(data), compressed=size, inflated=size, local_offset=offset}, payload=data}
}

@(private="file")
candidate :: proc(members: []Zip_Member, items: []Package_Item, ordinal: u32, member: int, rank: u8) {
	items[ordinal] = {ordinal=ordinal, rank=rank}
	if member >= 0 {items[ordinal].member = &members[member]}
}

@(test)
cover_scan_offers_each_member_once_in_priority_order :: proc(t: ^testing.T) {
	png := transmute([]byte)string("\x89PNG\r\n\x1a\nxx")
	jpg := transmute([]byte)string("\xff\xd8\xffyy")
	bad := transmute([]byte)string("not an image")
	members := [?]Zip_Member{
		stored("a.png", png, 10), stored("b.jpg", jpg, 20), stored("c.png", bad, 30),
		stored("d.png", png, 40), stored("e.txt", png, 50), stored("f.png", nil, 60),
	}
	items: [7]Package_Item
	// Manifest order: image alias of a, hint b, damaged c, legacy alias of a,
	// unsupported e, empty f and an unresolved item.
	candidate(members[:], items[:], 0, 0, 3)
	candidate(members[:], items[:], 1, 1, 2)
	candidate(members[:], items[:], 2, 2, 3)
	candidate(members[:], items[:], 3, 0, 1)
	candidate(members[:], items[:], 4, 4, 3)
	candidate(members[:], items[:], 5, 5, 3)
	candidate(members[:], items[:], 6, -1, 3)
	o := Owner{allocator=context.allocator, members=members[:], index={items=items[:]}}
	log := Cover_Log{}
	st, why := cover_scan(&o, &log, log_visit)
	testing.expect(t, st == .Failed && why == Cause{code=.Corrupt, phase=.Asset})
	testing.expect(t, log.n == 2 && log.keys[0] == 11 && log.keys[1] == 21 && log.lengths[0] == len(png))
	log = {script="da"}
	st, why = cover_scan(&o, &log, log_visit)
	testing.expect(t, st == .Done && why == Cause{} && log.n == 2)
	log = {script="c"}
	st, why = cover_scan(&o, &log, log_visit)
	testing.expect(t, st == .Abandoned && why == Cause{code=.Cancelled, phase=.Visit} && log.n == 1)
	// Damage is only remembered, so a later acceptance wins.
	items[4].rank, items[5].rank = 0, 0
	items[0].rank, items[3].rank = 0, 3
	candidate(members[:], items[:], 6, 3, 3)
	log = {script="a"}
	st, why = cover_scan(&o, &log, log_visit)
	testing.expect(t, st == .Done && why == Cause{} && log.n == 1 && log.keys[0] == 21)
	log = {script="dd"}
	st, why = cover_scan(&o, &log, log_visit)
	testing.expect(t, st == .Failed && why.code == .Corrupt && log.n == 3 && log.keys[2] == 41)
	// A clean exhaustion without damage is absence, not failure.
	items[2].rank = 0
	log = {}
	st, why = cover_scan(&o, &log, log_visit)
	testing.expect(t, st == .Absent && why == Cause{} && log.n == 3)
	for &item in items {item.rank = 0}
	log = {}
	st, why = cover_scan(&o, &log, log_visit)
	testing.expect(t, st == .Absent && why == Cause{} && log.n == 0)
}

@(test)
cover_scan_debits_before_loading_and_never_refunds :: proc(t: ^testing.T) {
	names := [?]string{"a.png", "b.png", "c.png", "d.png", "e.png"}
	members: [5]Zip_Member
	items: [5]Package_Item
	claim :: proc(members: []Zip_Member, items: []Package_Item, i: int, name: string, compressed, inflated: u32) {
		// No payload exists. Admission passes and the load fails after the debit.
		members[i] = {key=name, entry={method=0, compressed=compressed, inflated=inflated, local_offset=u32(i)}}
		candidate(members, items, u32(i), i, 3)
	}
	for i in 0 ..< 4 {claim(members[:], items[:], i, names[i], 16<<20, 16<<20)}
	o := Owner{allocator=context.allocator, members=members[:], index={items=items[:4]}}
	log := Cover_Log{}
	// Four shares of 16 MiB equal both budgets. Equality fits and every load is damage.
	st, why := cover_scan(&o, &log, log_visit)
	testing.expect(t, st == .Failed && why == Cause{code=.Corrupt, phase=.Asset} && log.n == 0)
	// One more byte stops the visit even though the earlier debits were for damaged loads.
	claim(members[:], items[:], 4, names[4], 1, 1)
	o.index.items = items[:]
	st, why = cover_scan(&o, &log, log_visit)
	testing.expect(t, st == .Failed && why == Cause{code=.Limit, phase=.Asset} && log.n == 0)
	// The per-item limits refuse one byte over before any load.
	for over in ([2][2]u32{{16<<20, 16<<20 + 1}, {20<<20 + 1, 16<<20}}) {
		claim(members[:], items[:], 0, names[0], over[0], over[1])
		o.index.items = items[:1]
		st, why = cover_scan(&o, &log, log_visit)
		testing.expect(t, st == .Failed && why == Cause{code=.Limit, phase=.Asset} && log.n == 0)
	}
	// The exact per-item size is admitted and reaches the load.
	claim(members[:], items[:], 0, names[0], 20<<20, 16<<20)
	st, why = cover_scan(&o, &log, log_visit)
	testing.expect(t, st == .Failed && why == Cause{code=.Corrupt, phase=.Asset})
	testing.expect(t, policy.cover_may_enter(false) && !policy.cover_may_enter(true))
}
