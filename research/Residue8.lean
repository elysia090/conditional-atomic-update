import Lean.Elab.Tactic.Omega

namespace Residue8

def decode (d u : Nat) : Nat := (d + 256 - u) % 256

def zeroIn (d u t : Nat) : Nat := (d + 512 - (t + u)) % 256

abbrev generate (d u t : Nat) : Prop := d < t + u ∧ ¬ (u = 1 ∧ d = 0)

theorem residue_correct (d u t : Nat) (hd : d < 256) (hu : u ≤ 1)
    (ht : t < 256) :
    zeroIn d u t = (decode d u + 256 - t) % 256 := by
  unfold zeroIn decode
  omega

theorem prefix_correct (d u t c : Nat) (hd : d < 256) (hu : u ≤ 1)
    (ht : t < 256) (hc : c ≤ 1) :
    (generate d u t ∨ (zeroIn d u t = 0 ∧ c = 1)) ↔ decode d u < t + c := by
  unfold generate zeroIn decode
  omega

theorem digit_balance (d u t c : Nat) (hd : d < 256) (hu : u ≤ 1)
    (ht : t < 256) (hc : c ≤ 1) :
    decode d u +
      256 * (if generate d u t ∨ (zeroIn d u t = 0 ∧ c = 1) then 1 else 0) =
    t + c + decode (zeroIn d u t) c := by
  have e := prefix_correct d u t c hd hu ht hc
  by_cases b : generate d u t ∨ (zeroIn d u t = 0 ∧ c = 1)
  · have hb := e.mp b
    simp only [if_pos b, Nat.mul_one]
    unfold decode zeroIn at *
    omega
  · have hb : ¬ decode d u < t + c := fun h => b (e.mpr h)
    simp only [if_neg b, Nat.mul_zero, Nat.add_zero]
    unfold decode zeroIn at *
    omega

structure Transfer where
  g : Bool
  p : Bool

def Transfer.eval (a : Transfer) (c : Bool) := a.g || (a.p && c)

def Transfer.compose (high low : Transfer) : Transfer :=
  ⟨high.g || (high.p && low.g), high.p && low.p⟩

theorem prefix_compose (high low : Transfer) (c : Bool) :
    (high.compose low).eval c = high.eval (low.eval c) := by
  rcases high with ⟨hg, hp⟩
  rcases low with ⟨lg, lp⟩
  cases hg <;> cases hp <;> cases lg <;> cases lp <;> cases c <;> rfl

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

def pair (s x y : Nat) : Bool × Bool × Nat :=
  if x + y ≤ s then (true, true, s - (x + y))
  else if x ≤ s then (true, false, s - x)
  else if y ≤ s then (false, true, s - y)
  else (false, false, s)

theorem pair_correct (s x y : Nat) :
    pair s x y = ((update s x).1,
      (update (update s x).2 y).1, (update (update s x).2 y).2) := by
  unfold pair update
  by_cases h : x + y ≤ s
  · have hx : x ≤ s := by omega
    have hy : y ≤ s - x := by omega
    simp [h, hx, hy]
    omega
  · by_cases hx : x ≤ s
    · have hy : ¬ y ≤ s - x := by omega
      simp [h, hx, hy]
    · simp [h, hx]
      split <;> rfl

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

end Residue8
