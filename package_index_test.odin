#+test
package epub

import "core:fmt"
import "core:os"
import "core:mem"
import "core:testing"

@(test)
package_occurrences :: proc(t: ^testing.T) {
	members := [?]Zip_Member{
		{key="OPS/a", entry={inflated=16*1024*1024}}, {key="OPS/b"}, {key="OPS/nav"},
		{key="OPS/opf"}, {key="OPS/toc"},
	}
	items: [8]Package_Item
	rows: [10]Package_Row
	metadata: Package_Metadata
	scratch: [8192]byte
	xml := `<opf:package xmlns:opf="urn:opf"><metadata>
	<dc:title>  </dc:title><dc:title> 本 &amp; <![CDATA[&amp;]]> </dc:title>
	<title>ignored</title><creator>山田</creator><language>ja</language></metadata>
	<manifest><item id="z" href="a"/><item id="b" href="b" media-type="text/html"/>
	<item id="t" href="toc"/><item id="n" href="nav" properties="cover nav toc"/>
	<item id="remote" href="https://example.invalid/asset"/></manifest>
	<spine toc="t"><itemref idref="z"/><itemref idref="b"/><itemref idref="z" linear="no"/></spine>
	</opf:package>`
	p, err := package_index(transmute([]byte)xml, scratch[:], "OPS/opf", "stem", members[:], items[:], rows[:], &metadata)
	if !testing.expect(t, err == .None && len(p.rows) == 3) {return}
	testing.expect(t, p.title == "本 & &amp;" && p.creator == "山田" && p.language == "ja")
	testing.expect(t, p.nav == &members[2] && p.ncx == &members[4])
	testing.expect(t, p.rows[0].member == &members[0] && p.rows[1].member == &members[1] &&
	               p.rows[2].member == p.rows[0].member && !p.rows[2].linear && p.reserved == 32*1024*1024)
	for bad in ([?]string{
		`<item id="x" href="a"/><item id="x" href="b"/>`,
		`<item id="x" href="a" media-type="image/jpeg"/>`,
		`<item id="x" href="opf"/>`, `<item id="x" href="absent"/>`,
		`<item id="y" href="a"/>`, `<wrapper><item id="x" href="a"/></wrapper>`,
	}) {
		raw := fmt.tprintf(`<package><manifest>%s</manifest><spine><itemref idref="x"/></spine></package>`, bad)
		rejected, why := package_index(transmute([]byte)raw, scratch[:], "OPS/opf", "stem", members[:], items[:], rows[:], &metadata)
		testing.expectf(t, why == .Invalid_Spine && rejected.rows == nil, "invalid %s", bad)
	}
	for count in 8 ..= 9 {
		raw: [1024]byte
		n := copy(raw[:], `<package><manifest><item id="x" href="a"/></manifest><spine>`)
		for _ in 0 ..< count {n += copy(raw[n:], `<itemref idref="x"/>`)}
		n += copy(raw[n:], "</spine></package>")
		result, reason := package_index(raw[:n], scratch[:], "OPS/opf", "stem", members[:], items[:], rows[:], &metadata)
		if count == 8 {
			testing.expect(t, reason == .None && result.reserved == 128*1024*1024 && result.title == "stem")
		} else {
			testing.expect(t, reason == .Limit && result.rows == nil)
		}
	}
}

when ZIP_TEST_DIR != "" {
	@(test)
	package_archive :: proc(t: ^testing.T) {
		verify_packages(t, ZIP_TEST_DIR)
	}
}

@(private)
verify_packages :: proc(t: ^testing.T, dir: string) {
	for variant in ([?]string{"classic","descriptors","unsigned"}) {
		path := fmt.tprintf("%s/%s.epub", dir, variant)
		bytes, err := os.read_entire_file(path, context.allocator)
		if !testing.expect(t, err == nil) {return}
		defer delete(bytes)
		storage: [16]Zip_Member
		extents: [16]u64
		members, valid := zip_directory(bytes, storage[:], extents[:])
		if !testing.expect(t, valid) {return}
		opf, exists := zip_lookup(members,"本/book.opf")
		if !testing.expect(t,exists) {return}
		failed, refused := zip_load(opf,4096,mem.nil_allocator())
		if !testing.expect(t,refused == .Out_Of_Memory && failed.bytes == nil) {return}
		book: Book
		why := open_bytes(&book,bytes,path)
		if !testing.expect(t,why.code == .None) {return}
		defer {
			testing.expect(t,close(&book).code == .None)
			testing.expect(t,destroy(&book).code == .None)
		}
		result := book.state.index
		if !testing.expect(t,len(result.rows) == 2 && inspect(&book).reads == 0) {return}
		testing.expect(t, result.title == "試験 & 本" && result.creator == "太郎")
		testing.expect(t, result.rows[0].member.key == "本/第一章.xhtml" &&
		               result.rows[0].member == result.rows[1].member && result.reserved == 20)
		positions: [2]Spine_Position
		order, indexed := position_index(result.rows, positions[:])
		if !testing.expect(t, indexed && result.nav != nil && result.ncx != nil) {return}
		labels, nav_scratch: [2048]byte
		toc: [2]Navigation_Row
		dest := Navigation_Buffer{toc[:], labels[:]}
		denied, oom := read_navigation(&result, order, nav_scratch[:], dest, mem.nil_allocator())
		testing.expect(t, oom == .Out_Of_Memory && denied.rows == nil)
		table, nav_err := read_navigation(&result, order, nav_scratch[:], dest)
		if !testing.expect(t, nav_err == .None && table.source == .Nav && len(table.rows) == 2) {return}
		testing.expect(t, toc[0].label == "章の先頭" && toc[0].index == 0 && toc[0].fragment == "章")
		testing.expect(t, toc[1].label == "注" && toc[1].index == 0 && toc[1].fragment == "note")
		// Corrupt only this in-memory directory record. The NCX is stored,
		// so recovery after the failed NAV does not depend on its buffer.
		result.nav.entry.crc ~= 1
		alt, alt_err := read_navigation(&result, order, nav_scratch[:], dest)
		if !testing.expect(t, alt_err == .None && alt.source == .Ncx && len(alt.rows) == 1) {return}
		testing.expect(t, alt.nav_error == .Corrupt && toc[0].label == "予備の目次" && toc[0].index == 0)
		testing.expect(t, result.items[0].id == "a" && result.title == "試験 & 本")
		bad, decoded := zip_read(result.rows[0].member, 10)
		defer zip_release(&bad)
		testing.expect(t, !decoded)
		job: Job
		status,_ := request_toc(&book,0)
		if !testing.expect(t,status == .Pending) {return}
		status,_ = begin(&book,&job)
		if !testing.expect(t,status == .Issued) {return}
		status,_ = run(&job)
		testing.expect(t,status == .Completed)
		cause: Cause
		status,cause = finish(&book,&job)
		testing.expect(t,status == .Failed && cause.code == .Corrupt && cause.phase == .Chapter &&
		               cause.has_index && cause.index == 0 && inspect(&book).reads == 1)
		fmt.println("EPUB indexed", variant)
	}
}
