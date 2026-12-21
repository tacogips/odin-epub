// Plain consumer of the library root. It imports only the root package (its
// production sources and policy), reads bytes into memory and prints one
// canonical text dump. The verifier rewrites this single root import to build
// the same caller against a vendor-free copy. No renderer, application, store
// or search package is reachable from this program.
package main

import e "../../../.."
import "base:runtime"
import "core:fmt"
import "core:mem"
import "core:os"
import "core:slice"
import "core:strings"

put :: proc(sb: ^strings.Builder, format: string, args: ..any) {
	_ = fmt.sbprintf(sb,format,..args)
}

// Backslash and newline are the only escapes of the dump format.
esc :: proc(sb: ^strings.Builder, s: string) {
	for i in 0..<len(s) {
		switch s[i] {
		case '\\': strings.write_string(sb,"\\\\")
		case '\n': strings.write_string(sb,"\\n")
		case: strings.write_byte(sb,s[i])
		}
	}
}

flag :: proc(on: bool, c: byte) -> byte {return c if on else '-'}

// One occurrence: text, semantic spans, blocks and links in publication order.
section :: proc(sb: ^strings.Builder, v: e.Section_View) {
	put(sb,"SEC %d|",v.index)
	esc(sb,v.title)
	strings.write_byte(sb,'|')
	esc(sb,v.display)
	strings.write_byte(sb,'\n')
	for s in v.spans {
		f := [5]byte{flag(s.bold,'b'),flag(s.italic,'i'),flag(s.strike,'s'),flag(s.code,'c'),flag(s.link,'l')}
		put(sb,"SPAN %d|%d|%d|%s|%v\n",v.index,s.from,s.to,string(f[:]),s.role)
	}
	for b in v.blocks {
		put(sb,"BLK %d|%d|%d|%v\n",v.index,b.line,b.heading,b.pre)
	}
	for l,n in v.links {
		if !l.active {
			put(sb,"LNK %d|%d|%d|%d|inert\n",v.index,n,l.from,l.to)
			continue
		}
		put(sb,"LNK %d|%d|%d|%d|active|%d|",v.index,n,l.from,l.to,l.index)
		esc(sb,l.fragment)
		strings.write_byte(sb,'|')
		esc(sb,l.href)
		strings.write_byte(sb,'\n')
	}
}

row_line :: proc(sb: ^strings.Builder, tag: string, n: int, row: e.Toc_Row) {
	put(sb,"%s %d|%d|",tag,n,row.index)
	esc(sb,row.label)
	strings.write_byte(sb,'|')
	esc(sb,row.fragment)
	if row.has_line {put(sb,"|line %d\n",row.line_index)} else {strings.write_string(sb,"|none\n")}
}

toc :: proc(b: ^e.Book, sb: ^strings.Builder, tag: string) -> bool {
	for r in 0..<e.toc_count(b) {
		row,why := e.toc_at(b,r)
		if why.code != .None {return false}
		row_line(sb,tag,int(r),row)
	}
	return true
}

// Complete every wanted slot with the synchronous owner/worker protocol.
drain :: proc(b: ^e.Book, j: ^e.Job) -> bool {
	for {
		st,_ := e.begin(b,j)
		if st == .Idle {return true}
		if st != .Issued {return false}
		ran,_ := e.run(j)
		if ran != .Completed {return false}
		st,_ = e.finish(b,j)
		if st != .Ready && st != .Failed {return false}
	}
}

demand :: proc(b: ^e.Book, sb: ^strings.Builder) -> bool {
	// Heap-owned: the book keeps these handles, so they must not live on this frame.
	j := new(e.Job)
	p := new(e.Lease)
	defer free(j)
	defer free(p)
	for i in 0..<e.count(b) {
		st,_ := e.request(b,i)
		// A repeated corrupt member is already Failed when it is requested again.
		if st != .Pending && st != .Ready && st != .Failed {return false}
		if !drain(b,j) {return false}
		why: e.Cause
		st,why = e.acquire(b,i,p)
		if st == .Failed {
			put(sb,"FAIL %d|%v|%v\n",i,why.code,why.phase)
			continue
		}
		if st != .Ready {return false}
		v,err := e.view(p)
		if err.code != .None || raw_data(v.display) != raw_data(v.plain) {return false}
		section(sb,v)
		if e.release(p).code != .None {return false}
	}
	return true
}

// The core copies its input. Overwriting the caller's buffer after open must
// leave every later read unchanged.
open_copy :: proc(b: ^e.Book, orig: []byte, opts: e.Options, a := context.allocator) -> e.Cause {
	data := slice.clone(orig)
	defer delete(data)
	why := e.open_bytes(b,data,"book.epub",opts,a)
	for &c in data {c = 0xAA}
	return why
}

Visit :: struct {
	sb: strings.Builder,
	n: u32,
}

visit :: proc(user: rawptr, v: e.Section_View) -> e.Error {
	s := (^Visit)(user)
	if v.index != s.n {return .Invalid}
	s.n += 1
	section(&s.sb,v)
	return .None
}

report :: proc(orig: []byte) -> bool {
	demanded: strings.Builder
	defer strings.builder_destroy(&demanded)
	cold: strings.Builder
	defer strings.builder_destroy(&cold)
	{
		b: e.Book
		if open_copy(&b,orig,{}).code != .None {return false}
		defer {
			e.close(&b)
			e.destroy(&b)
		}
		before := e.stats(&b)
		if before.chapter_reads != 0 || before.resident != 0 {return false}
		put(&cold,"COUNT %d %d\n",e.count(&b),e.toc_count(&b))
		if !toc(&b,&cold,"TOC0") || e.inspect(&b).reads != 0 {return false}
		if !demand(&b,&demanded) || !toc(&b,&demanded,"TOC1") {return false}
		after := e.stats(&b)
		if after.chapter_reads != after.conversions || after.leases != 0 {return false}
	}

	// A fresh book through import_all: same decoder, same text, then the
	// summary must outlive its book.
	imported := Visit{}
	defer strings.builder_destroy(&imported.sb)
	summary: e.Summary
	defer e.summary_destroy(&summary)
	{
		b: e.Book
		if open_copy(&b,orig,{}).code != .None {return false}
		defer {
			e.close(&b)
			e.destroy(&b)
		}
		if e.import_all(&b,&summary,visit,&imported).code != .None {return false}
		if e.stats(&b).import_reads != u64(e.count(&b)) {return false}
	}
	view := e.summary_view(&summary)
	out: strings.Builder
	defer strings.builder_destroy(&out)
	strings.write_string(&out,strings.to_string(cold))
	strings.write_string(&out,strings.to_string(demanded))
	put(&out,"IMPORT_SAME_TEXT %v\n",strings.to_string(imported.sb) == section_only(strings.to_string(demanded)))
	for page,i in view.pages {
		put(&out,"PAGE %d|",i)
		esc(&out,view.index.paths[i])
		strings.write_byte(&out,'|')
		esc(&out,view.index.titles[i])
		strings.write_byte(&out,'|')
		esc(&out,page)
		strings.write_byte(&out,'\n')
	}
	for row,i in view.index.rows {row_line(&out,"IROW",i,row)}

	// Reopen from the copied record and demand again without reading the NAV.
	idx := e.summary_index_view(&summary)
	again: strings.Builder
	defer strings.builder_destroy(&again)
	{
		b: e.Book
		if open_copy(&b,orig,{index=&idx}).code != .None {return false}
		defer {
			e.close(&b)
			e.destroy(&b)
		}
		if !e.stats(&b).imported {return false}
		if !demand(&b,&again) {return false}
	}
	put(&out,"INDEXED_SAME_TEXT %v\n",section_only(strings.to_string(again)) == section_only(strings.to_string(demanded)))
	fmt.print(strings.to_string(out))
	return true
}

// Keep only the SEC, SPAN, BLK, LNK and FAIL lines, dropping TOC rows.
section_only :: proc(dump: string) -> string {
	sb: strings.Builder
	strings.builder_init(&sb,context.temp_allocator)
	rest := dump
	for line in strings.split_lines_iterator(&rest) {
		if strings.has_prefix(line,"TOC") {continue}
		strings.write_string(&sb,line)
		strings.write_byte(&sb,'\n')
	}
	return strings.to_string(sb)
}

// Bad archives must be rejected by open with a typed cause, or fail one
// occurrence on demand. Print the facts for the producer to compare.
bad :: proc(orig: []byte) -> bool {
	b: e.Book
	why := open_copy(&b,orig,{})
	if why.code != .None {
		fmt.printfln("ERR %v|%v|%v",why.code,why.phase,b == {})
		return b == {}
	}
	defer {
		e.close(&b)
		e.destroy(&b)
	}
	sb: strings.Builder
	defer strings.builder_destroy(&sb)
	ok := demand(&b,&sb)
	fmt.print(strings.to_string(sb))
	return ok
}

// Ownership protocol under a leak-tracking allocator. Every line is a fact the
// producer compares: refused or stale operations must give typed causes and
// the book must end with nothing allocated.
stale :: proc(orig: []byte) -> bool {
	track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track,context.allocator)
	a := mem.tracking_allocator(&track)
	b: e.Book
	if open_copy(&b,orig,{},a).code != .None {return false}
	j: e.Job
	p, q: e.Lease
	_,_ = e.request(&b,0)
	if !drain(&b,&j) {return false}
	st,why := e.acquire(&b,0,&p)
	fmt.printfln("acquire|%v|%v",st,why.code)
	v,err := e.view(&p)
	fmt.printfln("view|%v|%s",err.code,v.title)
	copied := p
	st,why = e.acquire(&b,0,&p)
	fmt.printfln("acquire-occupied|%v|%v",st,why.code)
	st,why = e.request(&b,e.count(&b))
	fmt.printfln("request-range|%v|%v",st,why.code)
	why = e.destroy(&b)
	fmt.printfln("destroy-open|%v",why.code)
	why = e.close(&b)
	fmt.printfln("close|%v",why.code)
	st,why = e.acquire(&b,0,&q)
	fmt.printfln("acquire-closed|%v|%v",st,why.code)
	st,why = e.request(&b,0)
	fmt.printfln("request-closed|%v|%v",st,why.code)
	why = e.destroy(&b)
	fmt.printfln("destroy-pinned|%v",why.code)
	_,err = e.view(&copied)
	fmt.printfln("view-copy|%v",err.code)
	why = e.release(&copied)
	fmt.printfln("release-copy|%v",why.code)
	why = e.release(&p)
	fmt.printfln("release|%v",why.code)
	_,err = e.view(&p)
	fmt.printfln("view-released|%v",err.code)
	why = e.release(&p)
	fmt.printfln("release-twice|%v",why.code)
	why = e.destroy(&b)
	fmt.printfln("destroy|%v",why.code)
	why = e.close(&b)
	fmt.printfln("close-destroyed|%v",why.code)
	st,why = e.acquire(&b,0,&q)
	fmt.printfln("acquire-destroyed|%v|%v",st,why.code)
	_,err = e.view(&copied)
	fmt.printfln("view-after-destroy|%v",err.code)
	leaked := len(track.allocation_map) + len(track.bad_free_array)
	mem.tracking_allocator_destroy(&track)
	fmt.printfln("LEAKS %d",leaked)
	return true
}

Budget :: struct {
	inner: runtime.Allocator,
	left: int,
	failed: bool,
}

budget_proc :: proc(data: rawptr, mode: runtime.Allocator_Mode, size, alignment: int,
                    old_memory: rawptr, old_size: int, loc := #caller_location) -> ([]byte, runtime.Allocator_Error) {
	b := (^Budget)(data)
	#partial switch mode {
	case .Alloc, .Alloc_Non_Zeroed, .Resize, .Resize_Non_Zeroed:
		if b.left == 0 {
			b.failed = true
			return nil,.Out_Of_Memory
		}
		b.left -= 1
	}
	return b.inner.procedure(b.inner.data,mode,size,alignment,old_memory,old_size,loc)
}

// One refused allocation must give a typed Out_Of_Memory cause and leave the
// output handle empty. Returns (consistent, completed without refusal).
oom_round :: proc(orig: []byte, budget: ^Budget) -> (consistent, complete: bool) {
	a := runtime.Allocator{procedure=budget_proc,data=budget}
	b: e.Book
	why := open_copy(&b,orig,{},a)
	if why.code != .None {
		return budget.failed && why.code == .Out_Of_Memory && b == {},false
	}
	defer {
		e.close(&b)
		e.destroy(&b)
	}
	summary: e.Summary
	defer e.summary_destroy(&summary)
	why = e.import_all(&b,&summary)
	if why.code != .None {
		return budget.failed && why.code == .Out_Of_Memory && summary == {},false
	}
	return !budget.failed,true
}

oom :: proc(orig: []byte) -> bool {
	for n in 0..<200000 {
		track: mem.Tracking_Allocator
		mem.tracking_allocator_init(&track,context.allocator)
		budget := Budget{inner=mem.tracking_allocator(&track),left=n}
		consistent,complete := oom_round(orig,&budget)
		leaked := len(track.allocation_map) + len(track.bad_free_array)
		mem.tracking_allocator_destroy(&track)
		if !consistent || leaked != 0 {
			fmt.printfln("OOM FAILED at limit %d: consistent=%v leaked=%d",n,consistent,leaked)
			return false
		}
		if complete {
			fmt.printfln("OOM sweep: %d refused limits then success without leaks",n)
			return true
		}
	}
	return false
}

// Cold demand only: a failing chapter is reported per chapter (FAIL rows) while
// the others stay readable. import_all is all-or-nothing and is not used here.
demand_only :: proc(orig: []byte) -> bool {
	out: strings.Builder
	defer strings.builder_destroy(&out)
	b: e.Book
	if open_copy(&b,orig,{}).code != .None {return false}
	defer {
		e.close(&b)
		e.destroy(&b)
	}
	if !demand(&b,&out) {return false}
	if e.stats(&b).leases != 0 {return false}
	fmt.print(strings.to_string(out))
	return true
}

// ---- optional cover visit ------------------------------------------------

Cover_Run :: struct {
	script: string,
	n: int,
	out: strings.Builder,
}

// The script gives one decision per offer: d declines, a accepts, c cancels.
// Further offers are declined. Each offer prints its position, archive key,
// byte count, byte sum and first four bytes, all independently recomputable.
cover_visit :: proc(user: rawptr, key: u64, data: []byte) -> e.Cover_Decision {
	r := (^Cover_Run)(user)
	sum: u64
	for c in data {sum += u64(c)}
	head: [4]byte
	copy(head[:],data)
	put(&r.out,"OFFER %d|%d|%d|%d|%02x%02x%02x%02x\n",r.n,key,len(data),sum,head[0],head[1],head[2],head[3])
	decision := e.Cover_Decision.Decline
	if r.n < len(r.script) {
		switch r.script[r.n] {
		case 'a': decision = .Accept
		case 'c': decision = .Cancel
		}
	}
	r.n += 1
	return decision
}

visit_once :: proc(b: ^e.Book, script: string) -> string {
	r := Cover_Run{script=script}
	defer strings.builder_destroy(&r.out)
	st,why := e.visit_cover_rasters(b,&r,cover_visit)
	put(&r.out,"RESULT %v|%v|%v\n",st,why.code,why.phase)
	return strings.clone(strings.to_string(r.out),context.temp_allocator)
}

// The same visit must give identical output on a fresh book, after
// chapters were demanded, after a full import and on an indexed reopen.
cover :: proc(orig: []byte, script: string) -> bool {
	track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track,context.allocator)
	defer mem.tracking_allocator_destroy(&track)
	a := mem.tracking_allocator(&track)
	first: string
	stable_ok := true
	{
		b: e.Book
		if open_copy(&b,orig,{},a).code != .None {return false}
		first = visit_once(&b,script)
		stable_ok &&= visit_once(&b,script) == first
		j: e.Job
		if st,_ := e.request(&b,0); st != .Pending && st != .Ready {return false}
		if !drain(&b,&j) {return false}
		stable_ok &&= visit_once(&b,script) == first
		e.close(&b)
		if e.destroy(&b).code != .None {return false}
	}
	{
		b: e.Book
		if open_copy(&b,orig,{},a).code != .None {return false}
		summary: e.Summary
		defer e.summary_destroy(&summary)
		if e.import_all(&b,&summary).code != .None {return false}
		stable_ok &&= visit_once(&b,script) == first
		e.close(&b)
		if e.destroy(&b).code != .None {return false}
		idx := e.summary_index_view(&summary)
		reopened: e.Book
		if open_copy(&reopened,orig,{index=&idx},a).code != .None {return false}
		stable_ok &&= visit_once(&reopened,script) == first
		e.close(&reopened)
		if e.destroy(&reopened).code != .None {return false}
	}
	fmt.print(first)
	fmt.printfln("STABLE %v",stable_ok)
	fmt.printfln("LEAKS %d",len(track.allocation_map)+len(track.bad_free_array))
	return true
}

// One visit and one leak check, for archives too large to repeat many times.
cover_once :: proc(orig: []byte, script: string) -> bool {
	track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track,context.allocator)
	defer mem.tracking_allocator_destroy(&track)
	b: e.Book
	if open_copy(&b,orig,{},mem.tracking_allocator(&track)).code != .None {return false}
	fmt.print(visit_once(&b,script))
	e.close(&b)
	if e.destroy(&b).code != .None {return false}
	fmt.printfln("LEAKS %d",len(track.allocation_map)+len(track.bad_free_array))
	return true
}

Probe :: struct {
	b: ^e.Book,
	lease: ^e.Lease,
	held: ^e.Job,
	rasters: int,
	probed: bool,
}

decoy :: proc(_: rawptr, _: u64, _: []byte) -> e.Cover_Decision {
	return .Accept
}

count_raster :: proc(user: rawptr, _: int, _: int, _: u64, _: []byte) {
	(^Probe)(user).rasters += 1
}

// Every mutating entry and every other visitor is refused while a cover
// visit runs. The worker entry point and read-only views stay available.
probe_visit :: proc(user: rawptr, _: u64, _: []byte) -> e.Cover_Decision {
	p := (^Probe)(user)
	if p.probed {return .Decline}
	p.probed = true
	b := p.b
	st,why := e.visit_cover_rasters(b,nil,decoy)
	fmt.printfln("nested|%v|%v",st,why.code)
	fmt.printfln("close|%v",e.close(b).code)
	fmt.printfln("destroy|%v",e.destroy(b).code)
	st,why = e.request(b,1)
	fmt.printfln("request|%v|%v",st,why.code)
	st,why = e.request_toc(b,1)
	fmt.printfln("request-toc|%v|%v",st,why.code)
	st,why = e.retry(b,1)
	fmt.printfln("retry|%v|%v",st,why.code)
	st,why = e.refresh(b,0)
	fmt.printfln("refresh|%v|%v",st,why.code)
	st,why = e.cancel(b)
	fmt.printfln("cancel|%v|%v",st,why.code)
	spare := new(e.Job)
	defer free(spare)
	st,why = e.begin(b,spare)
	fmt.printfln("begin|%v|%v",st,why.code)
	st,why = e.finish(b,p.held)
	fmt.printfln("finish|%v|%v",st,why.code)
	st,why = e.abandon(b,p.held)
	fmt.printfln("abandon|%v|%v",st,why.code)
	other := new(e.Lease)
	defer free(other)
	st,why = e.acquire(b,1,other)
	fmt.printfln("acquire|%v|%v",st,why.code)
	fmt.printfln("release|%v",e.release(p.lease).code)
	_,st,why = e.take_jump(b)
	fmt.printfln("take-jump|%v|%v",st,why.code)
	summary: e.Summary
	fmt.printfln("import|%v|%v",e.import_all(b,&summary).code,summary == {})
	e.visit_rasters(p.lease,p,count_raster)
	fmt.printfln("rasters|%d",p.rasters)
	v,err := e.view(p.lease)
	fmt.printfln("view|%v|%s",err.code,v.title)
	st,why = e.run(p.held)
	fmt.printfln("worker-run|%v|%v",st,why.code)
	return .Decline
}

// A lease and a job issued before the visit stay valid across it.
cover_guard :: proc(orig: []byte) -> bool {
	track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track,context.allocator)
	defer mem.tracking_allocator_destroy(&track)
	a := mem.tracking_allocator(&track)
	b: e.Book
	if open_copy(&b,orig,{},a).code != .None {return false}
	j,held: e.Job
	lease: e.Lease
	if st,_ := e.request(&b,0); st != .Pending {return false}
	if !drain(&b,&j) {return false}
	if st,_ := e.acquire(&b,0,&lease); st != .Ready {return false}
	if st,_ := e.refresh(&b,1); st != .Pending {return false}
	if st,_ := e.begin(&b,&held); st != .Issued {return false}
	probe := Probe{b=&b,lease=&lease,held=&held}
	st,why := e.visit_cover_rasters(&b,&probe,probe_visit)
	fmt.printfln("visit|%v|%v|%v",st,why.code,why.phase)
	v,err := e.view(&lease)
	fmt.printfln("after-view|%v|%s",err.code,v.title)
	finished,_ := e.finish(&b,&held)
	fmt.printfln("after-finish|%v",finished)
	fmt.printfln("after-release|%v",e.release(&lease).code)
	if !drain(&b,&j) {return false}
	fmt.printfln("after-close|%v",e.close(&b).code)
	fmt.printfln("after-destroy|%v",e.destroy(&b).code)
	fmt.printfln("LEAKS %d",len(track.allocation_map)+len(track.bad_free_array))
	return true
}

// Invalid, closed, copied and destroyed handles are refused before any work.
cover_state :: proc(orig: []byte) -> bool {
	st,why := e.visit_cover_rasters(nil,nil,decoy)
	fmt.printfln("nil-book|%v|%v",st,why.code)
	zero: e.Book
	st,why = e.visit_cover_rasters(&zero,nil,decoy)
	fmt.printfln("zero-book|%v|%v",st,why.code)
	b: e.Book
	if open_copy(&b,orig,{}).code != .None {return false}
	st,why = e.visit_cover_rasters(&b,nil,nil)
	fmt.printfln("nil-visitor|%v|%v",st,why.code)
	copied := b
	st,why = e.visit_cover_rasters(&copied,nil,decoy)
	fmt.printfln("copied|%v|%v",st,why.code)
	st,why = e.visit_cover_rasters(&b,nil,decoy)
	fmt.printfln("fresh|%v|%v",st,why.code)
	e.close(&b)
	st,why = e.visit_cover_rasters(&b,nil,decoy)
	fmt.printfln("closed|%v|%v",st,why.code)
	e.destroy(&b)
	st,why = e.visit_cover_rasters(&b,nil,decoy)
	fmt.printfln("destroyed|%v|%v",st,why.code)
	return true
}

// Refuse the n-th allocation after open. A refused visit gives a typed
// Out_Of_Memory, leaves only offers that really happened, leaks nothing and
// leaves the book usable for an identical visit afterwards.
cover_oom :: proc(orig: []byte, script: string) -> bool {
	baseline: string
	{
		b: e.Book
		if open_copy(&b,orig,{}).code != .None {return false}
		baseline = visit_once(&b,script)
		e.close(&b)
		e.destroy(&b)
	}
	for n in 0..<1000 {
		track: mem.Tracking_Allocator
		mem.tracking_allocator_init(&track,context.allocator)
		budget := Budget{inner=mem.tracking_allocator(&track),left=max(int)}
		a := runtime.Allocator{procedure=budget_proc,data=&budget}
		b: e.Book
		if open_copy(&b,orig,{},a).code != .None {return false}
		budget.left = n
		got := visit_once(&b,script)
		refused := budget.failed
		consistent := true
		if refused {
			lines := strings.split_lines(got,context.temp_allocator)
			want := strings.split_lines(baseline,context.temp_allocator)
			last := lines[len(lines)-2]
			consistent = last == "RESULT Failed|Out_Of_Memory|Asset"
			for line in lines[:len(lines)-2] {
				if !strings.has_prefix(line,"OFFER ") {consistent = false}
			}
			for line,i in lines[:len(lines)-2] {
				if i >= len(want) || line != want[i] {consistent = false}
			}
		} else {
			consistent = got == baseline
		}
		budget.left,budget.failed = max(int),false
		again := visit_once(&b,script)
		e.close(&b)
		destroyed := e.destroy(&b).code == .None
		leaked := len(track.allocation_map) + len(track.bad_free_array)
		mem.tracking_allocator_destroy(&track)
		if !consistent || again != baseline || !destroyed || leaked != 0 {
			fmt.printfln("COVER OOM FAILED at limit %d: consistent=%v repeat=%v leaked=%d",n,consistent,again == baseline,leaked)
			return false
		}
		if !refused {
			fmt.printfln("COVER OOM sweep: %d refused limits then success without leaks",n)
			return true
		}
	}
	return false
}

main :: proc() {
	args := os.args
	mode,path,script := "","",""
	switch len(args) {
	case 2: path = args[1]
	case 3: mode,path = args[1],args[2]
	case 4: mode,path,script = args[1],args[2],args[3]
	case: os.exit(2)
	}
	orig,err := os.read_entire_file(path,context.allocator)
	if err != nil {os.exit(2)}
	defer delete(orig)
	ok: bool
	switch mode {
	case "": ok = report(orig)
	case "--bad": ok = bad(orig)
	case "--oom": ok = oom(orig)
	case "--stale": ok = stale(orig)
	case "--demand": ok = demand_only(orig)
	case "--cover": ok = cover(orig,script)
	case "--cover-once": ok = cover_once(orig,script)
	case "--cover-guard": ok = cover_guard(orig)
	case "--cover-state": ok = cover_state(orig)
	case "--cover-oom": ok = cover_oom(orig,script)
	case: os.exit(2)
	}
	if !ok {os.exit(1)}
}
