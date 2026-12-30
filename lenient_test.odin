#+test
package epub

import "core:fmt"
import "core:mem"
@(require) import "core:os"
import "core:testing"

LENIENT_DIR :: #config(EPUB_LENIENT_DIR,"")

@(test)
lenient_references :: proc(t: ^testing.T) {
	pad :: "0000000000000000000000000000000000000000"
	cases := [?]struct {input, strict, repaired: string}{
		{"&#"+pad+"65;", "&#"+pad+"65;", "A"},
		{"&#x"+pad+"41;", "&#x"+pad+"41;", "A"},
		{"&#X"+pad+"41;", "&#X"+pad+"41;", "A"},
		{"&#+65;&#x+41;&#X+41;", "&#+65;&#x+41;&#X+41;", "AAA"},
		{"&#-65;&#++65;&#+;&#+x41;", "&#-65;&#++65;&#+;&#+x41;", "&#-65;&#++65;&#+;&#+x41;"},
		{"&#+0;&#x110000;&#xD800;&#xFFFE;&#x;&#;&#12a;&#65", "&#+0;&#x110000;&#xD800;&#xFFFE;&#x;&#;&#12a;&#65", "&#+0;&#x110000;&#xD800;&#xFFFE;&#x;&#;&#12a;&#65"},
		{"&#+38;lt;&amp;#65;", "&#+38;lt;&#65;", "&lt;&#65;"},
		{"&#65;&#x1f600;&nbsp;&unknown;", "A😀\u00a0&unknown;", "A😀\u00a0&unknown;"},
	}
	scratch: [128]byte
	for c in cases {
		n := copy(scratch[:],c.input)
		testing.expect_value(t,xml_decode(scratch[:n]),c.strict)
		copy(scratch[:],c.input)
		testing.expect_value(t,xml_decode(scratch[:n],true),c.repaired)
	}
}

@(test)
lenient_doctype :: proc(t: ^testing.T) {
	cases := [?]struct {head: string, complete: bool}{
		{` html PUBLIC "a>b" 'c>d'>`,true},
		{` html [<!-- ']> --><?p ]>?><!ATTLIST p a CDATA "]>">] >`,true},
		{` html [<!ENTITY first "a>b"><!ENTITY % p SYSTEM "a>b">%p;]>`,true},
		{` html [<!-- ]>`,false},
		{` html [<?p ]>`,false},
		{` html [<!ENTITY x "unterminated]>`,false},
		{` html [<!ENTITY x <p> ]>`,false},
		{` html [] x>`,false},
		{` html <p>`,false},
	}
	for c in cases {
		document := fmt.tprintf("<!DOCTYPE%s<p>x</p>",c.head)
		expected := len("<!DOCTYPE")+len(c.head) if c.complete else -1
		testing.expect_value(t,doctype_end(transmute([]byte)document,len("<!DOCTYPE")),expected)
	}
}

// Compare measured and written bytes using the same buffer for every vector.
@(private)
lenient_check_repair :: proc(t: ^testing.T, src, expected: []byte) -> bool {
	dst: [12]byte
	n, valid := repair_utf8(nil,src)
	if !testing.expectf(t,n == len(expected) && valid == (string(src) == string(expected)),
	                    "UTF-8 vector size or validity for %v",src) {return false}
	written, still_valid := repair_utf8(dst[:n],src)
	return testing.expectf(t,written == n && still_valid == valid && string(dst[:n]) == string(expected),
	                       "UTF-8 vector bytes for %v",src)
}

@(test)
lenient_utf8_parts :: proc(t: ^testing.T) {
	cases := [?]struct {src, expected: string}{
		{"",""},
		{"é😀","é😀"},
		{"\xe3<x","�<x"},
		{"\xe3\x81<x","�<x"},
		{"\xf0\x90\x80","�"},
		{"\xed\xa0\x80","���"},
		{"\xe0\x9f\x80","���"},
		{"\xf4\x90\x80\x80","����"},
		{"\xc0\xaf","��"},
	}
	for c in cases {
		if !lenient_check_repair(t,transmute([]byte)c.src,transmute([]byte)c.expected) {return}
	}
}

when LENIENT_DIR != "" {
	@(test)
	lenient_utf8_vectors :: proc(t: ^testing.T) {
		data, err := os.read_entire_file(LENIENT_DIR+"/utf8.bin",context.allocator)
		if !testing.expect(t,err == nil) {return}
		defer delete(data)
		count := 0
		for at := 0; at < len(data); {
			if !testing.expect(t,len(data)-at >= 2) {return}
			n, m := int(data[at]), int(data[at+1])
			at += 2
			if !testing.expect(t,n >= 1 && n <= 4 && m <= 12 && n+m <= len(data)-at) {return}
			if !lenient_check_repair(t,data[at:at+n],data[at+n:at+n+m]) {return}
			at += n+m
			count += 1
		}
		testing.expect_value(t,count,256+256*256+18*18*18+18*18*18*18)
	}
}

@(private)
Lenient_Budget :: struct {
	inner: mem.Allocator,
	left: int,
	refused: bool,
}

@(private)
lenient_budget :: proc(data: rawptr, mode: mem.Allocator_Mode, size, alignment: int,
                       old: rawptr, old_size: int, loc := #caller_location) -> ([]byte, mem.Allocator_Error) {
	// lifetime: data belongs to the synchronous allocation sweep iteration.
	b := (^Lenient_Budget)(data)
	#partial switch mode {
	case .Alloc, .Alloc_Non_Zeroed, .Resize, .Resize_Non_Zeroed:
		if b.left == 0 {
			b.refused = true
			return nil,.Out_Of_Memory
		}
		b.left -= 1
	}
	return b.inner.procedure(b.inner.data,mode,size,alignment,old,old_size,loc)
}

@(private)
lenient_alloc_round :: proc(a: mem.Allocator) -> (Cause, bool) {
	s, err := new(Section,a)
	if err != nil || s == nil {return {code=.Out_Of_Memory,phase=.Chapter},false}
	s.a = a
	defer free_section(s)
	first := [1]u32{1}
	next: [1]u32
	rows := [1]Navigation_Row{{fragment="anchor"}}
	mapping := Row_Map{first=first[:],next=next[:],rows=rows[:]}
	stop: u32
	// lifetime: this call owns the mapping and stop word; s owns the buffers.
	j := Job{result=s,lenient=true,stop=&stop,mapping=&mapping}
	source: string : "\xef\xbb\xbf<h1>T</h1>\r\n<p id='anchor'>caf\xe9</p>"
	why := convert(&j,transmute([]byte)source)
	return why,s.text == "T\n\ncaf�" && len(s.updates) == 1 &&
	       s.updates[0].cell.present && s.updates[0].cell.line == 2
}

@(test)
lenient_allocation_failures :: proc(t: ^testing.T) {
	for i in 0..<128 {
		track: mem.Tracking_Allocator
		mem.tracking_allocator_init(&track,context.allocator)
		budget := Lenient_Budget{inner=mem.tracking_allocator(&track),left=i}
		// lifetime: the budget and tracking allocator span the entire round.
		why, matched := lenient_alloc_round({procedure=lenient_budget,data=&budget})
		live, bad := len(track.allocation_map), len(track.bad_free_array)
		mem.tracking_allocator_destroy(&track)
		if !testing.expectf(t,live == 0 && bad == 0,"allocator budget %d leaked or freed invalid memory",i) {return}
		if budget.refused {
			if !testing.expectf(t,why.code == .Out_Of_Memory,"allocator budget %d returned %v",i,why) {return}
		} else {
			testing.expectf(t,why.code == .None && matched,"successful allocation round returned %v",why)
			return
		}
	}
	testing.expect(t,false,"allocation sweep exhausted")
}

when LENIENT_DIR != "" {
	@(private)
	lenient_read_chapter :: proc(t: ^testing.T, book: ^Book, name, expected: string, lenient: bool) {
		state, _ := request(book,0)
		if !testing.expect_value(t,state,Status.Pending) {return}
		job: Job
		// lifetime: book borrows the local job only until finish or abandon.
		job_ptr := cast(^Job)rawptr(&job)
		state, _ = begin(book,job_ptr)
		if !testing.expect_value(t,state,Status.Issued) {return}
		defer if job != {} {abandon(book,job_ptr)}
		state, _ = run(job_ptr)
		if !testing.expect_value(t,state,Status.Completed) {return}
		why: Cause
		state, why = finish(book,job_ptr)
		switch expected {
		case "!Markup", "!Limit":
			code := Error.Markup if expected == "!Markup" else Error.Limit
			testing.expectf(t,state == .Failed && why == Cause{code=code,phase=.Decode,has_index=true},
			                "chapter outcome %s (lenient=%v): %v %v, expected %s",name,lenient,state,why,expected)
		case:
			if !testing.expectf(t,state == .Ready,"chapter outcome %s (lenient=%v): %v %v",name,lenient,state,why) {return}
			lease: Lease
			// lifetime: book borrows the local lease until the deferred release.
			lease_ptr := cast(^Lease)rawptr(&lease)
			state, _ = acquire(book,0,lease_ptr)
			if !testing.expect_value(t,state,Status.Ready) {return}
			defer testing.expect_value(t,release(lease_ptr).code,Error.None)
			v, cause := view(lease_ptr)
			testing.expectf(t,cause.code == .None && v.display == expected && v.plain == expected,
			                "chapter text %s (lenient=%v): got %q expected %q",name,lenient,v.display,expected)
		}
	}

	@(private)
	lenient_archive :: proc(t: ^testing.T, name, strict, repaired: string) {
		path := fmt.tprintf("%s/%s.epub",LENIENT_DIR,name)
		data, err := os.read_entire_file(path,context.allocator)
		if !testing.expectf(t,err == nil,"missing chapter fixture %s: %v",name,err) {return}
		defer delete(data)
		for mode in ([2]bool{false,true}) {
			book: Book
			options: Options
			if mode {options.lenient = true}
			why := open_bytes(&book,data,"chapter.epub",options)
			if !testing.expectf(t,why.code == .None,"opening %s: %v",name,why) {return}
			defer {
				testing.expect_value(t,close(&book).code,Error.None)
				testing.expect_value(t,destroy(&book).code,Error.None)
			}
			want := repaired if mode else strict
			if want != "?" {lenient_read_chapter(t,&book,name,want,mode)}
		}
	}

	@(test)
	lenient_signed_chapter :: proc(t: ^testing.T) {
		lenient_archive(t,"signed","&#+65;&#x+41;&#X+41; &#-65;&#++65;&#+;&#+x41;","AAA &#-65;&#++65;&#+;&#+x41;")
	}

	@(test)
	lenient_two_doctypes :: proc(t: ^testing.T) {
		lenient_archive(t,"two-doctypes","]>\n\ny","]>\n\ny")
	}

	@(test)
	lenient_damaged_chapter :: proc(t: ^testing.T) {
		lenient_archive(t,"latin1","!Markup","caf�")
	}

	@(test)
	lenient_chapters :: proc(t: ^testing.T) {
		pad :: "0000000000000000000000000000000000000000"
		lenient_archive(t,"decimal","&#"+pad+"65;","A")
		lenient_archive(t,"hex","&#x"+pad+"41;","A")
		lenient_archive(t,"upper-hex","&#X"+pad+"41;","A")
		bad :: "&#+0;&#x110000;&#xD800;&#xFFFE;&#x;&#;&#12a;&#65"
		lenient_archive(t,"bad-numbers",bad,bad)
		lenient_archive(t,"one-pass","&#+38;lt;","&lt;")
		lenient_archive(t,"alt","[Image: &#+65;]","[Image: A]")
		lenient_archive(t,"subset","]>\n\n&boom; subset","&boom; subset")
		lenient_archive(t,"nested","]>\n\n&lol9;","&lol9;")
		lenient_archive(t,"external","?","&x;")
		lenient_archive(t,"subset-notes","?","x")
		lenient_archive(t,"known-entity","]>\n\n©","©")
		lenient_archive(t,"quoted-doctype",`b" 'c>d'>`+"\n\nx","x")
		lenient_archive(t,"malformed-doctype","y","y")
		lenient_archive(t,"inner-doctype","]>y","]>y")
		lenient_archive(t,"partial-utf8","!Markup","�x")
		lenient_archive(t,"attribute-utf8","!Markup","ok")
		lenient_archive(t,"raw-nul","!Markup","!Markup")
		lenient_archive(t,"repair-at-cap","!Markup","x")
		lenient_archive(t,"repair-over-cap","!Markup","!Limit")
	}

	@(test)
	lenient_import_and_reopen :: proc(t: ^testing.T) {
		data, err := os.read_entire_file(LENIENT_DIR+"/latin1.epub",context.allocator)
		if !testing.expect(t,err == nil) {return}
		defer delete(data)
		strict, repaired: Book
		if !testing.expect_value(t,open_bytes(&strict,data,"latin1.epub").code,Error.None) {return}
		defer {
			testing.expect_value(t,close(&strict).code,Error.None)
			testing.expect_value(t,destroy(&strict).code,Error.None)
		}
		if !testing.expect_value(t,open_bytes(&repaired,data,"latin1.epub",{lenient=true}).code,Error.None) {return}
		defer {
			testing.expect_value(t,close(&repaired).code,Error.None)
			testing.expect_value(t,destroy(&repaired).code,Error.None)
		}
		summary: Summary
		defer summary_destroy(&summary)
		why := import_all(&strict,&summary)
		if !testing.expect(t,why == Cause{code=.Markup,phase=.Decode,has_index=true} && summary == {}) {return}
		if !testing.expect_value(t,import_all(&repaired,&summary).code,Error.None) {return}
		pages := summary_view(&summary).pages
		if !testing.expect(t,len(pages) == 1 && pages[0] == "caf�") {return}
		record, cause := encode_index(&summary)
		if !testing.expect_value(t,cause.code,Error.None) {return}
		defer delete(record)
		digest := info(&repaired).digest
		for mode in ([2]bool{false,true}) {
			reopened: Book
			why = open_indexed(&reopened,data,"latin1.epub",record,digest,lenient=mode)
			if !testing.expect_value(t,why.code,Error.None) {return}
			defer {
				testing.expect_value(t,close(&reopened).code,Error.None)
				testing.expect_value(t,destroy(&reopened).code,Error.None)
			}
			// The same record isolates chapter decoding. In production, use the
			// same mode when importing and reopening a record.
			lenient_read_chapter(t,&reopened,"latin1 reopened","caf�" if mode else "!Markup",mode)
		}
	}
}
