import Std

namespace EpubPolicy

def charge (used amount cap : Nat) : Nat × Bool :=
  if used ≤ cap ∧ amount ≤ cap - used then (used + amount, true) else (used, false)

theorem charge_spec (u a c : Nat) :
    charge u a c = if u + a ≤ c then (u + a, true) else (u, false) := by
  unfold charge
  split <;> split <;> first | rfl | omega

theorem charge_success (u a c : Nat) : (charge u a c).2 = true ↔ u + a ≤ c := by
  rw [charge_spec]
  split <;> simp_all

theorem represented (u a c : UInt64) (ok : (charge u.toNat a.toNat c.toNat).2 = true) :
    (u + a).toNat = u.toNat + a.toNat := by
  have h := (charge_success ..).mp ok
  have bound := c.toNat_lt
  rw [UInt64.toNat_add, Nat.mod_eq_of_lt]
  omega

def productFits (count stride cap : Nat) : Bool :=
  decide (stride = 0 ∨ count ≤ cap / stride)

theorem product_spec (n s c : Nat) : productFits n s c = true ↔ n * s ≤ c := by
  simp only [productFits, decide_eq_true_eq]
  by_cases h : s = 0
  · simp [h]
  · rw [or_iff_right h, Nat.le_div_iff_mul_le (by omega)]

-- Occurrences always pay. The asset ledger pays once per distinct entry.
def ledger (distinctOnly : Bool) (cap : Nat) (seen : List Nat) (used : Nat) :
    List (Nat × Nat) → Option Nat
  | [] => some used
  | (key, size) :: rest =>
    if distinctOnly && seen.contains key then ledger distinctOnly cap seen used rest
    else if (charge used size cap).2 then
      ledger distinctOnly cap (key :: seen) (used + size) rest
    else none

theorem ledger_bound (distinctOnly : Bool) (cap : Nat) (xs : List (Nat × Nat))
    (seen : List Nat) (used total : Nat) (initial : used ≤ cap)
    (ok : ledger distinctOnly cap seen used xs = some total) : used ≤ total ∧ total ≤ cap := by
  induction xs generalizing seen used with
  | nil => simp [ledger] at ok; omega
  | cons p xs ih =>
    rcases p with ⟨key, size⟩
    simp only [ledger] at ok
    split at ok
    · exact ih _ _ initial ok
    · split at ok
      · rename_i accepted
        obtain ⟨lo, hi⟩ := ih _ _ ((charge_success ..).mp accepted) ok
        omega
      · contradiction

def window (f n : Nat) : Nat × Nat × Bool :=
  if f < n then (f - 1, min (f + 1) (n - 1), true) else (0, 0, false)

theorem clipped (f n i : Nat) (h : f < n) :
    ((window f n).1 ≤ i ∧ i ≤ (window f n).2.1 ↔ i < n ∧ i ≤ f + 1 ∧ f ≤ i + 1) ∧
    (window f n).2.1 + 1 - (window f n).1 ≤ 3 := by
  simp only [window, ite_eq_left h]
  omega

def issue (current ceiling : Nat) : Nat × Bool :=
  if current < ceiling then (current + 1, true) else (current, false)

theorem issuance (cur cap : Nat) :
    ((issue cur cap).2 = true ∧ cur < (issue cur cap).1 ∧ (issue cur cap).1 ≤ cap) ∨
    (cap ≤ cur ∧ issue cur cap = (cur, false)) := by
  unfold issue
  split <;> simp_all <;> omega

structure Ticket where
  book : Nat
  generation : Nat
  attempt : Nat
  index : Nat
  deriving DecidableEq

structure Demand where
  live : Bool
  present : Bool
  running : Bool
  inside : Bool
  book : Nat
  generation : Nat
  active : Ticket

def authority (d : Demand) (t : Ticket) : Bool :=
  d.live && d.present && d.running && d.inside && decide (d.active = t) &&
    (t.book == d.book) && (t.generation == d.generation)

theorem authority_spec (d : Demand) (t : Ticket) :
    authority d t = true ↔ d.live ∧ d.present ∧ d.running ∧ d.inside ∧
      d.active = t ∧ t.book = d.book ∧ t.generation = d.generation := by
  simp [authority, and_assoc]

inductive Job where | issued | success | failure | cancelled
inductive Slot where | running | wanted | ready | failed
  deriving DecidableEq

-- Semantic effects after physical job identity was checked by the owner.
def finish (d : Demand) (t : Ticket) (job : Job) : Slot × Bool :=
  if authority d t then
    match job with
    | .issued => (.wanted, false)
    | .success => (.ready, true)
    | .failure => (.failed, false)
    | .cancelled => (.running, false)
  else (.running, false)

theorem stale (d : Demand) (t : Ticket) (job : Job) (h : authority d t = false) :
    finish d t job = (.running, false) := by simp [finish, h]

theorem stale_conditions (d : Demand) (t : Ticket) (job : Job)
    (h : d.live = false ∨ d.present = false ∨ d.active.attempt ≠ t.attempt ∨
         t.generation < d.generation) : finish d t job = (.running, false) := by
  apply stale
  by_cases a : authority d t = true
  · obtain ⟨live, present, _, _, eq, _, gen⟩ := (authority_spec ..).mp a
    subst t
    simp [live, present, gen] at h
  · exact Bool.eq_false_iff.mpr a

theorem abandon (d : Demand) (t : Ticket) (job : Job) :
    finish d t job = (.wanted, false) ↔ authority d t = true ∧ job = .issued := by
  cases job <;> unfold finish <;> split <;> simp_all

theorem revoked_before_signal (d : Demand) (t : Ticket) :
    authority {d with present := false} t = false := by simp [authority]

theorem extent_spec (off len endPos : UInt64) :
    (off ≤ endPos ∧ len ≤ endPos - off) ↔ off.toNat + len.toNat ≤ endPos.toNat := by
  by_cases h : off ≤ endPos
  · rw [UInt64.le_iff_toNat_le (a := len), UInt64.toNat_sub_of_le endPos off h]
    have := UInt64.le_iff_toNat_le.mp h
    simp only [h, true_and]
    omega
  · have bound := mt UInt64.le_iff_toNat_le.mpr h
    simp only [h, false_and, false_iff]
    omega

theorem fresh_or_max (n : UInt64) :
    issue n.toNat (2^64 - 1) =
    if n = UInt64.ofNat (2^64 - 1) then (n.toNat, false) else ((n + 1).toNat, true) := by
  unfold issue
  have bound := n.toNat_lt
  simp only [← UInt64.toNat_inj, UInt64.toNat_add]
  have hm : (UInt64.ofNat (2^64 - 1)).toNat = 2^64 - 1 := by decide
  rw [hm]
  split <;> split <;> first | rfl | omega | simp <;> omega

theorem publish_iff (d : Demand) (t : Ticket) (job : Job) :
    (finish d t job).2 = true ↔ authority d t = true ∧ job = .success := by
  cases job <;> unfold finish <;> split <;> simp_all

-- Semantic payload, final title and line hints are one resident unit. The owner
-- replaces all of them on an authoritative success and none of them otherwise.
structure Resident where
  payload : Nat
  title : Nat
  lines : Nat
  deriving DecidableEq

def install (d : Demand) (t : Ticket) (job : Job) (incoming current : Resident) : Resident :=
  if (finish d t job).2 then incoming else current

-- Production decision after the physical job was consumed: install only when
-- the ticket is authoritative, the job was not abandoned and it did not fail.
def publishes (accepted dropped failed : Bool) : Bool := accepted && !dropped && !failed

theorem publishes_spec (a d f : Bool) :
    publishes a d f = true ↔ a = true ∧ d = false ∧ f = false := by
  cases a <;> cases d <;> cases f <;> simp [publishes]

theorem rejected_preserves (d : Demand) (t : Ticket) (job : Job) (incoming current : Resident)
    (h : authority d t = false) : install d t job incoming current = current := by
  simp [install, finish, h]

theorem rejected_keeps_all (d : Demand) (t : Ticket) (job : Job) (incoming current : Resident)
    (h : authority d t = false) :
    (install d t job incoming current).payload = current.payload ∧
    (install d t job incoming current).title = current.title ∧
    (install d t job incoming current).lines = current.lines := by
  rw [rejected_preserves d t job incoming current h]
  exact ⟨rfl, rfl, rfl⟩

theorem nonsuccess_preserves (d : Demand) (t : Ticket) (job : Job) (incoming current : Resident)
    (h : job ≠ .success) : install d t job incoming current = current := by
  have p : ¬ (finish d t job).2 = true := fun p => h ((publish_iff d t job).mp p).2
  simp [install, p]

theorem install_spec (d : Demand) (t : Ticket) (job : Job) (incoming current : Resident) :
    (install d t job incoming current = incoming ∧ (authority d t = true ∧ job = .success)) ∨
    (install d t job incoming current = current ∧ ¬ (authority d t = true ∧ job = .success)) := by
  have h := publish_iff d t job
  by_cases p : (finish d t job).2 = true
  · exact Or.inl ⟨by simp [install, p], h.mp p⟩
  · exact Or.inr ⟨by simp [install, p], fun q => p (h.mpr q)⟩

-- Cover selection. A candidate is (rank, member) in manifest order. Rank 0
-- and ranks above 3 are not eligible. Tiers are scanned in rank order and a
-- member already offered is never offered again.
def rank (legacy hint image : Bool) : Nat :=
  if legacy then 1 else if hint then 2 else if image then 3 else 0

theorem rank_spec (l h i : Bool) :
    (rank l h i = 0 ↔ l = false ∧ h = false ∧ i = false) ∧ (l = true → rank l h i = 1) := by
  cases l <;> cases h <;> cases i <;> simp [rank]

def tier (t : Nat) (xs : List (Nat × Nat)) : List (Nat × Nat) :=
  xs.filter (fun p => p.1 == t)

def stream (xs : List (Nat × Nat)) : List (Nat × Nat) := tier 1 xs ++ tier 2 xs ++ tier 3 xs

def dedup (seen : List Nat) : List (Nat × Nat) → List (Nat × Nat)
  | [] => []
  | (r, m) :: rest =>
    if m ∈ seen then dedup seen rest else (r, m) :: dedup (m :: seen) rest

def cover (xs : List (Nat × Nat)) : List (Nat × Nat) := dedup [] (stream xs)

theorem tier_mem (t : Nat) (xs : List (Nat × Nat)) (p : Nat × Nat) :
    p ∈ tier t xs ↔ p ∈ xs ∧ p.1 = t := by
  simp only [tier, List.mem_filter, beq_iff_eq]

theorem stream_mem (xs : List (Nat × Nat)) (p : Nat × Nat) :
    p ∈ stream xs ↔ p ∈ xs ∧ 1 ≤ p.1 ∧ p.1 ≤ 3 := by
  simp only [stream, List.mem_append, tier_mem]
  constructor
  · rintro ((⟨h, e⟩ | ⟨h, e⟩) | ⟨h, e⟩)
    · exact ⟨h, by omega, by omega⟩
    · exact ⟨h, by omega, by omega⟩
    · exact ⟨h, by omega, by omega⟩
  · rintro ⟨h, lo, hi⟩
    have three : p.1 = 1 ∨ p.1 = 2 ∨ p.1 = 3 := by omega
    rcases three with e | e | e
    · exact Or.inl (Or.inl ⟨h, e⟩)
    · exact Or.inl (Or.inr ⟨h, e⟩)
    · exact Or.inr ⟨h, e⟩

theorem same_rank (t : Nat) (l : List (Nat × Nat)) :
    (∀ p ∈ l, p.1 = t) → l.Pairwise (fun a b => a.1 ≤ b.1) := by
  induction l with
  | nil => intro _; exact List.Pairwise.nil
  | cons q rest ih =>
    intro h
    refine List.Pairwise.cons ?_ (ih (fun p hp => h p (by simp [hp])))
    intro b hb
    have hq : q.1 = t := h q (by simp)
    have hb' : b.1 = t := h b (by simp [hb])
    show q.1 ≤ b.1
    omega

theorem stream_sorted (xs : List (Nat × Nat)) :
    (stream xs).Pairwise (fun a b => a.1 ≤ b.1) := by
  unfold stream
  rw [List.pairwise_append, List.pairwise_append]
  refine ⟨⟨?_, ?_, ?_⟩, ?_, ?_⟩
  · exact same_rank 1 _ (fun p hp => ((tier_mem 1 xs p).mp hp).2)
  · exact same_rank 2 _ (fun p hp => ((tier_mem 2 xs p).mp hp).2)
  · intro a ha b hb
    have h1 := ((tier_mem 1 xs a).mp ha).2
    have h2 := ((tier_mem 2 xs b).mp hb).2
    show a.1 ≤ b.1
    omega
  · exact same_rank 3 _ (fun p hp => ((tier_mem 3 xs p).mp hp).2)
  · intro a ha b hb
    have h3 := ((tier_mem 3 xs b).mp hb).2
    show a.1 ≤ b.1
    rcases List.mem_append.mp ha with h | h
    · have h1 := ((tier_mem 1 xs a).mp h).2
      omega
    · have h2 := ((tier_mem 2 xs a).mp h).2
      omega

theorem dedup_seen (seen : List Nat) (r m : Nat) (rest : List (Nat × Nat)) (h : m ∈ seen) :
    dedup seen ((r, m) :: rest) = dedup seen rest := by
  simp [dedup, h]

theorem dedup_new (seen : List Nat) (r m : Nat) (rest : List (Nat × Nat)) (h : m ∉ seen) :
    dedup seen ((r, m) :: rest) = (r, m) :: dedup (m :: seen) rest := by
  simp [dedup, h]

theorem dedup_sublist (xs : List (Nat × Nat)) :
    ∀ seen : List Nat, (dedup seen xs).Sublist xs := by
  induction xs with
  | nil => intro seen; simp [dedup]
  | cons q rest ih =>
    intro seen
    obtain ⟨r, m⟩ := q
    by_cases hm : m ∈ seen
    · rw [dedup_seen seen r m rest hm]
      exact (ih seen).cons _
    · rw [dedup_new seen r m rest hm]
      exact List.Sublist.cons_cons _ (ih (m :: seen))

theorem dedup_sub (xs : List (Nat × Nat)) :
    ∀ (seen : List Nat) (p : Nat × Nat), p ∈ dedup seen xs → p ∈ xs ∧ p.2 ∉ seen := by
  induction xs with
  | nil => intro seen p h; simp [dedup] at h
  | cons q rest ih =>
    intro seen p h
    obtain ⟨r, m⟩ := q
    by_cases hm : m ∈ seen
    · rw [dedup_seen seen r m rest hm] at h
      obtain ⟨a, b⟩ := ih seen p h
      exact ⟨List.mem_cons_of_mem _ a, b⟩
    · rw [dedup_new seen r m rest hm] at h
      rcases List.mem_cons.mp h with e | h2
      · subst e
        exact ⟨by simp, hm⟩
      · obtain ⟨a, b⟩ := ih (m :: seen) p h2
        exact ⟨List.mem_cons_of_mem _ a, fun hp => b (List.mem_cons_of_mem _ hp)⟩

theorem dedup_nodup (xs : List (Nat × Nat)) :
    ∀ seen : List Nat, ((dedup seen xs).map Prod.snd).Nodup := by
  induction xs with
  | nil => intro seen; simp [dedup]
  | cons q rest ih =>
    intro seen
    obtain ⟨r, m⟩ := q
    by_cases hm : m ∈ seen
    · rw [dedup_seen seen r m rest hm]
      exact ih seen
    · rw [dedup_new seen r m rest hm, List.map_cons, List.nodup_cons]
      refine ⟨?_, ih (m :: seen)⟩
      intro hmem
      obtain ⟨p, hp, e⟩ := List.mem_map.mp hmem
      have notin := (dedup_sub rest (m :: seen) p hp).2
      apply notin
      rw [e]
      simp

theorem dedup_complete (m : Nat) (xs : List (Nat × Nat)) :
    ∀ seen : List Nat, m ∉ seen → (∃ r, (r, m) ∈ xs) → ∃ r, (r, m) ∈ dedup seen xs := by
  induction xs with
  | nil => intro seen _ h; simp at h
  | cons q rest ih =>
    intro seen hm h
    obtain ⟨a, b⟩ := q
    obtain ⟨r, hr⟩ := h
    by_cases hb : b ∈ seen
    · rw [dedup_seen seen a b rest hb]
      rcases List.mem_cons.mp hr with e | h2
      · exfalso
        have hmb : m = b := (Prod.mk.inj e).2
        apply hm
        rw [hmb]
        exact hb
      · exact ih seen hm ⟨r, h2⟩
    · rw [dedup_new seen a b rest hb]
      by_cases hmb : m = b
      · exact ⟨a, by subst hmb; simp⟩
      · rcases List.mem_cons.mp hr with e | h2
        · exfalso
          exact hmb (Prod.mk.inj e).2
        · obtain ⟨r', hr'⟩ := ih (b :: seen) (by simp [hmb, hm]) ⟨r, h2⟩
          exact ⟨r', List.mem_cons_of_mem _ hr'⟩

theorem dedup_min (r m : Nat) (xs : List (Nat × Nat)) :
    ∀ seen : List Nat, xs.Pairwise (fun a b => a.1 ≤ b.1) →
      (r, m) ∈ dedup seen xs → ∀ r', (r', m) ∈ xs → r ≤ r' := by
  induction xs with
  | nil => intro seen _ h; simp [dedup] at h
  | cons q rest ih =>
    intro seen sorted h r' hr'
    obtain ⟨a, b⟩ := q
    obtain ⟨head, tail⟩ := List.pairwise_cons.mp sorted
    by_cases hb : b ∈ seen
    · rw [dedup_seen seen a b rest hb] at h
      rcases List.mem_cons.mp hr' with e | h2
      · exfalso
        have hmb : m = b := (Prod.mk.inj e).2
        have notin := (dedup_sub rest seen (r, m) h).2
        apply notin
        show m ∈ seen
        rw [hmb]
        exact hb
      · exact ih seen tail h r' h2
    · rw [dedup_new seen a b rest hb] at h
      rcases List.mem_cons.mp h with e | h1
      · have hra : r = a := (Prod.mk.inj e).1
        rcases List.mem_cons.mp hr' with e' | h2
        · have hr'a : r' = a := (Prod.mk.inj e').1
          omega
        · have h3 : a ≤ r' := head (r', m) h2
          omega
      · rcases List.mem_cons.mp hr' with e' | h2
        · exfalso
          have hmb : m = b := (Prod.mk.inj e').2
          have notin := (dedup_sub rest (b :: seen) (r, m) h1).2
          apply notin
          show m ∈ b :: seen
          rw [hmb]
          simp
        · exact ih (b :: seen) tail h1 r' h2

theorem cover_nodup (xs : List (Nat × Nat)) : ((cover xs).map Prod.snd).Nodup := by
  unfold cover
  exact dedup_nodup (stream xs) []

theorem cover_exact (xs : List (Nat × Nat)) (m : Nat) :
    m ∈ (cover xs).map Prod.snd ↔ ∃ r, (r, m) ∈ xs ∧ 1 ≤ r ∧ r ≤ 3 := by
  unfold cover
  constructor
  · intro h
    obtain ⟨⟨r, m'⟩, hp, e⟩ := List.mem_map.mp h
    have e' : m' = m := e
    have inStream := (dedup_sub (stream xs) [] (r, m') hp).1
    obtain ⟨hx, lo, hi⟩ := (stream_mem xs (r, m')).mp inStream
    rw [e'] at hx
    exact ⟨r, hx, lo, hi⟩
  · rintro ⟨r, hx, lo, hi⟩
    have inStream : (r, m) ∈ stream xs := (stream_mem xs (r, m)).mpr ⟨hx, lo, hi⟩
    obtain ⟨r', hr'⟩ := dedup_complete m (stream xs) [] (by simp) ⟨r, inStream⟩
    exact List.mem_map.mpr ⟨(r', m), hr', rfl⟩

theorem cover_min_rank (xs : List (Nat × Nat)) (r m : Nat) (h : (r, m) ∈ cover xs) :
    (r, m) ∈ xs ∧ 1 ≤ r ∧ r ≤ 3 ∧ ∀ r', (r', m) ∈ xs → 1 ≤ r' → r' ≤ 3 → r ≤ r' := by
  unfold cover at h
  have inStream := (dedup_sub (stream xs) [] (r, m) h).1
  obtain ⟨hx, lo, hi⟩ := (stream_mem xs (r, m)).mp inStream
  refine ⟨hx, lo, hi, ?_⟩
  intro r' hr' lo' hi'
  have s : (r', m) ∈ stream xs := (stream_mem xs (r', m)).mpr ⟨hr', lo', hi'⟩
  exact dedup_min r m (stream xs) [] (stream_sorted xs) h r' s

theorem cover_sorted (xs : List (Nat × Nat)) :
    (cover xs).Pairwise (fun a b => a.1 ≤ b.1) :=
  List.Pairwise.sublist (dedup_sublist (stream xs) []) (stream_sorted xs)
end EpubPolicy
