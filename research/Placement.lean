import Lean.Elab.Tactic.Omega

namespace Placement

/-- A witness is one complete placed, pinned, and routed implementation.
    The device legality and symmetry obligations are supplied by the instance. -/
structure Problem (W P : Type) where
  legal : W → Prop
  place : W → P
  periodPs : W → Nat
  pipCount : W → Nat
  deviceSymmetry : (P → P) → (W → W) → Prop

/-- No assumed coordinate symmetry: a generator must prove its device and
    domain conditions, plus the action and its inverse on witnesses. -/
structure VerifiedSymmetry {W P : Type} (m : Problem W P) where
  onPlace : P → P
  undoPlace : P → P
  onWitness : W → W
  undoWitness : W → W
  placeLeft : ∀ p, undoPlace (onPlace p) = p
  placeRight : ∀ p, onPlace (undoPlace p) = p
  witnessLeft : ∀ w, undoWitness (onWitness w) = w
  witnessRight : ∀ w, onWitness (undoWitness w) = w
  mapsPlace : ∀ w, m.place (onWitness w) = onPlace (m.place w)
  preservesLegal : ∀ w, m.legal (onWitness w) ↔ m.legal w
  preservesCost : ∀ w, m.periodPs (onWitness w) = m.periodPs w ∧
    m.pipCount (onWitness w) = m.pipCount w
  deviceProof : m.deviceSymmetry onPlace onWitness

/-- Equivalence generated only by explicitly approved, verified device actions. -/
inductive Orbit {W P : Type} (m : Problem W P) (approved : VerifiedSymmetry m → Prop) :
    P → P → Prop
  | refl (p : P) : Orbit m approved p p
  | step (a : VerifiedSymmetry m) (p : P) : approved a → Orbit m approved p (a.onPlace p)
  | symm {p q : P} : Orbit m approved p q → Orbit m approved q p
  | trans {p q r : P} : Orbit m approved p q → Orbit m approved q r → Orbit m approved p r

theorem labeled_orbit {W P : Type} (m : Problem W P) (p q : P) :
    Orbit m (fun _ => False) p q ↔ p = q := by
  constructor
  · intro h
    induction h with
    | refl => rfl
    | step _ _ h => exact False.elim h
    | symm _ ih => exact ih.symm
    | trans _ _ i j => exact i.trans j
  · rintro rfl
    exact .refl _

def TimingUnique {W P : Type} (m : Problem W P) (inDomain : W → Prop)
    (approved : VerifiedSymmetry m → Prop) (best : W) : Prop :=
  inDomain best ∧
  (∀ w, inDomain w → m.periodPs best ≤ m.periodPs w) ∧
  (∀ w, inDomain w → m.periodPs w = m.periodPs best →
    Orbit m approved (m.place best) (m.place w))

def QueryCertificate {W P : Type} (m : Problem W P) (inDomain : W → Prop)
    (approved : VerifiedSymmetry m → Prop) (best : W) : Prop :=
  inDomain best ∧
  (¬ ∃ w, inDomain w ∧ m.periodPs w < m.periodPs best) ∧
  (¬ ∃ w, inDomain w ∧ m.periodPs w ≤ m.periodPs best ∧
    ¬ Orbit m approved (m.place best) (m.place w))

/-- Both solver queries must fail, and the incumbent must itself be feasible. -/
theorem timing_unique_iff_queries {W P : Type} (m : Problem W P)
    (inDomain : W → Prop) (approved : VerifiedSymmetry m → Prop) (best : W) :
    TimingUnique m inDomain approved best ↔ QueryCertificate m inDomain approved best := by
  classical
  constructor
  · rintro ⟨valid, least, unique⟩
    refine ⟨valid, ?_, ?_⟩
    · rintro ⟨w, hw, better⟩
      exact Nat.not_lt_of_ge (least w hw) better
    · rintro ⟨w, hw, notWorse, different⟩
      exact different (unique w hw (Nat.le_antisymm notWorse (least w hw)))
  · rintro ⟨valid, noBetter, noOther⟩
    refine ⟨valid, ?_, ?_⟩
    · intro w hw
      exact Nat.le_of_not_lt (fun faster => noBetter ⟨w, hw, faster⟩)
    · intro w hw equalTime
      by_cases same : Orbit m approved (m.place best) (m.place w)
      · exact same
      · exact False.elim (noOther ⟨w, hw, Nat.le_of_eq equalTime, same⟩)

/-- Finite enumeration transfers to the physical domain only with both coverage
    directions; having a list of samples is not enough. -/
theorem physical_iff_complete_menu {W P : Type} (m : Problem W P)
    (menu : List W) (complete : ∀ w, w ∈ menu ↔ m.legal w)
    (approved : VerifiedSymmetry m → Prop) (best : W) :
    TimingUnique m m.legal approved best ↔ QueryCertificate m (· ∈ menu) approved best := by
  have domains : (· ∈ menu) = m.legal :=
    funext (fun w => propext (complete w))
  rw [domains]
  exact timing_unique_iff_queries m m.legal approved best

structure Key where
  period : Nat
  pips : Nat
  rank : Nat
  deriving DecidableEq, Repr

/-- No limits or overflow assumptions on the lexicographic cost. -/
def Key.le (a b : Key) : Prop :=
  a.period < b.period ∨ a.period = b.period ∧
    (a.pips < b.pips ∨ a.pips = b.pips ∧ a.rank ≤ b.rank)

instance (a b : Key) : Decidable (a.le b) := by
  unfold Key.le
  infer_instance

theorem Key.refl (a : Key) : a.le a := by
  unfold Key.le
  omega

theorem Key.total (a b : Key) : a.le b ∨ b.le a := by
  unfold Key.le
  omega

theorem Key.trans {a b c : Key} (hab : a.le b) (hbc : b.le c) : a.le c := by
  unfold Key.le at *
  omega

theorem Key.period_le {a b : Key} (h : a.le b) : a.period ≤ b.period := by
  unfold Key.le at h
  omega

theorem Key.rank_eq {a b : Key} (hab : a.le b) (hba : b.le a) : a.rank = b.rank := by
  unfold Key.le at *
  omega

def objective {W P : Type} (m : Problem W P) (rank : P → Nat) (w : W) : Key :=
  ⟨m.periodPs w, m.pipCount w, rank (m.place w)⟩

/-- Deterministic finite selection. Witness/route tie order is immaterial to
    the selected placement by canonical_placement_unique. -/
def select {W : Type} (key : W → Key) : List W → Option W
  | [] => none
  | w :: rest =>
    match select key rest with
    | none => some w
    | some b => some (if (key w).le (key b) then w else b)

theorem select_none_iff {W : Type} (key : W → Key) (menu : List W) :
    select key menu = none ↔ menu = [] := by
  cases menu with
  | nil => simp [select]
  | cons w rest =>
    cases h : select key rest <;> simp [select, h]

theorem select_minimizes {W : Type} (key : W → Key) (menu : List W)
    (best : W) (chosen : select key menu = some best) :
    best ∈ menu ∧ ∀ w ∈ menu, (key best).le (key w) := by
  induction menu generalizing best with
  | nil => simp [select] at chosen
  | cons w rest ih =>
    cases h : select key rest with
    | none =>
      have empty := (select_none_iff key rest).mp h
      subst rest
      simp [select] at chosen
      subst best
      refine ⟨by simp, ?_⟩
      intro x hx
      have eq : x = w := by simpa using hx
      exact eq ▸ Key.refl _
    | some b =>
      have hb := ih b h
      by_cases wins : (key w).le (key b)
      · simp [select, h, wins] at chosen
        subst best
        refine ⟨by simp, ?_⟩
        intro x hx
        rcases List.mem_cons.mp hx with eq | hx
        · exact eq ▸ Key.refl _
        · exact Key.trans wins (hb.2 x hx)
      · simp [select, h, wins] at chosen
        subst best
        refine ⟨List.mem_cons.mpr (.inr hb.1), ?_⟩
        intro x hx
        rcases List.mem_cons.mp hx with eq | hx
        · exact eq ▸ ((Key.total (key w) (key b)).resolve_left wins)
        · exact hb.2 x hx

theorem canonical_placement_unique {W P : Type} (m : Problem W P) (rank : P → Nat)
    (rankInjective : Function.Injective rank) (menu₁ menu₂ : List W)
    (sameMembers : ∀ w, w ∈ menu₁ ↔ w ∈ menu₂)
    (a b : W) (ha : select (objective m rank) menu₁ = some a)
    (hb : select (objective m rank) menu₂ = some b) :
    m.place a = m.place b := by
  have sa := select_minimizes (objective m rank) menu₁ a ha
  have sb := select_minimizes (objective m rank) menu₂ b hb
  exact rankInjective (Key.rank_eq
    (sa.2 b ((sameMembers b).mpr sb.1)) (sb.2 a ((sameMembers a).mp sa.1)))

def canonicalPlacement {W P : Type} (m : Problem W P) (rank : P → Nat)
    (menu : List W) : Option P :=
  (select (objective m rank) menu).map m.place

/-- Even reversing or repeating routes cannot change the canonical placement. -/
theorem canonical_placement_depends_on_members {W P : Type} (m : Problem W P)
    (rank : P → Nat) (injective : Function.Injective rank) (menu₁ menu₂ : List W)
    (sameMembers : ∀ w, w ∈ menu₁ ↔ w ∈ menu₂) :
    canonicalPlacement m rank menu₁ = canonicalPlacement m rank menu₂ := by
  cases h₁ : select (objective m rank) menu₁ with
  | none =>
    cases h₂ : select (objective m rank) menu₂ with
    | none => simp [canonicalPlacement, h₁, h₂]
    | some b =>
      have empty := (select_none_iff (objective m rank) menu₁).mp h₁
      have hb := (select_minimizes (objective m rank) menu₂ b h₂).1
      have impossible := (sameMembers b).mpr hb
      simp [empty] at impossible
  | some a =>
    cases h₂ : select (objective m rank) menu₂ with
    | none =>
      have empty := (select_none_iff (objective m rank) menu₂).mp h₂
      have ha := (select_minimizes (objective m rank) menu₁ a h₁).1
      have impossible := (sameMembers a).mp ha
      simp [empty] at impossible
    | some b =>
      have p := canonical_placement_unique m rank injective menu₁ menu₂ sameMembers a b h₁ h₂
      simp [canonicalPlacement, h₁, h₂, p]

/-- For hardware roles in a fixed order, the reversed mixed-radix list is a
    placement code. Its injectivity depends on fixed length and typed BEL IDs
    less than the radix. -/
def encode (base : Nat) : List Nat → Nat
  | [] => 0
  | d :: ds => d + base * encode base ds

theorem encode_injective_at_length {base : Nat} (positive : 0 < base) {as bs : List Nat}
    (length : as.length = bs.length) (ha : ∀ d ∈ as, d < base) (hb : ∀ d ∈ bs, d < base)
    (encoded : encode base as = encode base bs) : as = bs := by
  induction as generalizing bs with
  | nil =>
    cases bs with
    | nil => rfl
    | cons b br => simp at length
  | cons a ar ih =>
    cases bs with
    | nil => simp at length
    | cons b br =>
      have ab := congrArg (· % base) encoded
      simp only [encode, Nat.add_mul_mod_self_left, Nat.mod_eq_of_lt (ha a (by simp)),
        Nat.mod_eq_of_lt (hb b (by simp))] at ab
      have tail := congrArg (· / base) encoded
      simp only [encode, Nat.add_mul_div_left _ _ positive,
        Nat.div_eq_of_lt (ha a (by simp)), Nat.div_eq_of_lt (hb b (by simp)), Nat.zero_add] at tail
      have tails := ih (by simpa using length)
        (fun d h => ha d (List.mem_cons.mpr (.inr h)))
        (fun d h => hb d (List.mem_cons.mpr (.inr h))) tail
      rw [ab, tails]

end Placement

namespace Placement.Example

structure Sample where
  route : Nat
  place : Nat
  period : Nat
  pips : Nat
  hold : Nat
  endpoints : Nat
  deriving DecidableEq, Repr

-- Frozen 52d93b5 placement experiment receipt:
-- b63c95c6d0acea4422efce28f9131b791d6329ccbae55976744b9e63141bf678.
-- The separate Hardcaml six-route OOC receipt:
-- 448d7b79fce83bdf27e9cbcd0d85c6c75e3a157e65665f700802ca7572215bb0.
-- Hardcaml packed netlist:
-- 3d724bb7f164407cfa85a3ee9502b485f0972237c419c54a14855347c4bd8ecd.
-- BEGIN CHECKED ROUTE DATA
def historical : List Sample := [
  ⟨0, 0, 5356, 10459, 547, 1461⟩,
  ⟨1, 0, 5379, 10440, 547, 1461⟩,
  ⟨2, 1, 5356, 10455, 547, 1461⟩,
]

def generated : List Sample := [
  ⟨463, 2, 5356, 10261, 547, 1461⟩,
  ⟨467, 0, 5346, 10331, 547, 1461⟩,
  ⟨479, 1, 5394, 10349, 547, 1461⟩,
  ⟨487, 3, 5419, 10222, 547, 1461⟩,
  ⟨491, 5, 5368, 10217, 547, 1461⟩,
  ⟨499, 4, 5417, 10363, 547, 1461⟩,
]
-- END CHECKED ROUTE DATA

/-- Scope is exactly the supplied whole-route witnesses; no graph automorphism
    is claimed in either physical example. -/
def model (menu : List Sample) : Problem Sample Nat where
  legal := (· ∈ menu)
  place := Sample.place
  periodPs := Sample.period
  pipCount := Sample.pips
  deviceSymmetry := fun _ _ => False

def best52 : Sample := ⟨2, 1, 5356, 10455, 547, 1461⟩
def sameTime52 : Sample := ⟨0, 0, 5356, 10459, 547, 1461⟩
def bestHardcaml : Sample := ⟨467, 0, 5346, 10331, 547, 1461⟩

theorem historical_decision :
    select (objective (model historical) id) historical = some best52 := by decide

theorem historical_placement :
    canonicalPlacement (model historical) id historical = some 1 := by decide

theorem historical_no_improvement :
    ¬ ∃ w, w ∈ historical ∧ w.period < 5356 := by
  rintro ⟨w, hw, faster⟩
  have least := (select_minimizes (objective (model historical) id) historical
    best52 historical_decision).2 w hw
  exact Nat.not_lt_of_ge (Key.period_le least) faster

theorem historical_alternate_placement :
    ∃ w, w ∈ historical ∧ w.period ≤ 5356 ∧
      ¬ Orbit (model historical) (fun _ => False) best52.place w.place := by
  refine ⟨sameTime52, by decide, by decide, ?_⟩
  intro same
  have impossible : (1 : Nat) = 0 := (labeled_orbit _ _ _).mp same
  exact (by decide : (1 : Nat) ≠ 0) impossible

theorem historical_not_physically_unique_in_menu :
    ¬ TimingUnique (model historical) (· ∈ historical) (fun _ => False) best52 := by
  intro h
  exact (timing_unique_iff_queries _ _ _ _).mp h |>.2.2 historical_alternate_placement

theorem hardcaml_decision :
    select (objective (model generated) id) generated = some bestHardcaml := by decide

theorem hardcaml_placement :
    canonicalPlacement (model generated) id generated = some 0 := by decide

theorem hardcaml_minimal_and_unique_in_menu :
    TimingUnique (model generated) (· ∈ generated) (fun _ => False) bestHardcaml := by
  apply (timing_unique_iff_queries _ _ _ _).mpr
  refine ⟨by decide, ?_, ?_⟩
  · rintro ⟨w, hw, faster⟩
    have least := (select_minimizes (objective (model generated) id) generated
      bestHardcaml hardcaml_decision).2 w hw
    exact Nat.not_lt_of_ge (Key.period_le least) faster
  · rintro ⟨w, hw, htime, different⟩
    have only : w = bestHardcaml := by
      simp only [generated, List.mem_cons, List.not_mem_nil, or_false] at hw
      rcases hw with e | e | e | e | e | e <;> subst w
      all_goals (first | rfl | simp [model, bestHardcaml] at htime)
    exact different (only.symm ▸ Orbit.refl bestHardcaml.place)

end Placement.Example
