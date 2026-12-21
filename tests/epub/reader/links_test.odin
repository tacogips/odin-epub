#+test
#+build darwin
package reader

import e "../../.."
import "core:fmt"
import "core:testing"

@(test)
chapter_links :: proc(t: ^testing.T) {
	h: Harness
	defer testing.expect(t,drain(&h))
	b,j,p := &h.b,&h.j,&h.pins[0]
	if !testing.expect(t,e.open_file(b,fmt.tprintf("%s/links.epub",ROOT)).code == .None && e.count(b) == 3) {return}
	st,_ := e.request(b,2)
	if !testing.expect(t,st == .Pending) {return}
	st,_ = e.begin(b,j)
	if !testing.expect(t,st == .Issued) {return}
	st,_ = e.run(j)
	if !testing.expect(t,st == .Completed) {return}
	st,_ = e.finish(b,j)
	if !testing.expect(t,st == .Ready) {return}
	st,_ = e.acquire(b,2,p)
	if !testing.expect(t,st == .Ready) {return}
	v,why := e.view(p)
	if !testing.expectf(t,why.code == .None && v.index == 2 && v.title == "題" && len(v.links) == 6,
	                    "links %v",v.links) {return}
	text := [6]string{"今","初","別章","外","上","無"}
	for link,i in v.links {
		testing.expect(t,v.display[link.from:link.to] == text[i] && link.active == (i < 3))
	}
	testing.expect(t,v.links[0].index == 2 && v.links[0].fragment == "現在" && v.links[1].index == 0)
	testing.expect(t,v.links[2].index == 1 && v.links[2].fragment == "次" && v.links[2].href == "./ch1.xhtml?x=1#%E6%AC%A1")
	spans := v.spans
	if !testing.expect(t,len(spans) == 8) {return}
	testing.expect(t,spans[1].to == v.links[0].to && spans[2].from == v.links[1].from)
	gen := e.inspect(b).generation
	for i in u32(3)..<7 {
		st,_ = e.request_link(p,i)
		testing.expect(t,st == .Rejected && e.inspect(b).generation == gen)
	}
	st,_ = e.request_link(p,0)
	if !testing.expect(t,st == .Ready) {return}
	jump,ready,_ := e.take_jump(b)
	testing.expect(t,ready == .Ready && jump.index == 2 && jump.has_line && jump.line_index == 2)
	st,_ = e.request_link(p,2)
	if !testing.expect(t,st == .Pending) {return}
	if !testing.expect(t,e.release(p).code == .None) {return}
	st,_ = e.request_link(p,0)
	testing.expect(t,st == .Rejected)
	st,_ = e.begin(b,j)
	if !testing.expect(t,st == .Issued && j.ticket.index == 1) {return}
	st,_ = e.run(j)
	if !testing.expect(t,st == .Completed) {return}
	st,_ = e.finish(b,j)
	if !testing.expect(t,st == .Ready) {return}
	jump,ready,_ = e.take_jump(b)
	testing.expect(t,ready == .Ready && jump.index == 1 && jump.has_line && jump.line_index == 2)
	for i in u32(0)..<4 {
		row,err := e.toc_at(b,i)
		testing.expectf(t,err.code == .None && row.index == 1 && row.has_line == (i != 2) &&
		                row.line_index == (2 if i == 1 || i == 3 else 0),"row %d: %v",i,row)
	}
	st,_ = e.request_toc(b,2)
	if !testing.expect(t,st == .Ready) {return}
	jump,ready,_ = e.take_jump(b)
	testing.expect(t,ready == .Ready && jump.index == 1 && !jump.has_line)
	fmt.println("Verified leased EPUB links")
}
