#+test
package epub

import "core:hash"
import "core:mem"
import "core:testing"

@(private)
navigation_member :: proc(path, xml: string) -> Zip_Member {
	payload := transmute([]byte)xml
	return {key = path, payload = payload, entry = {compressed = u32(len(xml)), inflated = u32(len(xml)), crc = hash.crc32(payload)}}
}

@(test)
navigation_choice_and_ownership :: proc(t: ^testing.T) {
	a, b := Zip_Member{key="本/a.xhtml"}, Zip_Member{key="本/b.xhtml"}
	rows := [?]Package_Row{{member=&b},{member=&a},{member=&b}}
	index: [3]Spine_Position
	positions, indexed := position_index(rows[:], index[:])
	if !testing.expect(t, indexed) {return}
	nav := navigation_member("本/menu/nav.xhtml", `<html><body>
	<nav epub:type="landmarks"><ol><li><a href="../a.xhtml">wrong</a></li></ol></nav>
	<nav epub:type="extra toc"><ol>
	<li><span><a href="../b.xhtml#%E7%AB%A0"> 第<b>一</b>章 </a></span>
	<ol><li><a href="../a.xhtml">子</a></li></ol></li>
	<li><a href="https://example.invalid/">外</a><ol>
	<li><a href="../b.xhtml#two">第二章</a></li></ol></li>
	<li><a href="../a.xhtml">  </a></li></ol></nav>
	</body></html>`)
	ncx := navigation_member("本/toc.ncx", `<ncx><navMap><navPoint>
	<navLabel><text>部</text></navLabel><content src="a.xhtml"/>
	<navPoint><navLabel><text>子 &amp; 孫</text></navLabel><content src="b.xhtml#deep"/></navPoint>
	</navPoint></navMap></ncx>`)
	p := Package_Index{rows=rows[:], nav=&nav, ncx=&ncx}
	output: [6]Navigation_Row
	text, scratch: [2048]byte
	storage := Navigation_Buffer{output[:], text[:]}
	table, err := read_navigation(&p, positions, scratch[:], storage, mem.panic_allocator())
	if !testing.expect(t, err == .None && table.source == .Nav && len(table.rows) == 3) {return}
	for &v in scratch {v = 0}
	r := table.rows
	testing.expect(t, r[0].index == 0 && r[0].depth == 0 && r[0].label == "第一章" && r[0].fragment == "章")
	testing.expect(t, r[1].index == 1 && r[1].depth == 1 && r[1].label == "子")
	testing.expect(t, r[2].index == 0 && r[2].depth == 1 && r[2].fragment == "two")
	// A valid prefix followed by a second root must not shadow the NCX.
	nav = navigation_member("本/nav.xhtml", `<nav type="toc"><ol><li><a href="b.xhtml">bad</a></li></ol></nav><second/>`)
	table, err = read_navigation(&p, positions, scratch[:], storage, mem.panic_allocator())
	if !testing.expect(t, err == .None && table.source == .Ncx && len(table.rows) == 2) {return}
	testing.expect(t, table.nav_error == .Markup && table.rows[0].label == "部" && table.rows[0].index == 1)
	testing.expect(t, table.rows[1].label == "子 & 孫" && table.rows[1].fragment == "deep" && table.rows[1].depth == 1)
	ncx.entry.crc += 1
	table, err = read_navigation(&p, positions, scratch[:], storage, mem.panic_allocator())
	if !testing.expect(t, err == .None && table.source == .Spine && len(table.rows) == 3) {return}
	testing.expect(t, table.nav_error == .Markup && table.ncx_error == .Corrupt)
	testing.expect(t, table.rows[2].label == "Chapter 3" && table.rows[2].index == 2)
	storage.text = text[:8]
	table, err = read_navigation(&p, positions, scratch[:], storage)
	testing.expect(t, err == .Limit && table.rows == nil)
}

@(test)
navigation_depth :: proc(t: ^testing.T) {
	xml, scratch, text: [4096]byte
	n := copy(xml[:], `<nav type="toc">`)
	for _ in 0 ..< 19 {n += copy(xml[n:], `<ol><li><a href="#x">章</a>`)}
	for _ in 0 ..< 19 {n += copy(xml[n:], "</li></ol>")}
	n += copy(xml[n:], `<ol><li><a href="#last">終</a></li></ol></nav>`)
	positions := [?]Spine_Position{{"nav", 3}}
	rows: [17]Navigation_Row
	table, err := navigation_parse(.Nav, "nav", xml[:n], scratch[:], positions[:], {rows[:],text[:]})
	if !testing.expect(t, err == .None && len(table.rows) == 17) {return}
	for row, i in table.rows[:16] {
		testing.expect(t, row.index == 3 && row.depth == u8(i) && row.label == "章")
	}
	testing.expect(t, rows[16].depth == 0 && rows[16].label == "終" && rows[16].fragment == "last")
}
