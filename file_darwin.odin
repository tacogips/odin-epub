#+build darwin
package epub

import p "core:sys/posix"

@(private)
unchanged :: proc(a,b: p.stat_t) -> bool {
	return a.st_dev == b.st_dev && a.st_ino == b.st_ino && a.st_mode == b.st_mode &&
	       a.st_size == b.st_size && a.st_mtim == b.st_mtim && a.st_ctim == b.st_ctim
}

// Only for an explicitly selected file. Managed books use verified bytes.
// Read into the final immutable allocation, with no second archive copy.
open_file :: proc(dst: ^Book, path: string, options := Options{}, a := context.allocator) -> Cause {
	if err := valid_input(dst,path); err.code != .None {return err}
	name: [MAX_FILENAME_BYTES + 1]byte
	copy(name[:],path)
	z := cstring(&name[0])
	io := Cause{code=.IO,phase=.File}
	fd := p.open(z,{.NOFOLLOW,.CLOEXEC,.NONBLOCK})
	if fd < 0 {return io}
	defer if fd >= 0 {p.close(fd)}
	before, after: p.stat_t
	if p.fstat(fd,&before) != .OK || !p.S_ISREG(before.st_mode) || before.st_size < 0 {return io}
	if before.st_size > MAX_ARCHIVE_BYTES {return {code=.Limit,phase=.File}}
	o, err := reserve_snapshot(int(before.st_size),path,a)
	if err.code != .None {return err}
	defer if dst.state == nil {free_owner(o)}
	for at := 0; at < len(o.raw); {
		tail := o.raw[at:]
		n := p.read(fd,raw_data(tail),uint(len(tail)))
		if n < 0 && p.errno() == .EINTR {continue}
		if n <= 0 {return io}
		at += int(n)
	}
	extra: byte
	for {
		n := p.read(fd,&extra,1)
		if n < 0 && p.errno() == .EINTR {continue}
		if n != 0 {return io}
		break
	}
	if p.fstat(fd,&after) != .OK || !unchanged(before,after) ||
	   p.lstat(z,&after) != .OK || !unchanged(before,after) {return io}
	rc := p.close(fd)
	fd = -1
	if rc != .OK {return io}
	return publish_book(dst,o,options)
}
