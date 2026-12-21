package epub

import "core:slice"
import "core:strings"
import "policy"

// A provisional index borrows IDs from XML scratch and member pointers from
// the validated ZIP directory. Only the latter survive the indexing phase.
@(private)
Package_Item :: struct {
	id, media: string,
	member: ^Zip_Member,
	unsafe: bool,
	// Manifest position and cover tier. Rank 0 is not a cover candidate.
	ordinal: u32,
	rank: u8,
}

@(private)
Package_Row :: struct {
	idref: string,
	member: ^Zip_Member,
	linear: bool,
}

@(private)
Package_Index :: struct {
	title, creator, language: string,
	nav, ncx: ^Zip_Member,
	items: []Package_Item,
	rows: []Package_Row,
	reserved: u64,
}

@(private)
Package_Text :: struct {
	bytes: [MAX_TEXT_FIELD_BYTES]byte,
	n: int,
}

@(private)
Package_Metadata :: struct {
	title, creator, language: Package_Text,
}

@(private)
contains_token :: proc(s, token: string) -> bool {
	for i := 0; i < len(s); {
		if control_space(s[i]) {i += 1; continue}
		start := i
		for i < len(s) && !control_space(s[i]) {i += 1}
		if s[start:i] == token {return true}
	}
	return false
}

// Cover comparisons fold ASCII case only. Names, IDs and paths stay exact.
@(private)
ascii_equal :: proc(a, b: string) -> bool {
	if len(a) != len(b) {return false}
	for i in 0 ..< len(a) {
		if ascii_lower(a[i]) != ascii_lower(b[i]) {return false}
	}
	return true
}

@(private)
contains_token_fold :: proc(s, token: string) -> bool {
	for i := 0; i < len(s); {
		if control_space(s[i]) {i += 1; continue}
		start := i
		for i < len(s) && !control_space(s[i]) {i += 1}
		if ascii_equal(s[start:i], token) {return true}
	}
	return false
}

// A trimmed image media type has a nonempty subtype.
@(private)
image_media :: proc(media: string) -> bool {
	return len(media) > len("image/") && ascii_equal(media[:len("image/")], "image/")
}

@(private)
package_find :: proc(items: []Package_Item, id: string) -> ^Package_Item {
	lo, hi := 0, len(items)
	for lo < hi {
		mid := lo + (hi-lo)/2
		if items[mid].id < id {lo = mid+1} else {hi = mid}
	}
	if lo == len(items) || items[lo].id != id {return nil}
	return &items[lo]
}

@(private)
package_item :: proc(x: ^Control_XML, opf: string, members: []Zip_Member) -> (Package_Item, Control_Error) {
	id := strings.trim_space(control_attr(x, "id"))
	href := control_attr(x, "href")
	if id == "" {return {}, .Invalid_Spine}
	if len(id) > MAX_REFERENCE_BYTES || len(href) > MAX_REFERENCE_BYTES {return {}, .Limit}
	item := Package_Item{id = id, media = strings.trim_space(control_attr(x, "media-type"))}
	buf: Reference_Buffer
	ref, valid := resolve_reference(&buf, opf, href, .Manifest)
	if valid {
		item.member, _ = zip_lookup(members, ref.name)
	} else {
		item.unsafe = true
	}
	return item, .None
}

@(private)
package_index :: proc(data, scratch: []byte, opf, fallback: string, members: []Zip_Member,
                      items: []Package_Item, rows: []Package_Row, metadata: ^Package_Metadata) ->
                      (Package_Index, Control_Error) {
	x: Control_XML
	if err := control_init(&x, data, scratch); err != .None {return {}, err}
	metadata^ = {}
	p: Package_Index
	field: ^Package_Text
	value: ^string
	manifest, spine, nav_seen, ncx_seen := false, false, false, false
	toc, legacy := "", ""
	legacy_seen := false
	ni, nr := 0, 0
	for {
		event, err := control_next(&x)
		if err != .None {return {}, err}
		if event == .Done {break}
		if event == .Text && field != nil {
			if len(x.text) > len(field.bytes)-field.n {return {}, .Limit}
			field.n += copy(field.bytes[field.n:], x.text)
		}
		if event == .Exit && x.depth == 2 && field != nil {
			value^ = strings.trim_space(string(field.bytes[:field.n]))
			field, value = nil, nil
		}
		if event != .Enter {continue}
		name := control_local(x.stack[x.depth-1])
		switch x.depth {
		case 1:
			if name != "package" {return {}, .Markup}
		case 2:
			if name == "manifest" {
				if manifest {return {}, .Markup}
				manifest = true
			} else if name == "spine" {
				if spine {return {}, .Markup}
				spine = true
				toc = strings.trim_space(control_attr(&x, "toc"))
				if len(toc) > MAX_REFERENCE_BYTES {return {}, .Limit}
			}
		case 3:
			parent := control_local(x.stack[1])
			if parent == "metadata" {
				switch name {
				case "title": if p.title == "" {field, value = &metadata.title, &p.title}
				case "creator": if p.creator == "" {field, value = &metadata.creator, &p.creator}
				case "language": if p.language == "" {field, value = &metadata.language, &p.language}
				case "meta":
					// Only the first nonempty legacy cover hint counts.
					content := strings.trim_space(control_attr(&x, "content"))
					if !legacy_seen && content != "" &&
					   ascii_equal(strings.trim_space(control_attr(&x, "name")), "cover") {
						legacy, legacy_seen = content, true
					}
				}
				if field != nil {field.n = 0}
			} else if parent == "manifest" && name == "item" {
				if ni >= min(len(items), MAX_MANIFEST_ITEMS) {return {}, .Limit}
				item, fail := package_item(&x, opf, members)
				if fail != .None {return {}, fail}
				item.ordinal = u32(ni)
				item.rank = policy.cover_rank(false, contains_token_fold(control_attr(&x, "properties"), "cover-image"),
				                              image_media(item.media))
				items[ni] = item
				ni += 1
				if !nav_seen && contains_token(control_attr(&x, "properties"), "nav") {
					p.nav, nav_seen = item.member, true
				}
				if !ncx_seen && item.media == "application/x-dtbncx+xml" {
					p.ncx, ncx_seen = item.member, true
				}
			} else if parent == "spine" && name == "itemref" {
				if nr >= min(len(rows), MAX_SPINE_ROWS) {return {}, .Limit}
				id := strings.trim_space(control_attr(&x, "idref"))
				if len(id) > MAX_REFERENCE_BYTES {return {}, .Limit}
				rows[nr] = {idref = id, linear = control_attr(&x, "linear") != "no"}
				nr += 1
			}
		}
	}
	if ni == 0 || nr == 0 {return {}, .Invalid_Spine}
	p.items, p.rows = items[:ni], rows[:nr]
	slice.sort_by(p.items, proc(a,b: Package_Item) -> bool {return a.id < b.id})
	for i in 1 ..< ni {
		if items[i].id == items[i-1].id {return {}, .Invalid_Spine}
	}
	// A missing legacy target never promotes another candidate.
	if legacy_seen {
		if target := package_find(p.items, legacy); target != nil {
			target.rank = policy.cover_rank(true, false, false)
		}
	}
	if entry := package_find(p.items, toc); entry != nil && entry.member != nil {p.ncx = entry.member}
	for &row in p.rows {
		item := package_find(p.items, row.idref)
		if item == nil {return {}, .Invalid_Spine}
		if item.unsafe {return {}, .Unsafe_Path}
		if item.member == nil || (item.media != "" && item.media != "application/xhtml+xml" && item.media != "text/html") {
			return {}, .Invalid_Spine
		}
		path := item.member.key
		if path == opf || path == "mimetype" || path == "META-INF/container.xml" {return {}, .Invalid_Spine}
		amount, ok := policy.charge(p.reserved, u64(item.member.entry.inflated), MAX_SPINE_BYTES)
		if !ok {return {}, .Limit}
		p.reserved, row.member = amount, item.member
	}
	if p.title == "" {
		if len(fallback) > MAX_TEXT_FIELD_BYTES {return {}, .Limit}
		p.title = fallback
	}
	return p, .None
}
