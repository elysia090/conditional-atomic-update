import Lean.Elab.Tactic.Omega

namespace Native

def index (a b c d : Bool) : Nat :=
  a.toNat + 2*b.toNat + 4*c.toNat + 8*d.toNat

def lut (table : Nat) (a b c d : Bool) : Bool :=
  table.testBit (index a b c d)

def table (f : Bool → Bool → Bool → Bool → Bool) : Nat :=
  (List.range 16).foldl (fun t i =>
    if f (i.testBit 0) (i.testBit 1) (i.testBit 2) (i.testBit 3)
    then t + 2^i else t) 0

def propagate (a older raw selectOlder : Bool) : Bool :=
  xor a (if selectOlder then older else raw)

theorem propagation_table : table propagate = 0x665a := by decide

theorem data_half (a older raw selectOlder carry : Bool) :
    let word := if selectOlder then older else raw
    let p := lut 0x665a a older raw selectOlder
    let cofactor := lut 0x665a a older false false
    (xor p carry, if p then carry else cofactor) =
      (xor (xor a word) carry, (a && word) || ((xor a word) && carry)) := by
  cases a <;> cases older <;> cases raw <;> cases selectOlder <;> cases carry <;> decide

-- The one-bit observable sum forces P; a generate entry is forced only
-- on the !P cofactor. This is uniqueness in the given native cell, not
-- uniqueness of a circuit or of its physical placement.
theorem half_forced (a word p g : Bool)
    (implements : ∀ cin, (xor p cin, if p then cin else g) =
      (xor (xor a word) cin, (a && word) || ((xor a word) && cin))) :
    p = xor a word ∧ (p = false → g = a) := by
  have at_zero := implements false
  cases a <;> cases word <;> cases p <;> cases g <;> simp_all

theorem propagation_table_forced (p : Bool → Bool → Bool → Bool → Bool)
    (sum_at_zero : ∀ a older raw d, p a older raw d =
      xor a (if d then older else raw)) : table p = 0x665a := by
  have equal : p = propagate := by funext a o r d; exact sum_at_zero a o r d
  rw [equal, propagation_table]

theorem pair_table :
    table (fun a b c d => (a==b) && (c==d)) = 0x9009 := by decide

theorem qualified_last_table :
    table (fun a b c d => (a==b) && c && d) = 0x9000 := by decide

theorem and4_table :
    table (fun a b c d => a && b && c && d) = 0x8000 := by decide

-- Cut scope: 28 essential input vertices, g single-output LUT4 vertices,
-- the live cone connected to one remote output (choose a used outgoing
-- arc for each vertex except the output), and no additional hard cells.
theorem eq13_gate_bound (g edges : Nat)
    (connected : 28 + g ≤ edges + 1) (fanin : edges ≤ 4*g) : 9 ≤ g := by omega

#print axioms propagation_table
#print axioms data_half
#print axioms half_forced
#print axioms propagation_table_forced
#print axioms eq13_gate_bound

-- A common one-step observer returns the low word and the no-overflow result.
def observe (w state amount : Nat) : Nat × Bool :=
  ((state + amount) % 2^w, decide (state + amount < 2^w))

theorem forwarding_order (w amount raw older latest : Nat) (haveOlder hot : Bool) :
    observe w (if hot then latest else if haveOlder then older else raw) amount =
    (if hot then observe w latest amount
     else observe w (if haveOlder then older else raw) amount) := by
  cases hot <;> rfl

-- Cut inputs: amount, hot tag, latest, older tag, older, raw.
-- Each listed witness changes only the corresponding dimension and changes P.
def selectedPropagate (x : Nat) : Bool :=
  xor (x.testBit 0)
    (if x.testBit 1 then x.testBit 2
     else if x.testBit 3 then x.testBit 4 else x.testBit 5)

def essentialWitnesses : List (Nat × Nat) :=
  [(0,0),(1,4),(2,2),(3,16),(4,8),(5,0)]

def witnessEssential (j x : Nat) : Bool :=
  let y := x ^^^ (2^j)
  (selectedPropagate x != selectedPropagate y) &&
  ((List.range 6).all fun i => (i == j) || (x.testBit i == y.testBit i))

theorem selected_propagate_six_essential :
    essentialWitnesses.map (fun (j,x) => witnessEssential j x) =
    [true,true,true,true,true,true] := by decide

#print axioms forwarding_order
#print axioms selected_propagate_six_essential

end Native
