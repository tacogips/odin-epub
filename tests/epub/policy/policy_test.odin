#+test
package policy_test

import "core:testing"
import policy "../../../policy"

// Targets must reject irrelevant payload fields as well as malformed values.
@(test)
target_shape_vectors :: proc(t: ^testing.T) {
	cases := []struct {target: policy.Target, valid: bool}{
		{{kind = .Top}, true},
		{{kind = .Top, fragment = "x"}, false},
		{{kind = .Top, token = 1}, false},
		{{kind = .Line, line = max(u32)}, true},
		{{kind = .Line, fragment = "x"}, false},
		{{kind = .Line, token = 1}, false},
		{{kind = .Search, token = max(u64)}, true},
		{{kind = .Search, token = 1, line = 1}, false},
		{{kind = .Search, token = 1, fragment = "x"}, false},
		{{kind = .Fragment}, false},
		{{kind = .Fragment, fragment = "日本"}, true},
		{{kind = .Fragment, fragment = "x", line = 1}, false},
		{{kind = .Fragment, fragment = "x", token = 1}, false},
		{{kind = .Fragment, fragment = "a\x00b"}, false},
		{{kind = .Fragment, fragment = "\xff"}, false},
	}
	for c in cases {
		testing.expect(t, policy.target_valid(c.target) == c.valid)
	}
	// The fragment byte limit is inclusive.
	boundary: [2049]byte
	for &b in boundary {b = 'a'}
	testing.expect(t, policy.target_valid({kind = .Fragment, fragment = string(boundary[:2048])}))
	testing.expect(t, !policy.target_valid({kind = .Fragment, fragment = string(boundary[:])}))
	testing.expect(t, !policy.target_valid({kind = policy.Target_Kind(255)}))
}

// Expected byte counts come from Python's compact JSON encoder, UTF-8 encoded.
@(test)
toc_compact_json_vectors :: proc(t: ^testing.T) {
	cases := []struct {rows: []policy.Toc_Size_Row, size: u64}{
		{[]policy.Toc_Size_Row{{title = "", page_index = 0, depth = 0}}, 39},
		{[]policy.Toc_Size_Row{{title = "日本\n", page_index = 10, depth = 12, has_line = true, line_index = max(u32)}}, 73},
		{[]policy.Toc_Size_Row{{title = "a", page_index = 9, depth = 9}, {title = "\x01", page_index = 100, depth = 100, has_line = true, line_index = 0}}, 103},
	}
	for c in cases {
		for cap in u64(0)..<c.size {
			value, ok := policy.toc_json_size(c.rows, cap)
			testing.expect(t, !ok && value == 0)
		}
		value, ok := policy.toc_json_size(c.rows, c.size)
		testing.expect(t, ok && value == c.size)
		value, ok = policy.toc_json_size(c.rows, max(u64))
		testing.expect(t, ok && value == c.size)
	}
}

@(test)
json_string_sizes :: proc(t: ^testing.T) {
	cases := []struct { input: string, size: u64 }{
		{"", 2}, {"abc", 5}, {"日本", 8},
		{"\"\\\n\t", 10}, {"\x01", 8}, {"a\x00b", 10},
	}
	for c in cases {
		got, ok := policy.json_string_size(c.input, c.size)
		testing.expect(t, ok && got == c.size)
		got, ok = policy.json_string_size(c.input, c.size - 1)
		testing.expect(t, !ok && got == 0)
	}
}

// Independently enumerate small values, including totals already above the cap.
@(test)
small_arithmetic :: proc(t: ^testing.T) {
	for used in u64(0)..<u64(12) {
		for amount in u64(0)..<u64(12) {
			for cap in u64(0)..<u64(12) {
				value, ok := policy.charge(used, amount, cap)
				valid := used + amount <= cap
				testing.expect(t, ok == valid)
				if valid {testing.expect(t, value == used + amount)} else {testing.expect(t, value == used)}
				testing.expect(t, policy.extent_fits(used, amount, cap) == valid)
				testing.expect(t, policy.product_fits(used, amount, cap) == (used * amount <= cap))
			}
		}
	}
	_, ok := policy.charge(max(u64), 1, max(u64))
	testing.expect(t, !ok)
	testing.expect(t, !policy.extent_fits(max(u64), 1, max(u64)))
	testing.expect(t, !policy.product_fits(max(u64), 2, max(u64)))
}

@(test)
window_and_authority :: proc(t: ^testing.T) {
	for count in u32(0)..<u32(8) {
		for focus in u32(0)..<u32(9) {
			lo, hi, ok := policy.window(focus, count)
			testing.expect(t, ok == (focus < count))
			if ok {
				for index in u32(0)..<count {
					expected := index == focus || (focus > 0 && index == focus - 1) || (focus + 1 < count && index == focus + 1)
					testing.expect(t, (lo <= index && index <= hi) == expected)
				}
			}
		}
	}
	ticket := policy.Ticket{book = 1, generation = 2, attempt = 3, index = 4}
	for mask in 0..<16 {
		ok := policy.authoritative(mask & 1 != 0, mask & 2 != 0, mask & 4 != 0, mask & 8 != 0, 1, 2, ticket, ticket)
		testing.expect(t, ok == (mask == 15))
	}
	changed := ticket
	changed.book += 1
	testing.expect(t, !policy.authoritative(true, true, true, true, 1, 2, ticket, changed))
	changed = ticket
	changed.generation += 1
	testing.expect(t, !policy.authoritative(true, true, true, true, 1, 2, ticket, changed))
	changed = ticket
	changed.attempt += 1
	testing.expect(t, !policy.authoritative(true, true, true, true, 1, 2, ticket, changed))
	changed = ticket
	changed.index += 1
	testing.expect(t, !policy.authoritative(true, true, true, true, 1, 2, ticket, changed))
	testing.expect(t, !policy.authoritative(true, true, true, true, 2, 2, ticket, ticket))
	testing.expect(t, !policy.authoritative(true, true, true, true, 1, 3, ticket, ticket))
	for current in u64(0)..<u64(8) {
		for ceiling in u64(0)..<u64(8) {
			value, ok := policy.issue(current, ceiling)
			testing.expect(t, ok == (current < ceiling))
			if ok {testing.expect(t, value == current + 1)} else {testing.expect(t, value == current)}
		}
	}
	// Exercise the last representable serial and the largest valid window,
	// where an unchecked increment would wrap.
	value, ok := policy.issue(max(u64) - 1, max(u64))
	testing.expect(t, ok && value == max(u64))
	value, ok = policy.issue(max(u64), max(u64))
	testing.expect(t, !ok && value == max(u64))
	lo, hi, valid := policy.window(max(u32) - 1, max(u32))
	testing.expect(t, valid && lo == max(u32) - 2 && hi == max(u32) - 1)
	_, _, valid = policy.window(max(u32), max(u32))
	testing.expect(t, !valid)
}
