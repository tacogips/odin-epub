#+test
package epub

import "core:mem"
import "core:testing"
import "core:strings"

@(test)
index_v1_rejects_short_or_impossible_records_before_allocating :: proc(t: ^testing.T) {
	// Independent BKEP v1 layout: 56-byte header, two empty path/title
	// lengths and one 24-byte TOC row. No field data are present.
	record: [88]byte
	copy(record[:], "BKEP")
	record[4], record[16], record[20] = 1, 1, 1
	book: Book
	for end in 0..<len(record) {
		why := open_indexed(&book,nil,"a.epub",record[:end],{},mem.nil_allocator())
		testing.expect(t, why.code == .Stale_Record && book.state == nil)
	}
	for offset in ([2]int{16,20}) {
		record[offset] = 2
		why := open_indexed(&book,nil,"a.epub",record[:],{},mem.nil_allocator())
		testing.expect(t, why.code == .Stale_Record && book.state == nil)
		record[offset] = 1
	}
	// At the minimum plausible size, the first allocation must be reached.
	why := open_indexed(&book,nil,"a.epub",record[:],{},mem.nil_allocator())
	testing.expect(t, why.code == .Out_Of_Memory && book.state == nil)
	testing.expect_value(t, int(HEADER_BYTES), 56)
	testing.expect_value(t, int(MIN_SPINE_BYTES), 8)
	testing.expect_value(t, int(MIN_TOC_ROW_BYTES), 24)
}

@(test)
chapter_depth_limit_preserves_visible_void_elements :: proc(t: ^testing.T) {
	prefix := strings.repeat("<div>",96,context.allocator)
	defer delete(prefix)
	raw := strings.concatenate({prefix,"<head><br><img></head><img><br><image/>本"},context.allocator)
	defer delete(raw)
	scratch := make([]byte,len(raw))
	defer delete(scratch)
	x: Control_XML
	cursor: Chapter_Cursor
	testing.expect(t, control_init(&x,transmute([]byte)raw,scratch) == .None)
	for _ in 0..<96 {
		event,err := chapter_next(&x,&cursor)
		testing.expect(t, event == .Enter && err == .None)
	}
	for want in ([4]Chapter_Event{.Image,.Line_Break,.SVG_Image,.Text}) {
		event,err := chapter_next(&x,&cursor)
		testing.expect(t, event == want && err == .None && x.depth == 96)
	}
	testing.expect(t,x.text == "本")
}

@(test)
chapter_markers_preserve_neighboring_utf8 :: proc(t: ^testing.T) {
	stop: u32
	job := Job{stop=&stop}
	section := Section{a=context.allocator}
	defer delete(section.bytes)
	w := Body{s=&section}
	body_text(&w,&job,{},"\ufffc日本\ufffc\ufffcＡ\ufffc")
	testing.expect(t,w.err == .None && string(section.bytes[:w.n]) == "\ufffd日本\ufffd\ufffdＡ\ufffd")
}

@(test)
container_compatibility_only_at_known_depths :: proc(t: ^testing.T) {
	scratch: [256]byte
	buf: Reference_Buffer
	for raw in ([2]string{"<container><rootfile full-path='a.opf'/></container>",
	                      "<container><rootfiles><rootfile full-path='a.opf'/></rootfiles></container>"}) {
		path,err := container_path(transmute([]byte)raw,scratch[:],&buf)
		testing.expect(t,err == .None && path == "a.opf")
	}
	unrelated := "<container><other><rootfile full-path='a.opf'/></other></container>"
	_,err := container_path(transmute([]byte)unrelated,scratch[:],&buf)
	testing.expect(t,err == .Corrupt)
}
