// Independent cover visit model. Eight small scenarios resolve up to four
// manifest items onto up to three archive members. Rank zero and rank above
// three are not candidates and a negative member is unresolved. Each member
// is good (a valid image), bad (damaged data), empty (no bytes) or skip (an
// unsupported name). Budgets are small and independent. The offer order is
// derived here from the minimum (rank, position) of each member, not by the
// staged scan the reader uses. A step is start, next or reenter. The input
// of next is the visitor decision: 0 decline, 1 accept, 2 cancel.
module cover {
  type Item = { rank: int, member: int }
  type Member = { kind: str, comp: int, infl: int }
  type Scenario = { items: List[Item], members: List[Member] }
  type State = {
    items: List[Item], members: List[Member], order: List[int],
    phase: str, end: str, cursor: int, seen: Set[int],
    input: int, output: int, damaged: bool, offers: List[int], loads: int
  }
  type Input = { op: str, a: int, b: int }
  type Result = { after: State, status: str }
  var s: State
  var prev: State
  var inp: Input
  var status: str

  pure val capIn = 4
  pure val capOut = 4
  pure val itemIn = 3
  pure val itemOut = 3

  pure def mkItem(r: int, m: int): Item = { rank: r, member: m }
  pure def member(k: str, c: int, n: int): Member = { kind: k, comp: c, infl: n }
  pure val scenarios: List[Scenario] = [
    // 0 aliases of one member and a repeated tier
    { items: [mkItem(1,0), mkItem(1,0), mkItem(1,1), mkItem(1,0)],
      members: [member("good",2,2), member("good",1,1), member("good",1,1)] },
    // 1 priority against manifest order and an ineligible item
    { items: [mkItem(3,0), mkItem(2,1), mkItem(1,2), mkItem(0,0)],
      members: [member("good",1,1), member("good",1,1), member("good",1,1)] },
    // 2 total budgets reached exactly, then exceeded
    { items: [mkItem(1,0), mkItem(1,1), mkItem(1,2), mkItem(3,0)],
      members: [member("good",2,2), member("good",2,2), member("good",2,2)] },
    // 3 cancellation and a late alias
    { items: [mkItem(2,0), mkItem(2,1), mkItem(3,2), mkItem(3,0)],
      members: [member("good",1,1), member("good",1,1), member("good",1,1)] },
    // 4 damaged then empty then good, with a later alias
    { items: [mkItem(1,0), mkItem(1,1), mkItem(1,2), mkItem(2,1)],
      members: [member("bad",1,1), member("empty",0,0), member("good",1,1)] },
    // 5 unresolved, ineligible and unsupported candidates
    { items: [mkItem(0,0), mkItem(1,-1), mkItem(3,1), mkItem(4,2)],
      members: [member("good",1,1), member("skip",1,1), member("good",1,1)] },
    // 6 per-item cap met exactly, then the total is exceeded
    { items: [mkItem(1,0), mkItem(2,1), mkItem(3,2), mkItem(3,0)],
      members: [member("good",3,3), member("good",2,2), member("good",1,1)] },
    // 7 per-item cap exceeded by one
    { items: [mkItem(1,0), mkItem(2,1)],
      members: [member("good",4,4), member("good",1,1)] }
  ]

  pure def eligible(it: Item): bool = it.rank >= 1 and it.rank <= 3 and it.member >= 0
  pure def earlier(xs: List[Item], j: int, i: int): bool =
    xs[j].rank < xs[i].rank or (xs[j].rank == xs[i].rank and j < i)
  // A member is offered through its smallest (rank, position) item only.
  pure def selected(xs: List[Item], i: int): bool =
    eligible(xs[i]) and 0.to(xs.length() - 1).forall(j =>
      j == i or not(eligible(xs[j])) or xs[j].member != xs[i].member or not(earlier(xs, j, i)))
  pure def tierItems(xs: List[Item], k: int): List[int] =
    range(0, xs.length()).select(i => selected(xs, i) and xs[i].rank == k)
  pure def orderOf(xs: List[Item]): List[int] =
    tierItems(xs, 1).concat(tierItems(xs, 2)).concat(tierItems(xs, 3))

  pure def fresh(sc: Scenario): State = {
    items: sc.items, members: sc.members, order: orderOf(sc.items),
    phase: "idle", end: "none", cursor: 0, seen: Set(),
    input: capIn, output: capOut, damaged: false, offers: [], loads: 0
  }
  pure def result(z: State, code: str): Result = { after: z, status: code }
  pure def stop(z: State, e: str): Result = result({ ...z, phase: "done", end: e }, e)

  // One candidate. Admission debits both budgets before the member loads.
  pure def attempt(z: State, d: int): Result = {
    val m = z.items[z.order[z.cursor]].member
    val mem = z.members[m]
    val taken = { ...z, cursor: z.cursor + 1, seen: z.seen.union(Set(m)) }
    if (mem.kind == "skip") result(taken, "skipped")
    else if (mem.kind == "empty") result({ ...taken, damaged: true }, "damaged")
    else if (mem.comp > itemIn or mem.infl > itemOut or mem.comp > z.input or mem.infl > z.output)
      stop(taken, "limit")
    else {
      val paid = { ...taken, input: z.input - mem.comp, output: z.output - mem.infl, loads: z.loads + 1 }
      if (mem.kind == "bad") result({ ...paid, damaged: true }, "damaged")
      else {
        val offered = { ...paid, offers: paid.offers.append(m) }
        if (d == 1) stop(offered, "accepted")
        else if (d == 2) stop(offered, "cancelled")
        else result(offered, "declined")
      }
    }
  }

  pure def advance(z: State, a: Input): Result =
    if (a.op == "start" or a.op == "reenter")
      if (z.phase == "running") result(z, "busy")
      else if (a.op == "reenter") result(z, "allowed")
      else result({ ...fresh({ items: z.items, members: z.members }), phase: "running", end: "running" }, "started")
    else if (a.op != "next" or z.phase != "running") result(z, "invalid")
    else if (z.cursor == z.order.length())
      if (z.damaged) stop(z, "corrupt") else stop(z, "absent")
    else attempt(z, a.b)

  action initWith(k: int): bool = {
    val z = fresh(scenarios[k])
    all { s' = z, prev' = z, inp' = { op: "init", a: k, b: 0 }, status' = "done" }
  }
  action init = {
    nondet k = 0.to(7).oneOf()
    initWith(k)
  }
  action send(a: Input): bool = {
    val r = advance(s, a)
    all { prev' = s, inp' = a, s' = r.after, status' = r.status }
  }
  action act(op: str): bool = send({ op: op, a: 0, b: 0 })
  action pick(d: int): bool = send({ op: "next", a: 0, b: d })
  action step = {
    nondet k = 0.to(9).oneOf()
    nondet d = 0.to(2).oneOf()
    if (k < 6) pick(d) else if (k < 8) act("start") else act("reenter")
  }

  pure def memberOf(z: State, k: int): int = z.items[z.order[k]].member
  val safe = and {
    // Each member occurs once and in nondecreasing tier order.
    s.order.indices().forall(i => s.order.indices().forall(j =>
      i == j or memberOf(s, i) != memberOf(s, j))),
    s.order.indices().forall(i => s.order.indices().forall(j =>
      i >= j or s.items[s.order[i]].rank <= s.items[s.order[j]].rank)),
    // Every candidate member is present at its minimum rank.
    0.to(s.items.length() - 1).forall(i => not(eligible(s.items[i])) or
      s.order.indices().exists(k => memberOf(s, k) == s.items[i].member)),
    s.order.indices().forall(k => 0.to(s.items.length() - 1).forall(i =>
      not(eligible(s.items[i])) or s.items[i].member != memberOf(s, k) or
      s.items[s.order[k]].rank <= s.items[i].rank)),
    // Debit before load, consumption order and no duplicate offers.
    s.input >= 0, s.output >= 0, s.input <= capIn, s.output <= capOut,
    s.loads <= s.cursor, s.offers.length() <= s.loads, s.cursor <= s.order.length(),
    s.seen == range(0, s.cursor).foldl(Set(), (acc, k) => acc.union(Set(memberOf(s, k)))),
    s.offers.indices().forall(i => s.offers.indices().forall(j => i == j or s.offers[i] != s.offers[j])),
    s.offers.indices().forall(i => s.seen.contains(s.offers[i])),
    // Only the callback accepts or cancels. Damage never ends a visit.
    status != "accepted" or (inp.op == "next" and inp.b == 1 and prev.phase == "running"),
    status != "cancelled" or (inp.op == "next" and inp.b == 2 and prev.phase == "running"),
    status != "declined" or (inp.op == "next" and inp.b == 0 and prev.phase == "running"),
    s.end != "accepted" or s.offers.length() > 0,
    s.end != "corrupt" or s.damaged, s.end != "absent" or not(s.damaged),
    (s.phase == "done") == Set("absent", "accepted", "cancelled", "corrupt", "limit").contains(s.end),
    // Reentry is refused without change and a finished visit is stable.
    not(inp.op == "reenter" and prev.phase == "running") or (status == "busy" and s == prev),
    not(inp.op == "start" and prev.phase == "running") or (status == "busy" and s == prev),
    not(inp.op == "next" and prev.phase != "running") or (status == "invalid" and s == prev),
    not(Set("busy", "invalid", "allowed").contains(status)) or s == prev
  }

  run aliasTest = initWith(0).expect(s.order == [0, 2] and safe)
    .then(act("start")).then(pick(0)).then(pick(0)).expect(s.offers == [0, 1] and safe)
    .then(pick(0)).expect(status == "absent" and s.end == "absent" and safe)
  run priorityTest = initWith(1).expect(s.order == [2, 1, 0] and safe)
    .then(act("start")).then(pick(1)).expect(status == "accepted" and s.offers == [2] and safe)
    .then(pick(0)).expect(status == "invalid" and s.offers == [2] and safe)
  run limitTest = initWith(2).then(act("start")).then(pick(0)).then(pick(0))
    .expect(s.input == 0 and s.output == 0 and s.loads == 2 and safe)
    .then(pick(0)).expect(status == "limit" and s.end == "limit" and s.loads == 2 and s.cursor == 3 and safe)
  run itemLimitTest = initWith(6).then(act("start")).then(pick(0))
    .expect(s.input == 1 and s.output == 1 and safe)
    .then(pick(0)).expect(status == "limit" and s.offers == [0] and safe)
  run overItemTest = initWith(7).then(act("start")).then(pick(0))
    .expect(status == "limit" and s.loads == 0 and s.input == capIn and safe)
  run cancelTest = initWith(3).expect(s.order == [0, 1, 2] and safe)
    .then(act("start")).then(pick(0)).then(pick(2))
    .expect(status == "cancelled" and s.offers == [0, 1] and safe)
    .then(pick(0)).expect(status == "invalid" and s.offers == [0, 1] and safe)
  run damageTest = initWith(4).then(act("start")).then(pick(0))
    .expect(status == "damaged" and s.loads == 1 and s.input == 3 and safe)
    .then(pick(0)).expect(status == "damaged" and s.loads == 1 and s.input == 3 and safe)
    .then(pick(0)).expect(status == "declined" and s.offers == [2] and safe)
    .then(pick(0)).expect(status == "corrupt" and s.end == "corrupt" and safe)
  run damageWinsTest = initWith(4).then(act("start")).then(pick(0)).then(pick(0)).then(pick(1))
    .expect(status == "accepted" and s.damaged and s.end == "accepted" and safe)
  run skipTest = initWith(5).expect(s.order == [2] and safe)
    .then(act("start")).then(pick(0)).expect(status == "skipped" and s.loads == 0 and safe)
    .then(pick(0)).expect(status == "absent" and safe)
  run reenterTest = initWith(0).then(act("reenter")).expect(status == "allowed" and safe)
    .then(act("start")).then(act("reenter")).expect(status == "busy" and safe)
    .then(act("start")).expect(status == "busy" and s.cursor == 0 and safe)
    .then(pick(0)).then(act("reenter")).expect(status == "busy" and s.cursor == 1 and safe)
    .then(pick(0)).then(pick(0)).then(act("reenter")).expect(status == "allowed" and s.phase == "done" and safe)
    .then(act("start")).expect(status == "started" and s.cursor == 0 and s.offers == [] and safe)
}
