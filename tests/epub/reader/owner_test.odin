#+test
#+build darwin
package reader

import e "../../.."
import "core:fmt"
import "core:os"
import "core:testing"

@(test)
snapshot_and_drain :: proc(t: ^testing.T) {
	h: Harness
	defer testing.expect(t,drain(&h))
	b,j := &h.b,&h.j
	path := fmt.tprintf("%s/book.epub",ROOT)
	for bad in ([?]string{"link.epub","pipe.epub","dir.epub"}) {
		why := e.open_file(b,fmt.tprintf("%s/%s",ROOT,bad))
		if !testing.expect(t,why.code == .IO && b^ == {}) {return}
	}
	if !testing.expect(t,e.open_file(b,path,{has_expected_hash=true}).code == .Stale_Record && b^ == {}) {return}
	if !testing.expect(t,e.open_file(b,path).code == .None && e.toc_count(b) == 5) {return}
	bytes, err := os.read_entire_file(path,context.allocator)
	if !testing.expect(t,err == nil) {return}
	defer delete(bytes)
	other: Harness
	defer testing.expect(t,drain(&other))
	first := e.info(b)
	if !testing.expect(t,e.open_bytes(&other.b,bytes,"別.EPUB",{has_expected_hash=true,expected_hash=first.digest}).code == .None) {return}
	for &x in bytes {x = 0}
	second := e.info(&other.b)
	testing.expect(t,second.digest == first.digest && second.serial > first.serial && second.title == "試験")
	testing.expect(t,e.open_file(b,path).code == .Invalid && e.inspect(b).reads == 0)
	for host in ([2]^Harness{&h,&other}) {
		book := &host.b
		st, _ := e.request_toc(book,3)
		if !testing.expect(t,st == .Pending) {return}
		st, _ = e.begin(book,&host.j)
		if !testing.expect(t,st == .Issued && host.j.ticket.index == 3) {return}
		copy_job := host.j
		_, invalid := e.run(&copy_job)
		testing.expect(t,invalid.code == .Invalid)
		_, invalid = e.begin(book,&host.j)
		testing.expect(t,invalid.code == .Invalid)
		st, _ = e.run(&host.j)
		if !testing.expect(t,st == .Completed) {return}
		if host == &h {
			_, invalid = e.finish(&other.b,j)
			testing.expect(t,invalid.code == .Invalid && e.inspect(book).active == j.ticket)
		}
		st, _ = e.finish(book,&host.j)
		if !testing.expect(t,st == .Ready) {return}
		jump, ready, _ := e.take_jump(book)
		testing.expect(t,ready == .Ready && jump.index == 3 && jump.has_line && jump.line_index == 2)
		st, _ = e.acquire(book,3,&host.pins[0])
		if !testing.expect(t,st == .Ready) {return}
		v, why := e.view(&host.pins[0])
		if !testing.expect(t,why.code == .None && v.display == "第3章\n\n日本語 text" && v.plain == v.display) {return}
		spans, blocks := v.spans,v.blocks
		if !testing.expect(t,len(spans) == 2 && len(blocks) == 1) {return}
		testing.expect(t,blocks[0].heading == 2 && spans[0].bold && spans[0].role == .Heading_Major &&
		               spans[1].italic && v.display[spans[1].from:spans[1].to] == "text")
		testing.expect(t,raw_data(v.display) == raw_data(v.plain) && len(v.display) == len(v.plain))
		copied := host.pins[0]
		testing.expect(t,e.release(&copied).code == .Invalid && e.inspect(book).pins == 1)
		st, _ = e.begin(book,&host.j)
		if !testing.expect(t,st == .Issued && host.j.ticket.index == 2) {return}
		testing.expect(t,e.close(book).code == .None && e.destroy(book).code == .Busy)
		st, _ = e.run(&host.j)
		testing.expect(t,st == .Completed)
		st, _ = e.finish(book,&host.j)
		testing.expect(t,st == .Stale && e.destroy(book).code == .Busy)
		after, still := e.view(&host.pins[0])
		testing.expect(t,still.code == .None && after.display == v.display &&
		               raw_data(after.spans) == raw_data(v.spans) && raw_data(after.blocks) == raw_data(v.blocks))
	}
	fmt.println("Verified file and byte snapshots, semantic ranges, TOC jump and retained views")
}

@(test)
chapter_titles :: proc(t: ^testing.T) {
	h: Harness
	defer testing.expect(t,drain(&h))
	b,j := &h.b,&h.j
	if !testing.expect(t,e.open_file(b,fmt.tprintf("%s/titles.epub",ROOT)).code == .None) {return}
	_, invalid := e.title(b,5)
	testing.expect(t,invalid.code == .Invalid)
	expected := [3]string{"本 文章","題 & 章","Chapter 3"}
	for i in u32(0)..<5 {
		before, why := e.title(b,i)
		if !testing.expect(t,why.code == .None && before == fmt.tprintf("Chapter %d",i+1) && e.inspect(b).reads == u64(i)) {return}
		st,_ := e.request(b,i)
		if !testing.expect(t,st == .Pending) {return}
		st,_ = e.begin(b,j)
		if !testing.expect(t,st == .Issued && j.ticket.index == i) {return}
		st,_ = e.run(j)
		pending,_ := e.title(b,i)
		if !testing.expect(t,st == .Completed && pending == before) {return}
		st,why = e.finish(b,j)
		after,_ := e.title(b,i)
		row,_ := e.toc_at(b,i)
		testing.expect(t,row.label == after)
		if i == 4 {
			testing.expect(t,st == .Failed && why.code == .Limit && after == before)
			continue
		}
		if !testing.expectf(t,st == .Ready,"chapter %d: %v",i,why) {return}
		if i < 3 {
			testing.expectf(t,after == expected[i],"chapter %d: %s",i,after)
		} else {
			testing.expect(t,len(after) == 4096 && after[4095] == 'a')
		}
	}
	first,_ := e.title(b,0)
	testing.expect(t,first == "本 文章")
	fmt.println("Verified chapter title priority and byte limits")
}

@(test)
chapter_html :: proc(t: ^testing.T) {
	h: Harness
	defer testing.expect(t,drain(&h))
	b,j := &h.b,&h.j
	if !testing.expect(t,e.open_file(b,fmt.tprintf("%s/recovery.epub",ROOT)).code == .None) {return}
	text := [5]string{"前\n後\n\n次","1 < 2 終<b","題名\n\n本文","onetwo\n\nthree\nfour深\n層末","最初と<最後>\n\n次"}
	titles := [5]string{"書名","Chapter 2","題名","Chapter 4","Chapter 5"}
	for i in u32(0)..<5 {
		st,_ := e.request(b,i)
		if !testing.expect(t,st == .Pending) {return}
		st,_ = e.begin(b,j)
		if !testing.expect(t,st == .Issued) {return}
		st,_ = e.run(j)
		if !testing.expect(t,st == .Completed) {return}
		finished,err := e.finish(b,j)
		if !testing.expectf(t,finished == .Ready,"chapter %d: %v",i,err) {return}
		st,_ = e.acquire(b,i,&h.pins[0])
		if !testing.expect(t,st == .Ready) {return}
		v,why := e.view(&h.pins[0])
		testing.expectf(t,why.code == .None && v.display == text[i],"chapter %d: %q",i,v.display)
		title,_ := e.title(b,i)
		testing.expectf(t,title == titles[i],"chapter %d: %s",i,title)
		testing.expect(t,e.release(&h.pins[0]).code == .None)
	}
	fmt.println("Verified chapter HTML recovery")
}
