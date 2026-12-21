// Independent five-occurrence reader. Zero is absent, -1 wanted, -2
// running, -3 failed. A positive slot is a unique immutable payload ID.
// Leases retain that ID across eviction, refresh, cancellation and close.
// The small serial ceiling makes exhaustion reachable in directed traces.
module demand {
  type State = {
    live: bool, focus: int, gen: int, attempt: int, slots: List[int],
    phase: str, page: int, issued: int, active: bool,
    pins: List[int], target: str, jump: bool, delivered: int,
    charged: Set[int], published: Set[int], reads: int, stale: int
  }
  type Input = { op: str, index: int, handle: int }
  type Result = { after: State, status: str }
  var s: State
  var prev: State
  var inp: Input
  var status: str

  pure val pages = Set(0,1,2,3,4)
  pure val empty = [0,0,0,0,0]
  pure val cap = 5
  pure val initial: State = {
    live: true, focus: -1, gen: 0, attempt: 0, slots: empty,
    phase: "empty", page: -1, issued: 0, active: false,
    pins: [0,0,0,0], target: "", jump: false, delivered: 0,
    charged: Set(), published: Set(), reads: 0, stale: 0
  }
  pure def inside(f: int, i: int): bool = f >= 0 and i >= f-1 and i <= f+1 and pages.contains(i)
  pure def retain(z: State, f: int, i: int): int =
    if (not(inside(f,i))) 0 else if (z.slots[i] > 0 or z.slots[i] == -3) z.slots[i] else -1
  pure def choose(z: State): int = {
    val f = z.focus
    if (f < 0) -1 else if (z.slots[f] == -1) f
    else if (z.slots[f] <= 0) -1
    else if (f > 0 and z.slots[f-1] == -1) f-1
    else if (f < 4 and z.slots[f+1] == -1) f+1 else -1
  }
  pure def current(z: State): bool = z.live and z.active and z.gen == z.issued and
    inside(z.focus,z.page) and z.slots[z.page] == -2
  pure def result(z: State, code: str): Result = {after: z, status: code}
  pure def consume(z: State, abandon: bool): Result = {
    val cleared = {...z, active:false, phase:"empty", page:-1, issued:0}
    val i = z.page
    if (not(current(z))) result({...cleared, stale:z.stale+1}, "stale")
    else if (abandon) result({...cleared, slots:z.slots.replaceAt(i,-1)}, "abandoned")
    else if (z.phase == "fault") result({...cleared, slots:z.slots.replaceAt(i,-3)}, "failed")
    else result({...cleared, slots:z.slots.replaceAt(i,z.attempt),
      published:z.published.union(Set(z.attempt)), charged:z.charged.union(Set(i)),
      jump:z.jump or (z.focus == i and z.target != "")}, "ready")
  }
  pure def advance(z: State, a: Input): Result = {
    val i = a.index
    val h = a.handle
    val op = a.op
    val held = z.phase != "empty"
    if (op == "close" or (op == "cancel" and z.live))
      result({...z, live:op != "close", focus:-1, slots:empty, active:false, target:"", jump:false}, "done")
    else if (op == "release")
      if (z.pins[h] == 0) result(z,"invalid") else result({...z,pins:z.pins.replaceAt(h,0)},"done")
    else if (op == "run" or op == "fault")
      if (z.phase != "issued") result(z,"invalid")
      else if (not(z.active)) result({...z,phase:"cancelled"},"completed")
      else result({...z,phase:if (op == "run") "success" else "fault",reads:z.reads+1},"completed")
    else if (op == "finish" or op == "abandon")
      if (not(held) or (op == "finish" and z.phase == "issued")) result(z,"invalid")
      else consume(z,op == "abandon")
    else if (not(z.live)) result(z,"closed")
    else if (op == "begin") {
      val j = choose(z)
      if (held) result(z,"busy") else if (j < 0) result(z,"idle")
      else if (z.attempt == cap) result(z,"exhausted")
      else result({...z,attempt:z.attempt+1,phase:"issued",active:true,page:j,issued:z.gen,
        slots:z.slots.replaceAt(j,-2)}, "issued")
    }
    else if (op == "take")
      if (not(z.jump)) result(z,"absent")
      else result({...z,delivered:z.gen,target:"",jump:false},"delivered")
    else if (not(pages.contains(i))) result(z,"invalid")
    else if (op == "search" or op == "top") {
      val hit = z.slots[i] > 0
      if (z.gen == cap) result(z,"exhausted")
      else result({...z, gen:z.gen+1,focus:i,active:false,target:op,jump:hit,
        slots:[retain(z,i,0),retain(z,i,1),retain(z,i,2),retain(z,i,3),retain(z,i,4)]},
        if (hit) "ready" else if (z.slots[i] == -3) "failed" else "pending")
    }
    else if (op == "retry")
      if (held) result(z,"busy") else if (z.slots[i] != -3) result(z,"invalid")
      else result({...z,slots:z.slots.replaceAt(i,-1)}, "pending")
    else if (op == "refresh")
      if (z.slots[i] <= 0) result(z,"invalid") else if (held) result(z,"busy")
      else if (i == z.focus and z.gen == cap) result(z,"exhausted")
      else result({...z,slots:z.slots.replaceAt(i,-1),gen:if (i == z.focus) z.gen+1 else z.gen,
        jump:z.jump and i != z.focus}, "pending")
    else if (op == "acquire")
      if (z.pins[h] != 0) result(z,"invalid")
      else if (z.slots[i] == 0) result(z,"absent")
      else if (z.slots[i] == -3) result(z,"failed")
      else if (z.slots[i] < 0) result(z,"pending")
      else if (z.pins.indices().filter(j => z.pins[j] != 0).size() == 3) result(z,"busy")
      else result({...z,pins:z.pins.replaceAt(h,z.slots[i])},"ready")
    else result(z,"invalid")
  }
  pure def input(op:str, i:int, h:int): Input = {op:op,index:i,handle:h}
  action init = all {s'=initial,prev'=initial,inp'=input("init",0,0),status'="done"}
  action send(a: Input): bool = {
    val r = advance(s,a)
    all {prev'=s,inp'=a,s'=r.after,status'=r.status}
  }
  action act(op:str): bool = send(input(op,0,0))
  action atPage(op:str, i:int): bool = send(input(op,i,0))
  action step = {
    nondet i = pages.oneOf()
    nondet h = Set(0,1,2).oneOf()
    nondet k = 0.to(19).oneOf()
    if (k < 8) act(if (s.phase == "empty") "begin" else if (s.phase == "issued") "run" else "finish")
    else if (k < 11) atPage("top",i)
    else if (k == 11) atPage("search",i)
    else if (k == 12) act("fault")
    else if (k == 13) act("abandon")
    else if (k == 14) act("cancel")
    else if (k == 15) send(input("acquire",i,h))
    else if (k == 16) send(input("release",0,h))
    else if (k == 17) atPage("refresh",i)
    else if (k == 18) atPage("retry",i)
    else if (s.gen == cap) act("close") else act("take")
  }
  val safe = and {
    s.gen <= cap, s.attempt <= cap, s.reads <= s.attempt,
    pages.filter(i => s.slots[i] != 0).size() <= 3,
    pages.forall(i => (s.slots[i] != 0) == inside(s.focus,i)),
    pages.forall(i => (s.slots[i] == -2) == (s.active and s.page == i)),
    pages.forall(i => s.slots[i] <= 0 or (s.published.contains(s.slots[i]) and s.charged.contains(i))),
    pages.forall(i => pages.forall(j => i == j or s.slots[i] <= 0 or s.slots[i] != s.slots[j])),
    s.pins.indices().filter(h => s.pins[h] != 0).size() <= 3,
    s.pins.indices().forall(h => s.pins[h] == 0 or s.published.contains(s.pins[h])),
    s.charged.subseteq(pages), s.published.size() <= s.reads,
    not(s.active) or (s.phase != "empty" and current(s)),
    not(s.jump) or (s.target != "" and s.focus >= 0 and s.slots[s.focus] > 0 and s.delivered < s.gen),
    status != "delivered" or (prev.jump and s.delivered > prev.delivered),
    s.published == prev.published or (status == "ready" and inp.op == "finish" and
      current(prev) and prev.phase == "success" and not(prev.published.contains(prev.attempt))),
    status != "stale" or (s == {...prev,phase:"empty",page:-1,issued:0,active:false,stale:prev.stale+1}),
    prev.live or not(s.live), s.live or (s.focus == -1 and not(s.active)),
    not(Set("busy","exhausted","invalid","closed").contains(status)) or s == prev
  }
  run supersedeTest = init.then(atPage("search",2)).then(act("begin")).then(act("run"))
    .then(atPage("top",2)).then(act("finish")).expect(status == "stale" and s.target == "top" and safe)
    .then(act("begin")).then(act("run")).then(act("finish")).then(act("take"))
    .expect(status == "delivered" and s.delivered == 2 and safe)
    .then(act("take")).expect(status == "absent" and safe)
  run faultTest = init.then(atPage("top",2)).then(act("begin")).then(act("fault"))
    .then(atPage("search",1)).then(act("finish")).expect(status == "stale" and safe)
    .then(act("begin")).then(act("fault")).then(act("finish")).expect(status == "failed" and safe)
    .then(act("begin")).expect(status == "idle" and safe)
    .then(atPage("retry",1)).then(act("begin")).then(act("run")).then(act("finish"))
    .expect(s.slots[1] == 3 and s.jump and s.target == "search" and safe)
  run abandonTest = init.then(atPage("top",2)).then(act("begin"))
    .then(act("finish")).expect(status == "invalid" and safe)
    .then(act("abandon")).expect(status == "abandoned" and safe)
    .then(act("begin")).then(act("run")).then(act("run")).expect(status == "invalid" and safe)
    .then(act("abandon")).expect(status == "abandoned" and safe)
    .then(act("begin")).then(act("cancel")).then(act("abandon")).expect(status == "stale" and safe)
    .then(act("run")).expect(status == "invalid" and safe)
  run cancelTest = init.then(atPage("top",4)).then(act("begin")).then(act("cancel"))
    .then(act("run")).expect(s.phase == "cancelled" and s.reads == 0 and safe)
    .then(atPage("top",4)).then(act("begin")).expect(status == "busy" and safe)
    .then(act("finish")).expect(status == "stale" and s.slots[4] == -1 and safe)
  run overlapTest = init.then(atPage("top",1)).then(act("begin")).then(act("run")).then(act("finish"))
    .then(act("begin")).expect(s.page == 0 and safe).then(act("run")).then(act("finish"))
    .then(act("begin")).expect(s.page == 2 and safe).then(act("run")).then(act("finish"))
    .then(atPage("top",2)).expect(s.slots == [0,1,3,-1,0] and s.jump and safe)
    .then(atPage("top",4)).expect(s.slots == [0,0,0,-1,-1] and safe)
  run drainTest = init.then(atPage("top",0)).then(act("begin")).then(act("run")).then(act("finish"))
    .then(atPage("acquire",0)).then(atPage("acquire",0)).expect(status == "invalid" and safe)
    .then(send(input("acquire",0,1))).then(send(input("acquire",0,2)))
    .then(send(input("acquire",0,3))).expect(status == "busy" and safe)
    .then(act("begin")).then(act("close")).then(act("run")).then(act("finish"))
    .expect(status == "stale" and s.pins == [1,1,1,0] and safe)
    .then(act("release")).then(send(input("release",0,1))).then(send(input("release",0,2)))
    .then(atPage("top",2)).expect(status == "closed" and s.pins == [0,0,0,0] and safe)
  run refreshTest = init.then(atPage("search",1)).then(act("begin")).then(act("run")).then(act("finish"))
    .then(act("begin")).then(atPage("refresh",1)).expect(status == "busy" and safe)
    .then(atPage("search",1)).then(atPage("refresh",1)).expect(status == "busy" and safe)
    .then(act("abandon")).then(act("begin")).then(act("run")).then(act("finish"))
    .then(atPage("acquire",0)).then(atPage("refresh",0)).expect(s.jump and s.gen == 2 and s.pins[0] == 3 and safe)
    .then(atPage("refresh",1)).expect(not(s.jump) and s.gen == 3 and s.target == "search" and safe)
    .then(act("begin")).then(act("run")).then(act("finish")).then(act("take"))
    .then(atPage("refresh",1)).then(act("begin")).then(act("run")).then(act("finish"))
    .expect(not(s.jump) and s.target == "" and s.charged.size() == 2 and safe)
    .then(act("begin")).expect(status == "exhausted" and safe)
  run exhaustionTest = init.then(atPage("top",0)).then(act("begin")).then(act("run")).then(act("finish"))
    .then(atPage("top",0)).then(atPage("top",0)).then(atPage("top",0)).then(atPage("top",0))
    .then(atPage("refresh",0)).expect(status == "exhausted" and s.jump and safe)
    .then(atPage("top",1)).expect(status == "exhausted" and safe)
    .then(atPage("top",5)).expect(status == "invalid" and safe)
}
