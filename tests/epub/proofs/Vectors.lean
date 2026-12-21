import EpubPolicy
open EpubPolicy

def main : IO Unit := do
  let big := 2^64 - 1
  let vals : List Nat := [0,1,2,3,2^32-1,big-1,big]
  for a in vals do
    for b in vals do
      let (next, issued) := issue a b
      IO.println s!"i {a} {b} {next} {issued}"
      for c in vals do
        let (used, ok) := charge a b c
        IO.println s!"c {a} {b} {c} {used} {ok} {decide (a+b ≤ c)} {productFits a b c}"
  let small := List.range 9 ++ [2^32-2,2^32-1]
  for n in small do
    for f in small do
      let (lo, hi, ok) := window f n
      IO.println s!"w {n} {f} {lo} {hi} {ok}"
  for flags in [:16] do
    for diff in [:7] do
      let t : Ticket := ⟨big,2,3,4⟩
      let a : Ticket := ⟨if diff == 1 then 0 else big, if diff == 2 then 0 else 2,
                         if diff == 3 then 0 else 3, if diff == 4 then 0 else 4⟩
      let d : Demand := ⟨flags.testBit 0,flags.testBit 1,flags.testBit 2,flags.testBit 3,
                         if diff == 5 then 0 else big, if diff == 6 then 0 else 2,a⟩
      IO.println s!"t {flags} {diff} {authority d t}"
  for a in [false, true] do
    for d in [false, true] do
      for f in [false, true] do
        IO.println s!"p {a} {d} {f} {publishes a d f}"
