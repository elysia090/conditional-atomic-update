import Lean.Elab.Tactic.Omega

namespace ConditionalUpdate

def update (s x : Nat) : Bool × Nat :=
  if x ≤ s then (true, s - x) else (false, s)

-- H is the complemented W-bit balance, with B = 2^W in the implementation.
theorem complement_step (B s x : Nat) (hs : s < B) :
    let H := B - 1 - s
    (decide (H + x < B), if H + x < B then H + x else H) =
      ((update s x).1, B - 1 - (update s x).2) := by
  dsimp
  by_cases accept : x ≤ s
  · have fit : B - 1 - s + x < B := by omega
    simp [update, accept, fit]
    omega
  · have overflow : ¬ (B - 1 - s + x < B) := by omega
    simp [update, accept, overflow]

theorem accepted_zero (s : Nat) : update s 0 = (true, s) := by
  simp [update]

-- The evaluated branches are alternatives for the same forwarded operand.
-- Moving the selector changes dependency placement, not the update.
theorem select_before_or_after {S T : Type} (eval : S → T)
    (hot : Bool) (latest cold : S) :
    eval (if hot then latest else cold) =
      (if hot then eval latest else eval cold) := by
  cases hot <;> rfl

def applyOne {K R : Type} [DecidableEq K] (mem : K → R) (w : K × R) :
    K → R := fun k => if k = w.1 then w.2 else mem k

def replay {K R : Type} [DecidableEq K] (mem : K → R) (ws : List (K × R)) :
    K → R := ws.foldl applyOne mem

def newest {K R : Type} [DecidableEq K] (k : K) : List (K × R) → Option R
  | [] => none
  | w :: ws => (newest k ws).or (if k = w.1 then some w.2 else none)

theorem forwarding {K R : Type} [DecidableEq K] (mem : K → R)
    (ws : List (K × R)) (k : K) :
    replay mem ws k = (newest k ws).getD (mem k) := by
  induction ws generalizing mem with
  | nil => rfl
  | cons w rest ih =>
    change replay (applyOne mem w) rest k = _
    rw [ih]
    cases h : newest k rest <;> simp only [newest, h] <;>
      by_cases e : k = w.1 <;> simp [applyOne, e]

theorem overlap_unobservable {K R : Type} [DecidableEq K] (k : K)
    (w : K × R) (later : List (K × R)) (h : k = w.1)
    (m₁ m₂ : K → R) : replay m₁ (w :: later) k = replay m₂ (w :: later) k := by
  rw [forwarding, forwarding]
  cases e : newest k later <;> simp only [newest, e] <;> simp [h]

end ConditionalUpdate
