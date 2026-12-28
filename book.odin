package epub

import "base:intrinsics"
import "base:runtime"
import "core:crypto/sha2"
import "core:strings"
import "core:unicode/utf8"
import "policy"

Error :: enum u8 {
	None, Invalid, Closed, Busy, Exhausted, IO, Stale_Record, Unsupported,
	Unsafe_Path, Corrupt, Markup, Invalid_Spine, Limit, Out_Of_Memory, Cancelled, Rich_Data,
}
Error_Phase :: enum u8 {
	None, API, File, Identity, Directory, Local_Header, Mimetype, Container, Package, Spine,
	Index, Nav, Ncx, Chapter, Decode, Asset, Cache, Rich, Visit, Persist,
}
Cause :: struct {
	code: Error,
	phase: Error_Phase,
	has_index: bool,
	index: u32,
}
Status :: enum u8 {Rejected, Done, Idle, Issued, Completed, Pending, Ready, Failed, Absent, Stale, Abandoned}
Target :: policy.Target
Options :: struct {
	index: ^Index_View,
	has_expected_hash: bool,
	expected_hash: [32]byte,
	lenient: bool,
}
Info :: struct {
	serial: u64,
	digest: [32]byte,
	filename, title, creator, language: string,
}
Toc_Row :: struct {
	index: u32,
	depth: u8,
	label, fragment: string,
	has_line: bool,
	line_index: u32,
}

// The Book's address is stable until destroy. An owner never moves or
// copies a live Book. All metadata views borrow its immutable snapshot.
Book :: struct {
	state: ^Owner,
}

@(private)
Owner :: struct {
	handle: ^Book,
	allocator: runtime.Allocator,
	info: Info,
	raw, filename, xml, labels: []byte,
	members: []Zip_Member,
	items: []Package_Item,
	rows: []Package_Row,
	positions: []Spine_Position,
	metadata: Package_Metadata,
	index: Package_Index,
	toc: []Navigation_Row,
	table: Navigation_Table,
	titles: []Chapter_Title,
	mapping: Row_Map,
	lines: []Line_Cell,
	control: Controller,
	imported, importing: bool,
	lenient: bool,
	// Owner-thread visit guards. A cover visit excludes mutation and other
	// visits. Raster visits only exclude a nested cover visit.
	covering: bool,
	rastering: u32,
	counters: Stats,
}

@(private)
next_book: u64

@(private)
book_id :: proc() -> u64 {
	for {
		prev := intrinsics.atomic_load_explicit(&next_book, .Relaxed)
		id, ok := policy.issue(prev, max(u64))
		if !ok {return 0}
		_, won := intrinsics.atomic_compare_exchange_strong_explicit(&next_book, prev, id, .Relaxed, .Relaxed)
		if won {return id}
	}
}

@(private)
owner :: proc(b: ^Book) -> ^Owner {
	if b == nil || b.state == nil || b.state.handle != b || b.state.importing {return nil}
	return b.state
}

@(private)
allocate :: proc(dst: ^[]$T, n: int, a: runtime.Allocator) -> bool {
	if n == 0 {return true}
	v, err := make([]T, n, a)
	if err != .None || len(v) != n || raw_data(v) == nil {
		delete(v, a)
		return false
	}
	dst^ = v
	return true
}

@(private)
free_owner :: proc(o: ^Owner) {
	a := o.allocator
	for cell in o.titles {delete(cell.final,a)}
	delete(o.titles,a)
	delete(o.mapping.first,a)
	delete(o.mapping.next,a)
	delete(o.lines,a)
	delete(o.labels, a)
	delete(o.toc, a)
	delete(o.positions, a)
	delete(o.rows, a)
	delete(o.items, a)
	delete(o.xml, a)
	delete(o.members, a)
	delete(o.filename, a)
	delete(o.raw, a)
	free(o, a)
}

@(private)
control_cause :: proc(err: Control_Error, phase: Error_Phase) -> Cause {
	switch err {
	case .None: return {}
	case .Markup: return {code=.Markup,phase=phase}
	case .Corrupt: return {code=.Corrupt,phase=phase}
	case .Invalid_Spine: return {code=.Invalid_Spine,phase=.Spine}
	case .Unsafe_Path: return {code=.Unsafe_Path,phase=phase}
	case .Limit: return {code=.Limit,phase=phase}
	case .Out_Of_Memory: return {code=.Out_Of_Memory,phase=phase}
	}
	return {code=.Invalid,phase=.API}
}

@(private)
init_index :: proc(o: ^Owner, imported: ^Index_View) -> Cause {
	if why := load_directory(o); why.code != .None {return why}
	if why := load_package(o); why.code != .None {return why}
	if !allocate(&o.positions,len(o.index.rows),o.allocator) {return {code=.Out_Of_Memory,phase=.Index}}
	positions, ordered := position_index(o.index.rows,o.positions)
	if !ordered {return {code=.Invalid_Spine,phase=.Index}}
	if imported != nil {return restore_index(o,imported)}
	return load_navigation(o,positions)
}

@(private)
load_directory :: proc(o: ^Owner) -> Cause {
	a := o.allocator
	end, ok := zip_end(o.raw)
	if !ok {return {code=.Corrupt,phase=.Directory}}
	if end.count > MAX_ZIP_MEMBERS || end.directory_size > MAX_ENTRY_BYTES {return {code=.Limit,phase=.Directory}}
	n := int(end.count)
	if !allocate(&o.members,n,a) {return {code=.Out_Of_Memory,phase=.Directory}}
	extents: []u64
	if !allocate(&extents,n,a) {return {code=.Out_Of_Memory,phase=.Directory}}
	defer delete(extents,a)
	_, valid := zip_directory(o.raw,o.members,extents)
	if !valid {return {code=.Corrupt,phase=.Directory}}
	return {}
}

@(private)
load_package :: proc(o: ^Owner) -> Cause {
	a := o.allocator
	members := o.members
	container, present := zip_lookup(members,"META-INF/container.xml")
	if !present {return {code=.Corrupt,phase=.Container}}
	// Both control entries are bounded. Retain only actual OPF bytes.
	if mime, found := zip_lookup(members,"mimetype"); found {
		if mime.entry.inflated != len("application/epub+zip") {return {code=.Corrupt,phase=.Mimetype}}
		data, err := zip_load(mime,len("application/epub+zip"),a)
		if err != .None {return control_cause(err,.Mimetype)}
		defer zip_release(&data)
		if string(data.bytes) != "application/epub+zip" {return {code=.Corrupt,phase=.Mimetype}}
	}
	buf: Reference_Buffer
	path := ""
	{
		data, err := zip_load(container,MAX_ENTRY_BYTES,a)
		if err != .None {return control_cause(err,.Container)}
		defer zip_release(&data)
		tmp: []byte
		if !allocate(&tmp,len(data.bytes),a) {return {code=.Out_Of_Memory,phase=.Container}}
		defer delete(tmp,a)
		selected, why := container_path(data.bytes,tmp,&buf)
		if why != .None {return control_cause(why,.Container)}
		path = selected
	}
	opf, found := zip_lookup(members,path)
	if !found || path == "mimetype" || opf == container {return {code=.Corrupt,phase=.Package}}
	{
		data, err := zip_load(opf,MAX_ENTRY_BYTES,a)
		if err != .None {return control_cause(err,.Package)}
		defer zip_release(&data)
		size := len(data.bytes)
		if !allocate(&o.xml,size,a) || !allocate(&o.items,min(MAX_MANIFEST_ITEMS,size/len("<item")),a) ||
		   !allocate(&o.rows,min(MAX_SPINE_ROWS,size/len("<itemref")),a) {return {code=.Out_Of_Memory,phase=.Package}}
		stem := filename_stem(o.info.filename)
		p, why := package_index(data.bytes,o.xml,path,stem,members,o.items,o.rows,&o.metadata)
		if why != .None {return control_cause(why,.Package)}
		o.index = p
		o.info.title, o.info.creator, o.info.language = p.title, p.creator, p.language
	}
	return {}
}

@(private)
load_navigation :: proc(o: ^Owner, positions: []Spine_Position) -> Cause {
	a := o.allocator
	p := &o.index
	limit := 0
	for entry in ([2]^Zip_Member{p.nav,p.ncx}) {
		if entry != nil && entry.entry.inflated <= MAX_ENTRY_BYTES {
			limit = max(limit,int(entry.entry.inflated))
		}
	}
	tmp: []byte
	if !allocate(&tmp,limit,a) {return {code=.Out_Of_Memory,phase=.Index}}
	defer delete(tmp,a)
	if !allocate(&o.toc,max(len(p.rows),min(MAX_TOC_ROWS,limit/4)),a) ||
	   !allocate(&o.labels,max(16*len(p.rows),limit),a) {return {code=.Out_Of_Memory,phase=.Index}}
	table, err := read_navigation(p, positions, tmp, {o.toc,o.labels}, a, &o.counters)
	if err != .None {return control_cause(err,.Index)}
	o.table = table
	if why := init_titles(o); why.code != .None {return why}
	return index_lines(o)
}

@(private)
valid_input :: proc(dst: ^Book, filename: string) -> Cause {
	if dst == nil || dst.state != nil || !supports_path(filename) || strings.contains(filename,"\x00") ||
	   !utf8.valid_string(filename) {return {code=.Invalid,phase=.API}}
	if len(filename) > MAX_FILENAME_BYTES {return {code=.Limit,phase=.File}}
	return {}
}

@(private)
reserve_snapshot :: proc(size: int, filename: string, a: runtime.Allocator) -> (^Owner,Cause) {
	if size > MAX_ARCHIVE_BYTES {return nil,{code=.Limit,phase=.File}}
	o, err := new(Owner,a)
	if err != .None || o == nil {return nil,{code=.Out_Of_Memory,phase=.File}}
	o.allocator = a
	if !allocate(&o.raw,size,a) || !allocate(&o.filename,len(filename),a) {
		free_owner(o)
		return nil,{code=.Out_Of_Memory,phase=.File}
	}
	copy(o.filename,filename)
	o.info.filename = string(o.filename)
	return o,{}
}

open_bytes :: proc(dst: ^Book, data: []byte, filename: string, options := Options{}, a := context.allocator) -> Cause {
	if err := valid_input(dst,filename); err.code != .None {return err}
	o, err := reserve_snapshot(len(data),filename,a)
	if err.code != .None {return err}
	defer if dst.state == nil {free_owner(o)}
	copy(o.raw,data)
	return publish_book(dst,o,options)
}

@(private)
publish_book :: proc(dst: ^Book, o: ^Owner, options: Options) -> Cause {
	hash: sha2.Context_256
	sha2.init_256(&hash)
	sha2.update(&hash,o.raw)
	sha2.final(&hash,o.info.digest[:])
	if options.has_expected_hash && options.expected_hash != o.info.digest {return {code=.Stale_Record,phase=.Identity}}
	o.lenient = options.lenient
	if why := init_index(o,options.index); why.code != .None {return why}
	o.info.serial = book_id()
	if o.info.serial == 0 {return {code=.Exhausted,phase=.Identity}}
	o.handle, dst.state = dst, o
	return {}
}

info :: proc(b: ^Book) -> Info {
	if o := owner(b); o != nil {return o.info}
	return {}
}

count :: proc(b: ^Book) -> u32 {
	if o := owner(b); o != nil {return u32(len(o.index.rows))}
	return 0
}

toc_count :: proc(b: ^Book) -> u32 {
	if o := owner(b); o != nil {return u32(len(o.table.rows))}
	return 0
}

toc_at :: proc(b: ^Book, row: u32) -> (Toc_Row, Cause) {
	if row >= toc_count(b) {return {}, {code=.Invalid,phase=.API}}
	r := b.state.table.rows[row]
	if b.state.table.source == .Spine {r.label,_ = title(b,r.index)}
	cell := b.state.lines[row]
	return {r.index,r.depth,r.label,r.fragment,cell.present,cell.line}, {}
}
