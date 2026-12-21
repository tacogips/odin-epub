package epub

import "core:slice"
import "core:strconv"
import "core:strings"

@(private)
Spine_Position :: struct {
	path: string,
	index: u32,
}

// Do not reorder the spine itself. A lower bound on path always selects
// the earliest occurrence, regardless of the current reading position.
@(private)
position_index :: proc(rows: []Package_Row, storage: []Spine_Position) -> ([]Spine_Position, bool) {
	if len(rows) > MAX_SPINE_ROWS || len(rows) > len(storage) {return nil, false}
	positions := storage[:len(rows)]
	for row, i in rows {
		positions[i] = {row.member.key, u32(i)}
	}
	slice.sort_by(positions, proc(a,b: Spine_Position) -> bool {
		return a.path < b.path || (a.path == b.path && a.index < b.index)
	})
	return positions, true
}

@(private)
first_occurrence :: proc(positions: []Spine_Position, path: string) -> (u32, bool) {
	lo, hi := 0, len(positions)
	for lo < hi {
		m := lo + (hi-lo)/2
		if positions[m].path < path {lo = m+1} else {hi = m}
	}
	if lo == len(positions) || positions[lo].path != path {return 0, false}
	return positions[lo].index, true
}

Navigation_Kind :: enum {Spine, Nav, Ncx}

@(private)
Navigation_Row :: struct {
	label, fragment: string,
	index, ordinal: u32,
	depth: u8,
}

@(private)
Navigation_Frame :: struct {
	level, capture: int,
	ordinal: u32,
	href: string,
	label: Package_Text,
}

@(private)
Navigation_Buffer :: struct {
	rows: []Navigation_Row,
	text: []byte,
}

@(private)
Navigation_Table :: struct {
	source: Navigation_Kind,
	rows: []Navigation_Row,
	used: int,
	nav_error, ncx_error: Control_Error,
}

@(private)
navigation_emit :: proc(table: ^Navigation_Table, storage: Navigation_Buffer, frame: ^Navigation_Frame,
                        depth: int, path: string, positions: []Spine_Position) -> Control_Error {
	label := strings.trim_space(string(frame.label.bytes[:frame.label.n]))
	if label == "" || frame.href == "" {return .None}
	buf: Reference_Buffer
	ref, ok := resolve_reference(&buf, path, frame.href, .Navigation)
	if !ok {return .None}
	index, found := first_occurrence(positions, ref.name)
	if !found {return .None}
	n := len(table.rows)
	if n >= min(len(storage.rows),MAX_TOC_ROWS) {return .Limit}
	mid := table.used + len(label)
	end := mid + len(ref.fragment)
	if end > min(len(storage.text),MAX_TOC_TEXT_BYTES) {return .Limit}
	copy(storage.text[table.used:mid], label)
	copy(storage.text[mid:end], ref.fragment)
	storage.rows[n] = {
		label = string(storage.text[table.used:mid]), fragment = string(storage.text[mid:end]),
		index = index, ordinal = frame.ordinal, depth = u8(depth),
	}
	table.rows, table.used = storage.rows[:n+1], end
	return .None
}

@(private)
nav_target :: proc(x: ^Control_XML, f: ^Navigation_Frame, name: string) {
	if name != "a" || f.href != "" {return}
	f.href = control_attr(x,"href")
	if f.href != "" {f.capture = x.depth}
}

@(private)
ncx_target :: proc(x: ^Control_XML, f: ^Navigation_Frame, name, parent: string) {
	if name == "text" && parent == "navLabel" && x.depth == f.level+2 && f.label.n == 0 {
		f.capture = x.depth
	}
	if name == "content" && x.depth == f.level+1 && f.href == "" {
		f.href = control_attr(x,"src")
	}
}

// Frames close in postorder. Sort accepted rows by their opening event to
// preserve preorder even when an invalid parent has a valid child.
@(private)
navigation_parse :: proc(kind: Navigation_Kind, path: string, data, scratch: []byte,
                         positions: []Spine_Position, storage: Navigation_Buffer) -> (Navigation_Table, Control_Error) {
	x: Control_XML
	if err := control_init(&x, data, scratch); err != .None {return {}, err}
	table := Navigation_Table{source = kind}
	frames: [TOC_LEVELS]Navigation_Frame
	scope, nesting := 0, 0
	point := "li" if kind == .Nav else "navPoint"
	for {
		event, err := control_next(&x)
		if err != .None {return {}, err}
		if event == .Done {break}
		if event == .Enter {
			name := control_local(x.stack[x.depth-1])
			if scope == 0 {
				if kind == .Ncx && name == "navMap" {
					scope = x.depth
				} else if kind == .Nav && name == "nav" {
					for attr in x.attrs[:x.nattrs] {
						if control_local(attr.key) == "type" && contains_token(attr.value, "toc") {
							scope = x.depth
							break
						}
					}
				}
				continue
			}
			parent := control_local(x.stack[x.depth-2])
			if name == point && (kind == .Ncx || parent == "ol") {
				if nesting < len(frames) {
					f := &frames[nesting]
					f.level, f.capture, f.ordinal, f.href, f.label.n = x.depth, 0, u32(x.events), "", 0
				}
				nesting += 1
				continue
			}
			if nesting == 0 || nesting > len(frames) {continue}
			f := &frames[nesting-1]
			if kind == .Nav {
				nav_target(&x,f,name)
			} else if kind == .Ncx {
				ncx_target(&x,f,name,parent)
			}
		} else if event == .Text && nesting > 0 && nesting <= len(frames) {
			f := &frames[nesting-1]
			if f.capture != 0 {
				if len(x.text) > len(f.label.bytes)-f.label.n {return {}, .Limit}
				f.label.n += copy(f.label.bytes[f.label.n:], x.text)
			}
		} else if event == .Exit && scope > 0 {
			if x.depth < scope {
				scope = 0
				continue
			}
			if nesting == 0 {continue}
			if nesting > len(frames) {
				if control_local(x.stack[x.depth]) == point &&
				   (kind == .Ncx || control_local(x.stack[x.depth-1]) == "ol") {nesting -= 1}
				continue
			}
			f := &frames[nesting-1]
			if x.depth < f.capture {f.capture = 0}
			if x.depth < f.level {
				nesting -= 1
				if status := navigation_emit(&table, storage, f, nesting, path, positions); status != .None {
					return {}, status
				}
			}
		}
	}
	if len(table.rows) == 0 {return {}, .Invalid_Spine}
	slice.sort_by(table.rows, proc(a,b: Navigation_Row) -> bool {return a.ordinal < b.ordinal})
	return table, .None
}

// Cold opens only. All retained labels and fragments live in storage,
// independent of the decompressed document and parser scratch.
@(private)
read_navigation :: proc(p: ^Package_Index, positions: []Spine_Position, scratch: []byte,
                        storage: Navigation_Buffer, allocator := context.allocator, counters: ^Stats = nil) -> (Navigation_Table, Control_Error) {
	fallback: Navigation_Table
	for candidate, i in ([2]^Zip_Member{p.nav, p.ncx}) {
		if candidate == nil {continue}
		kind: Navigation_Kind = .Nav if i == 0 else .Ncx
		if counters != nil {
			if i == 0 {counters.nav_reads += 1} else {counters.ncx_reads += 1}
		}
		data, err := zip_load(candidate, u64(len(scratch)), allocator)
		if err == .Out_Of_Memory {return {}, err}
		if err == .None {
			defer zip_release(&data)
			result, status := navigation_parse(kind, candidate.key, data.bytes, scratch, positions, storage)
			if status == .None {
				result.nav_error = fallback.nav_error
				return result, .None
			}
			err = status
		}
		if i == 0 {fallback.nav_error = err} else {fallback.ncx_error = err}
	}
	if len(p.rows) > len(storage.rows) {return {}, .Limit}
	for i in 0 ..< len(p.rows) {
		digits: [20]byte
		number, ok := strconv.write_int(digits[:], i64(i+1), 10)
		if !ok {return {}, .Limit}
		start := fallback.used
		end := start + len("Chapter ") + len(number)
		if end > len(storage.text) {return {}, .Limit}
		n := copy(storage.text[start:], "Chapter ")
		copy(storage.text[start+n:], number)
		storage.rows[i] = {index = u32(i), label = string(storage.text[start:end])}
		fallback.used = end
	}
	fallback.rows = storage.rows[:len(p.rows)]
	return fallback, .None
}
