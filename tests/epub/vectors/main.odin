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
}
