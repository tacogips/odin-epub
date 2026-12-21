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
end EpubPolicy
