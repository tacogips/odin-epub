#+test
package epub

import "core:testing"
import "core:mem"

@(test)
relative_archive_references :: proc(t: ^testing.T) {
	base :: "OEBPS/text/a.xhtml"
	buf: Reference_Buffer
	for tc in ([][]string{
		{"../images/./f%20g.png", "OEBPS/images/f g.png", ""},
		{"x/../b.png", "OEBPS/text/b.png", ""},
		{"  #s%C3%A9 ", base, "sé"},
		{"?ignored#%E7%AB%A0", base, "章"},
		{"%2e%2e%2f%2e%2e/x", "x", ""},
		{"a%3Fb%23c?x=y#%23x?ok", "OEBPS/text/a?b#c", "#x?ok"},
		{"%252e%252e/one", "OEBPS/text/%2e%2e/one", ""},
		{"%zz%4%é%+1%%41", "OEBPS/text/%zz%4%é%+1%A", ""},
		{"../日本語.xhtml#はじめ", "OEBPS/日本語.xhtml", "はじめ"},
	}) {
		ref, ok := resolve_reference(&buf, base, tc[0], .Link)
		testing.expectf(t, ok && ref.name == tc[1] && ref.fragment == tc[2] &&
		               ref.has_fragment == (tc[2] != ""), "unexpected reference for %s", tc[0])
	}
	for href in ([?]string{"", "?x", "../../../x", "/x", "//host/x", "a\\b", "%2Fetc", "http://h/x",
	                       "data:image/png,x", "%00", "a%5Cb", "h%74tp%3a//x", "%FF", "a#%FF",
	                       "x/%2E%2E/%2E%2E/%2E%2E/%2E%2E/path", "x//y", "x/", "..", "a/."}) {
		r, ok := resolve_reference(&buf, base, href, .Link)
		testing.expectf(t, !ok && r == Reference{}, "invalid reference accepted: %s", href)
	}
}

@(test)
reference_roles_and_storage :: proc(t: ^testing.T) {
	buf: Reference_Buffer
	for role in ([?]Reference_Use{.Rootfile,.Manifest,.Image,.Navigation,.Link}) {
		ref, ok := resolve_reference(&buf, "a.xhtml", "#id", role)
		testing.expect(t, ok == (role == .Navigation || role == .Link))
		if ok {testing.expect(t, ref.name == "a.xhtml" && ref.fragment == "id")}
	}
	root, found := resolve_reference(&buf, "META-INF/container.xml", "OPS/book.opf", .Rootfile)
	testing.expect(t, found && root.name == "OPS/book.opf")
	ref, ok := resolve_reference(&buf, "A%20B/book.opf", "cover.png", .Image)
	testing.expect(t, ok && ref.name == "A%20B/cover.png")
	long: [2049]u8
	for &b in long {b = 'a'}
	{
		context.allocator = mem.panic_allocator()
		context.temp_allocator = mem.panic_allocator()
		_, exact := resolve_reference(&buf, "x", string(long[:2048]), .Manifest)
		_, big := resolve_reference(&buf, "x", string(long[:]), .Manifest)
		_, joined := resolve_reference(&buf, "x/y", string(long[:2047]), .Image)
		testing.expect(t, exact && !big && !joined)
	}
}
