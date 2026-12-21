#+test
#+build darwin
package reader

import e "../../.."
import "core:fmt"
import "core:testing"

@(test)
chapter_blocks :: proc(t: ^testing.T) {
	h: Harness
	defer testing.expect(t,drain(&h))
	b,j := &h.b,&h.j
	if !testing.expect(t,e.open_file(b,fmt.tprintf("%s/blocks.epub",ROOT)).code == .None) {return}
	expected := [3]string{
		"9. 九\n   続き\n10. 十\n  • 内側\n  • 最後\n    戻る",
		"│ 引用\n│ 次\n\n────────────────────────────────",
		"  a\t& b\n\nあ  \n\nab cd",
	}
	for i in u32(0)..<5 {
		st,why := e.request(b,i)
		if !testing.expect(t,st == .Pending) {return}
		st,_ = e.begin(b,j)
		if !testing.expect(t,st == .Issued && j.ticket.index == i) {return}
		st,_ = e.run(j)
		if !testing.expect(t,st == .Completed) {return}
		st,why = e.finish(b,j)
		if i >= 3 {
			testing.expect(t,st == .Failed && why.code == .Limit && why.phase == .Decode)
			st,_ = e.acquire(b,i,&h.pins[0])
			testing.expect(t,st == .Failed)
			continue
		}
		if !testing.expectf(t,st == .Ready,"section %d: %v",i,why) {return}
		st,_ = e.acquire(b,i,&h.pins[0])
		if !testing.expect(t,st == .Ready) {return}
		v,err := e.view(&h.pins[0])
		if !testing.expectf(t,err.code == .None && v.display == expected[i] && v.plain == v.display,"section %d: %q",i,v.display) {return}
		spans := v.spans
		switch i {
		case 0:
			markers := [4]string{"9.","10.","•","•"}
			if !testing.expect(t,len(spans) == len(markers)) {return}
			for s,k in spans {
				testing.expect(t,s.role == .List_Marker && !s.bold && !s.link && v.display[s.from:s.to] == markers[k])
			}
		case 1:
			if !testing.expect(t,len(spans) == 3) {return}
			for s in spans[:2] {
				testing.expect(t,s.role == .Quote_Bar && v.display[s.from:s.to] == "│ ")
			}
			testing.expect(t,spans[2].role == .Rule && spans[2].to-spans[2].from == 96)
		case 2:
			if !testing.expect(t,len(v.blocks) == 3 && len(spans) == 3) {return}
			for b,k in v.blocks {
				testing.expect(t,b.pre && b.heading == 0 && (k == 0 || b.line > v.blocks[k-1].line))
			}
			for s in spans[:2] {testing.expect(t,s.role == .Preformatted)}
			last := spans[2]
			testing.expect(t,last.link && last.code && last.role == .Link && v.display[last.from:last.to] == "ab cd")
		}
		testing.expect(t,e.release(&h.pins[0]).code == .None)
	}
	fmt.println("Verified chapter blocks and semantic roles")
}
