package epub

// Text-only imports keep one diagnostic per visible image, including
// repeated references. Source strings are untrusted, never host paths.
Image_Issue :: struct {
	source: string,
	from,to: uint, // half-open fallback byte range in the immutable chapter
	line: u32,
	reason: enum u8 {Disabled, Missing_Source},
}

@(private)
image_text :: proc(w: ^Body, j: ^Job, f: Flow, x: ^Control_XML, svg: bool) -> Cause {
	s := w.s
	if !body_room(w,&s.images,s.nimages,1,MAX_CHAPTER_IMAGES) {return {code=w.err,phase=.Asset}}
	src := control_attr(x,"src")
	if svg {
		src = control_attr(x,"href")
		if src == "" {src = control_attr(x,"xlink:href")}
	}
	if len(src) > MAX_REFERENCE_BYTES {return {code=.Limit,phase=.Asset}}
	alt := control_attr(x,"alt")
	if alt == "" {alt = control_attr(x,"title")}
	label := f
	label.style.italic = true
	label.style.role = .Image_Fallback
	body_text(w,j,label,"[Image:")
	if w.err != .None {return {code=w.err,phase=.Asset}}
	s.images[s.nimages] = {from=uint(w.n-len("[Image:")),source=src,line=s.last_line,reason=.Disabled if src != "" else .Missing_Source}
	s.nimages += 1
	body_text(w,j,label," ")
	body_text(w,j,label,alt)
	body_text(w,j,label,"]")
	s.images[s.nimages-1].to = uint(w.n)
	return {}
}
