package epub

@(private)
Flow :: struct {
	hidden, block, pre: bool,
	level, quotes, link: int,
	style: Text_Span,
	heading: u8,
}

@(private)
enter_flow :: proc(parent: Flow, name: string) -> Flow {
	f := parent
	f.block = false
	switch name {
	case "head","title","script","style","rt","rp": f.hidden = true
	case "p","div","section","article","li","tr","hr": f.block = true
	case "ol","ul":
		f.block = true
		f.level += 1
	case "blockquote":
		f.block = true
		f.quotes += 1
	case "pre":
		f.block,f.pre = true,true
		f.style.role = .Preformatted
	case "h1","h2","h3","h4","h5","h6":
		f.block = true
		f.heading = name[1]-'0'
		f.style.bold = true
		f.style.role = .Heading_Major if f.heading <= 2 else .Heading_Minor
	case "b","strong": f.style.bold = true
	case "i","em": f.style.italic = true
	case "s","del": f.style.strike = true
	case "code":
		f.style.code = true
		f.style.role = .Code
	}
	if f.style.link {f.style.role = .Link}
	return f
}

// Forward-only chapter pass. Stage all output privately, then publish
// UTF-8 byte ranges and display line numbers in one install operation.
@(private)
convert :: proc(j: ^Job, data: []byte) -> Cause {
	// lifetime: the current Job owns this section until consumption.
	s := j.result
	oom := Cause{code=.Out_Of_Memory,phase=.Decode}
	limit := Cause{code=.Limit,phase=.Decode}
	if cancelled(j) {return {code=.Cancelled,phase=.Decode}}
	size, valid := len(data), true
	if j.lenient {
		size, valid = repair_utf8(nil,data)
		if size > MAX_ENTRY_BYTES {return limit}
	}
	if !allocate(&s.markup,size,s.a) {return oom}
	raw := data
	if !valid {
		repair_utf8(s.markup,data)
		// lifetime: raw borrows the Section's markup for in-place normalization.
		raw = s.markup
	}
	x: Control_XML
	cursor: Chapter_Cursor
	if err := control_init(&x,raw,s.markup); err != .None {return control_cause(err,.Decode)}
	x.lenient = j.lenient
	w := Body{s=s}
	defer {
		delete(w.spans,s.a)
		delete(w.blocks,s.a)
	}
	stack: [MAX_XML_DEPTH + 1]Flow
	heading, head: Title_Text
	heading_depth, title_depth := 0,0
	for {
		if w.err != .None {return {code=w.err,phase=.Rich if w.err == .Limit else .Decode}}
		if cancelled(j) {return {code=.Cancelled,phase=.Decode}}
		event, err := chapter_next(&x,&cursor)
		if err != .None {return control_cause(err,.Decode)}
		if event == .Done {break}
		switch event {
		case .Done:
		case .Enter:
			name := control_local(x.stack[x.depth-1])
			f := enter_flow(stack[x.depth-1],name)
			if name == "a" && !f.hidden {
				if href := control_attr(&x,"href"); href != "" {
					f.link = open_link(&w,j,href)
					f.style.link = true
					f.style.role = .Link
				}
			}
			stack[x.depth] = f
			if name == "title" && x.depth > 1 && control_local(x.stack[x.depth-2]) == "head" &&
			   head.value.n == 0 && title_depth == 0 {title_depth = x.depth}
			if f.hidden {continue}
			if f.heading > 0 && heading.value.n == 0 && heading_depth == 0 {heading_depth = x.depth}
			if name == "br" && heading_depth != 0 {heading.space = heading.value.n > 0}
			if f.block && w.n > 0 && !(name == "li" && f.level > 0) {
				parent := stack[x.depth-1].level
				w.breaks = 1 if parent > 0 && w.lists[parent-1].item else 2
			}
			if name == "pre" {w.pre_start,w.pre_lf = true,false}
			body_list(&w,f,name,&x)
			if w.err != .None {return {code=w.err,phase=.Decode}}
			if name == "br" {w.breaks += 1}
			id := control_attr(&x,"id")
			if id != "" {
				if len(id) > MAX_REFERENCE_BYTES {return limit}
				if !body_room(&w,&s.marks,s.nmarks,1,MAX_CHAPTER_ITEMS) {return {code=w.err,phase=.Decode}}
				s.marks[s.nmarks] = {id,s.last_line}
				s.nmarks += 1
			}
			if name == "img" || name == "image" {
				if why := image_text(&w,j,f,&x,name == "image"); why.code != .None {return why}
			}
			if name == "hr" {
				body_line(&w,f)
				body_write(&w,"────────────────────────────────",{role=.Rule})
			}
		case .Exit:
			if title_depth == x.depth+1 {title_depth = 0}
			if heading_depth == x.depth+1 {heading_depth = 0}
			f := stack[x.depth+1]
			if f.pre && !stack[x.depth].pre {w.pre_lf = false}
			if f.block && !f.hidden && w.n > 0 {
				w.breaks = 1 if stack[x.depth].level > 0 else 2
			}
		case .Image, .SVG_Image:
			f := stack[x.depth]
			if f.hidden {continue}
			if why := image_text(&w,j,f,&x,event == .SVG_Image); why.code != .None {return why}
		case .Line_Break:
			if stack[x.depth].hidden {continue}
			w.breaks += 1
			if heading_depth != 0 {heading.space = heading.value.n > 0}
		case .Text:
			f := stack[x.depth]
			if title_depth > 0 && title_depth == x.depth && !title_append(&head,x.text) {return limit}
			if f.hidden {continue}
			if heading_depth != 0 && !title_append(&heading,x.text) {return limit}
			body_text(&w,j,f,x.text)
		}
	}
	if cause := stage_lines(j); cause.code != .None {return cause}
	if cause := stage_title(j,&heading,&head); cause.code != .None {return cause}
	s.text = string(s.bytes[:w.n])
	if cancelled(j) {return {code=.Cancelled,phase=.Rich}}
	if !semantic_valid(s.text,w.spans[:w.ns],w.blocks[:w.nb]) {return {code=.Rich_Data,phase=.Rich}}
	// Transfer ownership to the private section; the deferred deletes see nil.
	s.spans,s.nspans,w.spans = w.spans,w.ns,nil
	s.blocks,s.nblocks,w.blocks = w.blocks,w.nb,nil
	return {}
}
