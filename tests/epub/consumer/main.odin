#+build darwin
package main

import e "../../.."
import "core:fmt"
import "core:crypto/sha2"
import "core:os"

// Exercise the public owner/worker boundary synchronously. No private state
// or test-only helpers are used by this external executable.
settle :: proc(b: ^e.Book, j: ^e.Job, p: ^e.Lease, row: u32, order: []u32) -> bool {
	st,_ := e.request_toc(b,row)
	if st != .Pending && st != .Ready {return false}
	for i in order {
		st,_ = e.begin(b,j)
		if st != .Issued {return false}
		if e.inspect(b).held.index != i {
			e.abandon(b,j)
			return false
		}
		st,_ = e.run(j)
		if st != .Completed {
			e.abandon(b,j)
			return false
		}
		st,_ = e.finish(b,j)
		if st != .Ready {return false}
	}
	st,_ = e.begin(b,j)
	if st == .Issued {e.abandon(b,j)}
	if st != .Idle {return false}
	st,_ = e.acquire(b,row,p)
	if st != .Ready {return false}
	defer e.release(p)
	v,err := e.view(p)
	if err.code != .None || v.index != row || len(v.spans) != 2 ||
	   v.title != fmt.tprintf("章%d",row) || v.display != fmt.tprintf("章%d\n\n本文%d",row,row) {return false}
	jump,ready,_ := e.take_jump(b)
	if ready != .Ready || !jump.has_line || jump.line_index != 2 || jump.index != row {return false}
	_,again,_ := e.take_jump(b)
	return again == .Absent
}

exercise :: proc(path: string, imported: bool) -> (ok: bool) {
	b: e.Book
	j: e.Job
	p: e.Lease
	if imported {
		source: e.Book
		if e.open_file(&source,path).code != .None {return false}
		summary: e.Summary
		defer e.summary_destroy(&summary)
		why := e.import_all(&source,&summary)
		reads := e.stats(&source)
		e.close(&source)
		if e.destroy(&source).code != .None || why.code != .None || reads.import_reads != 9 {return false}
		idx := e.summary_index_view(&summary)
		raw,err := os.read_entire_file(path,context.allocator)
		if err != nil {return false}
		defer delete(raw)
		if e.open_bytes(&b,raw,"nine.epub",{index=&idx}).code != .None {return false}
	} else if e.open_file(&b,path).code != .None {return false}
	defer {
		closed := e.close(&b)
		destroyed := e.destroy(&b)
		if closed.code != .None || destroyed.code != .None {ok = false}
	}
	before := e.stats(&b)
	if before.imported != imported || before.nav_reads != (0 if imported else 1) ||
	   before.ncx_reads != 0 || before.chapter_reads != 0 || before.resident != 0 {return false}
	if e.count(&b) != 9 || e.toc_count(&b) != 9 || e.inspect(&b).reads != 0 {return false}
	cold,err := e.toc_at(&b,4)
	if err.code != .None || cold.has_line != imported || cold.label != "目次4" {return false}
	if !settle(&b,&j,&p,4,[]u32{4,3,5}) || e.inspect(&b).reads != 3 {return false}
	if !settle(&b,&j,&p,4,nil) || e.inspect(&b).reads != 3 {return false}
	if !settle(&b,&j,&p,5,[]u32{6}) || e.inspect(&b).reads != 4 {return false}
	if !settle(&b,&j,&p,8,[]u32{8,7}) || e.inspect(&b).reads != 6 {return false}
	st,_ := e.acquire(&b,4,&p)
	if st == .Ready {e.release(&p)}
	if st != .Absent {return false}
	for i in u32(0)..<9 {
		entry,why := e.toc_at(&b,i)
		if why.code != .None || entry.has_line != (imported || i >= 3) || entry.fragment != "here" ||
		   entry.line_index != (2 if imported || i >= 3 else 0) || entry.label != fmt.tprintf("目次%d",i) {return false}
	}
	if e.close(&b).code != .None {return false}
	final := e.inspect(&b)
	work := e.stats(&b)
	if work.chapter_reads != 6 || work.conversions != 6 || work.active || work.installs != 6 ||
	   work.resident != 0 || work.leases != 0 || work.overflow {return false}
	return final.closed && final.reads == 6 && final.pins == 0 && final.held.book == 0
}

write_record :: proc(book, record: string) -> bool {
	b: e.Book
	if e.open_file(&b,book).code != .None {return false}
	defer {e.close(&b);e.destroy(&b)}
	s: e.Summary
	if e.import_all(&b,&s).code != .None {return false}
	defer e.summary_destroy(&s)
	data,why := e.encode_index(&s)
	if why.code != .None {return false}
	defer delete(data)
	return os.write_entire_file(record,data) == nil
}

// 3 denotes a rejected record with the destination still empty. A crash,
// build error or unexpected fallback must never count as a successful probe.
read_record :: proc(book, record: string) -> int {
	archive,ioerr := os.read_entire_file(book,context.allocator)
	if ioerr != nil {return 1}
	defer delete(archive)
	ctx: sha2.Context_256
	sha2.init_256(&ctx)
	sha2.update(&ctx,archive)
	digest: [32]byte
	sha2.final(&ctx,digest[:])
	b: e.Book
	{
		data,err := os.read_entire_file(record,context.allocator)
		if err != nil {return 1}
		defer delete(data)
		why := e.open_indexed(&b,archive,"nine.epub",data,digest)
		if why.code == .Stale_Record && why.phase == .Index && b == {} {return 3}
		if why.code != .None {return 1}
		for &ch in data {ch = 0}
	}
	defer {e.close(&b);e.destroy(&b)}
	before := e.stats(&b)
	if !before.imported || before.nav_reads != 0 || before.ncx_reads != 0 || before.chapter_reads != 0 {return 1}
	title,te := e.title(&b,4)
	row,re := e.toc_at(&b,4)
	if te.code != .None || re.code != .None || title != "章4" || row.label != "目次4" ||
	   !row.has_line || row.line_index != 2 || row.fragment != "here" {return 1}
	j: e.Job
	p: e.Lease
	if !settle(&b,&j,&p,4,[]u32{4,3,5}) {return 1}
	return 0
}

main :: proc() {
	if len(os.args) == 4 {
		if os.args[1] == "--encode" && write_record(os.args[2],os.args[3]) {return}
		if os.args[1] == "--decode" {os.exit(read_record(os.args[2],os.args[3]))}
		os.exit(1)
	}
	if len(os.args) != 2 || !exercise(os.args[1],false) || !exercise(os.args[1],true) {os.exit(1)}
	fmt.println("EPUB cold and imported, 9 chapters: 4,3,5 / warm / 6 / 8,7 with retained TOC lines")
}
