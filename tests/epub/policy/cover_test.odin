#+test
package policy_test

import "core:testing"
import policy "../../../policy"

@(test)
cover_rank_prefers_legacy_then_hint_then_image :: proc(t: ^testing.T) {
	for flags in 0 ..< 8 {
		legacy, hint, image := flags&4 != 0, flags&2 != 0, flags&1 != 0
		want: u8 = 0
		switch {
		case legacy: want = 1
		case hint: want = 2
		case image: want = 3
		}
		testing.expect_value(t, policy.cover_rank(legacy, hint, image), want)
	}
}

@(test)
cover_order_is_tiered_stable_and_unique :: proc(t: ^testing.T) {
	c :: policy.Cover_Candidate
	candidates := []c{{3, 0}, {2, 1}, {0, 2}, {3, 1}, {1, 0}, {3, 2}, {1, -1}, {2, 2}}
	seen: [1]u64
	out: [8]u32
	n, ok := policy.cover_order(candidates, seen[:], out[:])
	// Member 0 at tier one, then members 1 and 2 at tier two in manifest order.
	// Their tier three aliases and the unresolved or ineligible items are absent.
	testing.expect(t, ok && n == 3 && out[0] == 4 && out[1] == 1 && out[2] == 7)
	// Short scratch is refused without writing a partial order.
	seen = {}
	_, ok = policy.cover_order(candidates, seen[:], out[:3])
	testing.expect(t, !ok)
	// A member the seen words cannot cover is refused.
	_, ok = policy.cover_order([]c{{1, 64}}, seen[:], out[:])
	testing.expect(t, !ok)
	seen = {}
	n, ok = policy.cover_order(nil, seen[:], nil)
	testing.expect(t, ok && n == 0)
}

@(test)
cover_admit_compares_before_subtracting :: proc(t: ^testing.T) {
	w := policy.cover_walk(10, 8)
	// Equal sizes fit. The debit is exact and happens once.
	testing.expect(t, policy.cover_admit(&w, 6, 8, 20, 16))
	testing.expect(t, w.input == 4 && w.output == 0 && w.end == .Running)
	// A zero-size claim fits an empty budget.
	testing.expect(t, policy.cover_admit(&w, 0, 0, 20, 16))
	// One over either remaining budget ends the walk and changes nothing.
	for claim in ([2][2]u64{{5, 0}, {0, 1}}) {
		v := w
		testing.expect(t, !policy.cover_admit(&v, claim[0], claim[1], 20, 16))
		testing.expect(t, v.input == w.input && v.output == w.output && v.end == .Limit)
	}
	// One over either per-item cap ends it too, whatever remains.
	big := policy.cover_walk(max(u64), max(u64))
	testing.expect(t, policy.cover_admit(&big, 20, 16, 20, 16))
	testing.expect(t, !policy.cover_admit(&big, 21, 1, 20, 16) && big.end == .Limit)
	big = policy.cover_walk(max(u64), max(u64))
	testing.expect(t, !policy.cover_admit(&big, 1, 17, 20, 16) && big.end == .Limit)
	// A finished walk admits nothing.
	testing.expect(t, !policy.cover_admit(&big, 0, 0, 20, 16))
}

@(test)
cover_settle_remembers_damage_and_stops_on_authority :: proc(t: ^testing.T) {
	w := policy.cover_walk(1, 1)
	for step in ([?]policy.Cover_Attempt{.Skipped, .Declined, .Damaged, .Declined}) {
		policy.cover_settle(&w, step)
		testing.expect_value(t, w.end, policy.Cover_End.Running)
	}
	testing.expect(t, w.damaged)
	exhausted := w
	policy.cover_exhaust(&exhausted)
	testing.expect_value(t, exhausted.end, policy.Cover_End.Corrupt)
	clean := policy.cover_walk(1, 1)
	policy.cover_exhaust(&clean)
	testing.expect_value(t, clean.end, policy.Cover_End.Absent)
	// Acceptance, cancellation and hard failure win over remembered damage and are final.
	cases := [?]struct {attempt: policy.Cover_Attempt, end: policy.Cover_End}{
		{.Accepted, .Accepted}, {.Cancelled, .Cancelled}, {.Over_Limit, .Limit}, {.Fault, .Fault},
	}
	for c in cases {
		v := w
		policy.cover_settle(&v, c.attempt)
		testing.expect_value(t, v.end, c.end)
		for later in ([?]policy.Cover_Attempt{.Damaged, .Accepted, .Cancelled, .Fault, .Over_Limit}) {
			policy.cover_settle(&v, later)
			policy.cover_exhaust(&v)
			testing.expect_value(t, v.end, c.end)
		}
	}
}
