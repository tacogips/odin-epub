#+test
#+build darwin
package reader

import e "../../.."
import "core:fmt"
import "core:testing"

@(test)
image_occurrences :: proc(t: ^testing.T) {
	h: Harness
	defer testing.expect(t,drain(&h))
	b,j := &h.b,&h.j
	if !testing.expect(t,e.open_file(b,fmt.tprintf("%s/images.epub",ROOT)).code == .None) {return}
	s: e.Summary
	defer e.summary_destroy(&s)
	why := e.import_all(b,&s)
	testing.expectf(t,s == {} && why.code == .Limit && why.phase == .Asset && why.has_index && why.index == 4,
	                "import %v",why)
	text := [3]string{"題[Image: 図 & 写真]名","前[Image: 遠隔]後","[Image: 深][Image: ]"}
	counts := [4]int{1,1,2,512}
	for i in u32(0)..<5 {
		st,_ := e.request(b,i)
		if !testing.expect(t,st == .Pending) {return}
		st,_ = e.begin(b,j)
		if !testing.expect(t,st == .Issued) {return}
		st,_ = e.run(j)
		if !testing.expect(t,st == .Completed) {return}
		st,why = e.finish(b,j)
		if i == 4 {
			testing.expect(t,st == .Failed && why.code == .Limit && why.phase == .Asset)
			continue
		}
		if !testing.expectf(t,st == .Ready,"chapter %d: %v",i,why) {return}
		st,_ = e.acquire(b,i,&h.pins[0])
		if !testing.expect(t,st == .Ready) {return}
		v,err := e.view(&h.pins[0])
		if !testing.expect(t,err.code == .None && len(v.images) == counts[i] && v.display == v.plain) {return}
		if i < 3 {testing.expectf(t,v.display == text[i],"chapter %d: %q",i,v.display)}
		switch i {
		case 0:
			spans := v.spans
			if !testing.expect(t,len(spans) == 3 && v.title == "題名") {return}
			testing.expect(t,spans[1].italic && spans[1].role == .Image_Fallback)
		case 1:
			testing.expect(t,len(v.links) == 1 && v.links[0].to == uint(len(v.display)) && v.links[0].active)
		case 2:
			testing.expect(t,v.images[0].source == "a.png" && v.images[1].reason == .Missing_Source)
		case 3:
			testing.expect(t,len(v.display) == 512*len("[Image: A]"))
		}
		testing.expect(t,e.release(&h.pins[0]).code == .None)
	}
	fmt.println("Verified image fallback and occurrence ceiling")
}
