#+test
package policy

import "core:testing"

@(test)
targets :: proc(t: ^testing.T) {
	testing.expect(t, target_valid(Target{kind = .Top}))
	testing.expect(t, target_valid(Target{kind = .Line, line = 0}))
	testing.expect(t, target_valid(Target{kind = .Fragment, fragment = "章"}))
	testing.expect(t, target_valid(Target{kind = .Search, token = 1}))
	testing.expect(t, !target_valid(Target{kind = .Search}))
	testing.expect(t, !target_valid(Target{kind = .Top, line = 1}))
	testing.expect(t, !target_valid(Target{kind = .Fragment, fragment = "a\x00b"}))
	testing.expect(t, !target_valid(Target{kind = .Fragment, fragment = "\xff"}))
	testing.expect(t, !target_valid(Target{kind = Target_Kind(255)}))
}

@(test)
bounds :: proc(t: ^testing.T) {
	v, ok := charge(7, 3, 10)
	testing.expect(t, ok && v == 10)
	v, ok = charge(7, 4, 10)
	testing.expect(t, !ok && v == 7)
	v, ok = charge(11, 0, 10)
	testing.expect(t, !ok && v == 11)
	testing.expect(t, extent_fits(10, 0, 10) && !extent_fits(11, 0, 10))
	testing.expect(t, product_fits(3, 2, 6) && !product_fits(4, 2, 6))
	testing.expect(t, product_fits(max(u64), 0, 0))
	lo, hi, valid := window(0, 1)
	testing.expect(t, valid && lo == 0 && hi == 0)
	lo, hi, valid = window(3, 5)
	testing.expect(t, valid && lo == 2 && hi == 4)
	_, _, valid = window(0, 0)
	testing.expect(t, !valid)
	v, ok = issue(max(u64), max(u64))
	testing.expect(t, !ok && v == max(u64))
}

@(test)
stale_authority :: proc(t: ^testing.T) {
	ticket := Ticket{book = 1, generation = 2, attempt = 3, index = 4}
	testing.expect(t, authoritative(true, true, true, true, 1, 2, ticket, ticket))
	testing.expect(t, !authoritative(true, true, true, true, 1, 3, ticket, ticket))
	testing.expect(t, !authoritative(false, true, true, true, 1, 2, ticket, ticket))
	other := ticket
	other.attempt += 1
	testing.expect(t, !authoritative(true, true, true, true, 1, 2, other, ticket))
}

@(test)
publication_decision :: proc(t: ^testing.T) {
	testing.expect(t, publishes(true, false, false))
	// Every rejected, abandoned or failed completion leaves the resident unit alone.
	for accepted in ([2]bool{false, true}) {
		for dropped in ([2]bool{false, true}) {
			for failed in ([2]bool{false, true}) {
				want := accepted && !dropped && !failed
				testing.expect_value(t, publishes(accepted, dropped, failed), want)
			}
		}
	}
}

@(test)
toc_encoded_size :: proc(t: ^testing.T) {
	rows := []Toc_Size_Row{
		{title = "章\n\"", page_index = max(u32), depth = max(u16), has_line = true, line_index = 0},
		{title = "", page_index = 0, depth = 0},
	}
	size, ok := toc_json_size(rows, 112)
	testing.expect(t, ok && size == 112)
	_, ok = toc_json_size(rows, 111)
	testing.expect(t, !ok)
	size, ok = toc_json_size(nil, 2)
	testing.expect(t, ok && size == 2)
	_, ok = toc_json_size(nil, 1)
	testing.expect(t, !ok)
}
