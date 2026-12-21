package main

import p "../../../policy"
import "core:fmt"

main :: proc() {
	big :: max(u64)
	values := [?]u64{0, 1, 2, 3, u64(max(u32)), big-1, big}
	for a in values {
		for b in values {
			next, issued := p.issue(a, b)
			fmt.println("i", a, b, next, issued)
			for c in values {
				used, ok := p.charge(a, b, c)
				fmt.println("c", a, b, c, used, ok, p.extent_fits(a, b, c), p.product_fits(a, b, c))
			}
		}
	}
	small := [?]u32{0,1,2,3,4,5,6,7,8,max(u32)-1,max(u32)}
	for n in small {
		for f in small {
			lo, hi, ok := p.window(f, n)
			fmt.println("w", n, f, lo, hi, ok)
		}
	}
	for flags in 0 ..< 16 {
		for diff in 0 ..< 7 {
			t := p.Ticket{book = big, generation = 2, attempt = 3, index = 4}
			a := t
			book, gen := t.book, t.generation
			switch diff {
			case 1: a.book = 0
			case 2: a.generation = 0
			case 3: a.attempt = 0
			case 4: a.index = 0
			case 5: book = 0
			case 6: gen = 0
			}
			ok := p.authoritative(flags&1 != 0, flags&2 != 0, flags&4 != 0, flags&8 != 0, book, gen, a, t)
			fmt.println("t", flags, diff, ok)
		}
	}
	for flags in 0 ..< 8 {
		fmt.println("p", flags&4 != 0, flags&2 != 0, flags&1 != 0, p.publishes(flags&4 != 0, flags&2 != 0, flags&1 != 0))
	}
	for flags in 0 ..< 8 {
		legacy, hint, image := flags&4 != 0, flags&2 != 0, flags&1 != 0
		fmt.println("r", legacy, hint, image, p.cover_rank(legacy, hint, image))
	}
	// Every list of up to three candidates over ranks 0..3 and members 0..2.
	// Option index is rank*3+member and the first item varies slowest.
	for n in 0 ..= 3 {
		total := 1
		for _ in 0 ..< n {total *= 12}
		for code in 0 ..< total {
			candidates: [3]p.Cover_Candidate
			rest := code
			for i := n-1; i >= 0; i -= 1 {
				option := rest % 12
				rest /= 12
				candidates[i] = {rank = u8(option / 3), member = i32(option % 3)}
			}
			seen: [1]u64
			out: [3]u32
			count, _ := p.cover_order(candidates[:n], seen[:], out[:])
			fmt.println("k", render(candidates[:n]), render_order(candidates[:n], out[:count]))
		}
	}
}

render :: proc(items: []p.Cover_Candidate) -> string {
	if len(items) == 0 {return "-"}
	text := ""
	for item, i in items {
		text = fmt.tprintf("%s%s%d.%d", text, "," if i > 0 else "", item.rank, item.member)
	}
	return text
}

render_order :: proc(items: []p.Cover_Candidate, order: []u32) -> string {
	picked: [3]p.Cover_Candidate
	for position, i in order {picked[i] = items[position]}
	return render(picked[:len(order)])
}
