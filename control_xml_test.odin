#+test
package epub

import "core:testing"
import "core:strings"

@(test)
control_container :: proc(t: ^testing.T) {
	scratch: [8192]byte
	buf: Reference_Buffer
	xml := "\xef\xbb\xbf" + `<?xml version="1.0"?>
<!DOCTYPE container PUBLIC 'inert>only' 'file:///unused'>
<c:container xmlns:c="urn:container">
<!-- <rootfile full-path="decoy"/> -->
<c:rootfiles>
<rootfile media-type="text/plain" full-path="skip"/>
<c:rootfile full-path="OPS/%E6%9C%AC&amp;A.opf" media-type='application/oebps-package+xml'/>
<rootfile full-path="later.opf"/>
</c:rootfiles></c:container>`
	path, err := container_path(transmute([]byte)xml, scratch[:], &buf)
	testing.expect(t, err == .None && path == "OPS/本&A.opf")
	for n in 0 ..< len(xml) {
		partial, rejected := container_path((transmute([]byte)xml)[:n], scratch[:], &buf)
		testing.expect(t, partial == "" && rejected != .None)
	}
	for bad in ([?]string{
		"", "<container/>", "<container>\x00</container>", "<container>\xff</container>",
		"<container><rootfile full-path='book'/></container><b/>",
		"<container><rootfile full-path='book'/></container>tail",
		"<container><rootfile full-path='book'/></c:container>",
		"<container><rootfile full-path='book'/><!ENTITY x 'y'></container>",
		"<!DOCTYPE container [<!ENTITY boom 'bad'>]><container><rootfile full-path='a'/></container>",
		"<container><rootfile full-path='a'full-path='b'/></container>",
		"<container><rootfile full-path='a' full-path='b'/></container>",
		"<container><rootfile full-path=abc/></container>",
		"<container><rootfile full-path='%2e%2e/x'/></container>",
		"<container><rootfile full-path='https://host/book'/></container>",
		"<container><x><rootfile full-path='a'/></x></container>",
	}) {
		got, rejected := container_path(transmute([]byte)bad, scratch[:], &buf)
		testing.expectf(t, got == "" && rejected != .None, "accepted %s", bad)
	}
}

@(test)
control_entity_scalars :: proc(t: ^testing.T) {
	data := transmute([]byte)strings.clone("&amp;lt;&lt;&apos;&gt;&quot;&#x672c;&#26412;&alpha;&ne;&rarr;&#0;&#xD800;&#x110000;&unknown;&#999999999999999;")
	defer delete(data)
	testing.expect_value(t, xml_decode(data), `&lt;<'>"本本α≠→&#0;&#xD800;&#x110000;&unknown;&#999999999999999;`)
}

@(test)
control_limits :: proc(t: ^testing.T) {
	x: Control_XML
	raw: [4096]byte
	n := 0
	for _ in 0 ..< 97 {n += copy(raw[n:], "<x>")}
	x.data = raw[:n]
	for _ in 0 ..< 96 {
		event, err := control_next(&x)
		testing.expect(t, event == .Enter && err == .None)
	}
	_, deep := control_next(&x)
	testing.expect_value(t, deep, .Limit)
	x = {data = raw[:n], events = 2_000_000}
	_, many := control_next(&x)
	testing.expect_value(t, many, .Limit)
}
