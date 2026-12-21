#+test
#+build darwin
package reader

import e "../../.."
import "core:fmt"
import "core:os"
import "core:testing"
import "core:mem"

Visit_State :: struct {
	n,stop: u32,
}

observe_import :: proc(user: rawptr, section: e.Section_View) -> e.Error {
	v := (^Visit_State)(user)
	if v.n != section.index || section.title != fmt.tprintf("第%d章",v.n) ||
	   section.plain != section.display || len(section.blocks) != 1 ||
	   len(section.spans) != 2 {return .Rich_Data}
	v.n += 1
	if v.stop == v.n {return .Cancelled}
	return .None
}

reject_record :: proc(t: ^testing.T, data: []byte, idx: e.Index_View) {
	b: e.Book
	local := idx
	why := e.open_bytes(&b,data,"test.epub",{index=&local})
	testing.expectf(t,why.code == .Stale_Record && why.phase == .Index && b == {},"record: %v",why)
	if b != {} {e.close(&b);e.destroy(&b)}
}

@(test)
import_reopen :: proc(t: ^testing.T) {
	raw,ioerr := os.read_entire_file(fmt.tprintf("%s/book.epub",ROOT),context.allocator)
	if !testing.expect(t,ioerr == nil) {return}
	defer delete(raw)
	h,other: Harness
	defer testing.expect(t,drain(&h))
	defer testing.expect(t,drain(&other))
	b := &h.b
	h.budget.a = context.allocator
	if !testing.expect(t,e.open_bytes(b,raw,"本.epub",{},mem.Allocator{procedure=allocator,data=&h.budget}).code == .None) {return}
	testing.expect(t,e.stats(b).nav_reads == 1 && e.stats(b).chapter_reads == 0)
	s: e.Summary
	defer e.summary_destroy(&s)
	h.budget.fail = true
	why := e.import_all(b,&s)
	h.budget.fail = false
	testing.expect(t,why.code == .Out_Of_Memory && s == {})
	vs := Visit_State{stop=3}
	why = e.import_all(b,&s,observe_import,&vs)
	testing.expectf(t,why.code == .Cancelled && why.phase == .Visit && why.has_index && why.index == 2 &&
	                s == {} && vs.n == 3,"aborted %v",why)
	vs = {}
	why = e.import_all(b,&s,observe_import,&vs)
	if !testing.expectf(t,why.code == .None && vs.n == 5,"import %v",why) {return}
	testing.expect(t,e.import_all(b,&s).code == .Invalid)
	st := e.stats(b)
	testing.expect(t,st.chapter_reads == 8 && st.import_reads == 8 && st.conversions == 8 && st.resident == 0)
	old,_ := e.toc_at(b,3)
	label,_ := e.title(b,3)
	testing.expect(t,!old.has_line && label == "頁3" && e.inspect(b).generation == 0)
	if !testing.expect(t,drain(&h)) {return}
	v := e.summary_view(&s)
	idx := e.summary_index_view(&s)
	if !testing.expect(t,len(v.pages) == 5 && idx.count == 5 && idx.source == .Nav && len(idx.rows) == 5) {return}
	testing.expectf(t,v.metadata_json == "{\"creator\":\"山田 \\\"甲\\\"\\n乙\",\"language\":\"ja\"}","json %q",v.metadata_json)
	for row,i in idx.rows {
		testing.expect(t,v.pages[i] == fmt.tprintf("第%d章\n\n日本語 text",i) &&
		               idx.titles[i] == fmt.tprintf("第%d章",i) && row.has_line && row.line_index == 2 &&
		               row.fragment == "here" && row.label == fmt.tprintf("頁%d",i))
	}
	bad := idx
	bad.digest[0] ~= 1
	reject_record(t,raw,bad)
	bad = idx
	bad.version += 1
	reject_record(t,raw,bad)
	bad = idx
	bad.asset_mode = .Cache
	reject_record(t,raw,bad)
	bad = idx
	bad.paths = idx.paths[1:]
	reject_record(t,raw,bad)
	bad = idx
	bad.titles = idx.titles[1:]
	reject_record(t,raw,bad)
	path := idx.paths[2]
	idx.paths[2] = idx.paths[3]
	reject_record(t,raw,idx)
	idx.paths[2] = path
	row := idx.rows[2]
	idx.rows[2].has_line = false
	reject_record(t,raw,idx)
	idx.rows[2] = row
	idx.rows[2].label = "x\x00y"
	reject_record(t,raw,idx)
	idx.rows[2] = row
	idx.rows[2].depth = 16
	reject_record(t,raw,idx)
	idx.rows[2] = row
	// A trusted line hint cannot override an actual fragment after demand.
	idx.rows[2].line_index = 42
	b = &other.b
	if !testing.expect(t,e.open_bytes(b,raw,"本.epub",{index=&idx}).code == .None) {return}
	e.summary_destroy(&s)
	for &c in raw {c = 0}
	after,_ := e.toc_at(b,2)
	final,_ := e.title(b,2)
	st = e.stats(b)
	testing.expect(t,st.imported && st.nav_reads == 0 && st.ncx_reads == 0 && st.chapter_reads == 0 &&
	               after.line_index == 42 && after.label == "頁2" && after.fragment == "here" && final == "第2章")
	testing.expect(t,e.import_all(b,&s).code == .Busy && s == {})
	status,_ := e.request_toc(b,2)
	if !testing.expect(t,status == .Pending) {return}
	status,_ = e.begin(b,&other.j)
	if !testing.expect(t,status == .Issued) {return}
	status,_ = e.run(&other.j)
	if !testing.expect(t,status == .Completed) {return}
	status,_ = e.finish(b,&other.j)
	if !testing.expect(t,status == .Ready) {return}
	jump,ready,_ := e.take_jump(b)
	after,_ = e.toc_at(b,2)
	testing.expect(t,ready == .Ready && jump.has_line && jump.line_index == 2 && after.line_index == 2 &&
	               e.stats(b).chapter_reads == 1)
	fmt.println("Verified full import rollback, copied index and lazy reopen")
}
