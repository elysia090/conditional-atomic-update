import Lean.Elab.Tactic.Omega

namespace ConditionalUpdate

def update (s x : Nat) : Bool × Nat :=
  if x ≤ s then (true, s - x) else (false, s)

theorem balance_identifiable (s t : Nat)
    (h : ∀ x, (update s x).1 = (update t x).1) : s = t := by
  have le1 : s ≤ t := by
    by_cases hn : s ≤ t
    · exact hn
    · have bad := h s
      simp [update, hn] at bad
  have le2 : t ≤ s := by
    by_cases hn : t ≤ s
    · exact hn
    · have bad := h t
      simp [update, hn] at bad
  exact Nat.le_antisymm le1 le2

-- A representation cannot discard logical state by relocating storage to
-- a different stage: the entire physical encoding must be injective.
theorem initial_encoding_injective {K R : Type} (encode : (K → Nat) → R)
    (answer : R → K → Nat → Bool)
    (exactness : ∀ m k x, answer (encode m) k x = (update (m k) x).1)
    {m n : K → Nat} (e : encode m = encode n) : m = n := by
  funext k
  apply balance_identifiable
  intro x
  rw [← exactness m, ← exactness n, e]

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
