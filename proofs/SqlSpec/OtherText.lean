import SqlSpec.Emit
import SqlSpec.Integers
import SqlSpec.Arrays

namespace SqlSpec.OtherText

open SqlSpec.Emit

/-!
  Formal specification, Lean 4 models, proofs, and C3 conformance test vectors
  for pure text/number helpers and `convert_value` / `store` in `sql_c3`
  (`src/sql/text.c3` and `src/sql/scanner.c3`):
  1. `is_decimal_integer` (`src/sql/text.c3:45-68`)
  2. `to_long_saturating` (`src/sql/text.c3:85-130`)
  3. `read_int`           (`src/sql/text.c3:7-43`)
  4. `skip_blanks`        (`src/sql/text.c3:331-338`)
  5. `convert_value` / `convert_number` / `store` (`src/sql/scanner.c3`)
     for `bool`, all 10 C3 integer types, pointers vs values, `TYPE_MISMATCH`,
     and `UNSUPPORTED_SCAN_TYPE`.
-/

-- ============================================================================
-- Constants & byte predicates (mirroring std::core::ascii and C3 integer limits)
-- ============================================================================

def intMax : Int := 2147483647
def longMin : Int := -9223372036854775808
def longMax : Int := 9223372036854775807
def int128Min : Int := -170141183460469231731687303715884105728
def int128Max : Int := 170141183460469231731687303715884105727
def uint128Max : Int := 340282366920938463463374607431768211455

def isDigit (b : UInt8) : Bool := 48 ≤ b && b ≤ 57
def isBlank (b : UInt8) : Bool := b == 32 || b == 9
def isSign (b : UInt8) : Bool := b == 43 || b == 45

def digitVal (b : UInt8) : Nat := b.toNat - 48

-- ============================================================================
-- Section 1: Executable Models (byte-for-byte mirror of C3)
-- ============================================================================

-- 1a. `sql::is_decimal_integer` (src/sql/text.c3:45-68)

def allDigits : List UInt8 → Bool
  | [] => true
  | b :: rest => isDigit b && allDigits rest

def isDecimalInteger (bs : List UInt8) : Bool :=
  match bs with
  | [] => false
  | b :: rest =>
    if isSign b then
      match rest with
      | [] => false
      | _ => allDigits rest
    else
      allDigits (b :: rest)

-- 1b. `sql::to_long_saturating` (src/sql/text.c3:85-130) & `String.to_long`

def takeDigits : List UInt8 → List UInt8
  | [] => []
  | b :: rest => if isDigit b then b :: takeDigits rest else []

def stepLong (neg : Bool) (acc : Option Int) (b : UInt8) : Option Int :=
  match acc with
  | none => none
  | some v =>
    let d : Int := (digitVal b : Nat)
    let prod := v * 10
    if prod < longMin || prod > longMax then
      none
    else
      let nxt := if neg then prod - d else prod + d
      if nxt < longMin || nxt > longMax then
        none
      else
        some nxt

def parseLongExact (neg : Bool) (ds : List UInt8) : Option Int :=
  ds.foldl (stepLong neg) (some 0)

def toLongSaturating (bs : List UInt8) : Option Int :=
  match bs with
  | [] => none
  | b :: rest =>
    let (neg, digits) :=
      if isSign b then (b == 45, rest) else (false, b :: rest)
    let ds := takeDigits digits
    if ds.isEmpty then
      none
    else
      match parseLongExact neg ds with
      | some v => some v
      | none => some (if neg then longMin else longMax)

-- 1c. `sql::read_int` (src/sql/text.c3:7-43)

def takeUpToDigits (maxCount : Nat) : List UInt8 → List UInt8
  | [] => []
  | b :: rest =>
    match maxCount with
    | 0 => []
    | k + 1 => if isDigit b then b :: takeUpToDigits k rest else []

def stepInt (acc : Option Int) (b : UInt8) : Option Int :=
  match acc with
  | none => none
  | some v =>
    let d : Int := (digitVal b : Nat)
    let prod := v * 10
    if prod > intMax then
      none
    else
      let nxt := prod + d
      if nxt > intMax then
        none
      else
        some nxt

def readInt (bs : List UInt8) (start : Nat) (minDigits maxDigits : Int) : Option (Int × Nat) :=
  let ds : List UInt8 :=
    if start < bs.length && maxDigits > 0 then
      takeUpToDigits maxDigits.toNat (bs.drop start)
    else
      []
  let count : Nat := ds.length
  if (count : Int) < minDigits then
    none
  else if count == 0 then
    some (0, start)
  else
    match ds.foldl stepInt (some 0) with
    | none => none
    | some v => some (v, start + count)

def readIntSigned (bs : List UInt8) (start minDigits maxDigits : Int) : Option (Int × Int) :=
  if start < 0 then
    none
  else
    match readInt bs start.toNat minDigits maxDigits with
    | some (v, nxt) => some (v, (nxt : Int))
    | none => none

def readIntExec (bs : List UInt8) (start minDigits maxDigits : Int) : Bool × Int × Int :=
  match readIntSigned bs start minDigits maxDigits with
  | some (v, nxt) => (true, v, nxt)
  | none => (false, 0, start)

-- 1d. `sql::skip_blanks` (src/sql/text.c3:331-338)

def trimLeftBlanks : List UInt8 → List UInt8
  | [] => []
  | b :: rest => if isBlank b then trimLeftBlanks rest else b :: rest

def skipBlanks (bs : List UInt8) (i : Nat) : Nat :=
  if i ≥ bs.length then
    i
  else
    bs.length - (trimLeftBlanks (bs.drop i)).length

def skipBlanksSigned (bs : List UInt8) (i : Int) : Int :=
  if i < 0 then i else (skipBlanks bs i.toNat : Int)

-- 1e. `sql::convert_value` / `convert_number` / `store` (src/sql/scanner.c3)

def convertBool (raw : List UInt8) (isNull : Bool) : Bool :=
  if isNull then
    false
  else
    raw == [49] || raw == [116] || raw == [116, 114, 117, 101]

def convertLong (raw : List UInt8) (isNull : Bool) : Option Int :=
  if isNull then
    some 0
  else if !isDecimalInteger raw then
    none
  else
    match raw with
    | [] => none
    | b :: rest =>
      if isSign b then parseLongExact (b == 45) rest
      else parseLongExact false (b :: rest)

inductive IntWidth where
  | char
  | ichar
  | short
  | ushort
  | int
  | uint
  | long
  | ulong
  | int128
  | uint128
  deriving DecidableEq, Repr

def intWidthMin : IntWidth → Int
  | .char    => 0
  | .ichar   => -128
  | .short   => -32768
  | .ushort  => 0
  | .int     => -2147483648
  | .uint    => 0
  | .long    => -9223372036854775808
  | .ulong   => 0
  | .int128  => int128Min
  | .uint128 => 0

def intWidthMax : IntWidth → Int
  | .char    => 255
  | .ichar   => 127
  | .short   => 32767
  | .ushort  => 65535
  | .int     => 2147483647
  | .uint    => 4294967295
  | .long    => 9223372036854775807
  | .ulong   => 18446744073709551615
  | .int128  => int128Max
  | .uint128 => uint128Max

inductive DestKind where
  | val
  | ptr
  | mismatch
  deriving DecidableEq, Repr

inductive PtrState (α : Type) where
  | nullPtr
  | allocated (v : α)
  deriving DecidableEq, Repr

inductive ScanError where
  | parseError
  | typeMismatch
  | unsupportedScanType
  deriving DecidableEq, Repr

structure DestState (α : Type) where
  kind : DestKind
  valSlot : α
  ptrSlot : PtrState α
  deriving DecidableEq, Repr

def storeModel {α : Type} (zero : α) (value : α) (isNull : Bool) (st : DestState α) :
    Except ScanError (DestState α) :=
  match st.kind with
  | .ptr => Except.ok { st with ptrSlot := if isNull then .nullPtr else .allocated value }
  | .val => Except.ok { st with valSlot := if isNull then zero else value }
  | .mismatch => Except.error .typeMismatch

inductive ScanTarget where
  | boolTy
  | intTy (w : IntWidth)
  | unsupportedTy
  deriving DecidableEq, Repr

-- ============================================================================
-- Section 2: Declarative Specifications (independent of model loops)
-- ============================================================================

def evalDigitsNat (acc : Nat) : List UInt8 → Nat
  | [] => acc
  | b :: rest => evalDigitsNat (acc * 10 + digitVal b) rest

def digitsValue (ds : List UInt8) : Nat := evalDigitsNat 0 ds

def convertIntWidth (w : IntWidth) (raw : List UInt8) (isNull : Bool) : Option Int :=
  if isNull then
    some 0
  else if !isDecimalInteger raw then
    none
  else
    match raw with
    | [] => none
    | b :: rest =>
      let neg := isSign b && b == 45
      let ds := if isSign b then rest else b :: rest
      if neg && intWidthMin w == 0 then
        none
      else
        let val : Int := if neg then -(digitsValue ds : Int) else (digitsValue ds : Int)
        if intWidthMin w ≤ val && val ≤ intWidthMax w then
          some val
        else
          none

def convertNumberStore (w : IntWidth) (raw : List UInt8) (isNull : Bool) (st : DestState Int) :
    Except ScanError (DestState Int) :=
  if isNull then
    storeModel 0 0 true st
  else
    match convertIntWidth w raw false with
    | none => Except.error .parseError
    | some v => storeModel 0 v false st

def convertBoolStore (raw : List UInt8) (isNull : Bool) (st : DestState Bool) :
    Except ScanError (DestState Bool) :=
  storeModel false (convertBool raw false) isNull st

def convertValueInt (target : ScanTarget) (raw : List UInt8) (isNull : Bool) (st : DestState Int) :
    Except ScanError (DestState Int) :=
  match target with
  | .unsupportedTy => Except.error .unsupportedScanType
  | .intTy w => convertNumberStore w raw isNull st
  | .boolTy => Except.error .typeMismatch

def clampLong (x : Int) : Int :=
  if x < longMin then longMin
  else if x > longMax then longMax
  else x

def IsDecimalIntSpec (bs : List UInt8) : Prop :=
  (bs ≠ [] ∧ ∀ b ∈ bs, isDigit b = true) ∨
  (∃ s ds, bs = s :: ds ∧ isSign s = true ∧ ds ≠ [] ∧ ∀ b ∈ ds, isDigit b = true)

def LeadingIntSpec (bs : List UInt8) (v : Int) : Prop :=
  ∃ (neg : Bool) (ds tail : List UInt8),
    (bs = (if neg then [45] else []) ++ ds ++ tail ∨ bs = [43] ++ ds ++ tail ∧ neg = false) ∧
    ds ≠ [] ∧
    (∀ b ∈ ds, isDigit b = true) ∧
    (tail = [] ∨ ∃ t rest, tail = t :: rest ∧ isDigit t = false) ∧
    let signedVal : Int := if neg then -(digitsValue ds : Int) else (digitsValue ds : Int)
    v = clampLong signedVal

def ReadIntSpec (bs : List UInt8) (start : Nat) (minDigits maxDigits : Int) (v : Int) (nextIdx : Nat) : Prop :=
  if start < bs.length ∧ maxDigits > 0 then
    ∃ (ds tail : List UInt8),
      bs.drop start = ds ++ tail ∧
      (∀ b ∈ ds, isDigit b = true) ∧
      ds.length ≤ maxDigits.toNat ∧
      (ds.length = maxDigits.toNat ∨ tail = [] ∨ ∃ t rest, tail = t :: rest ∧ isDigit t = false) ∧
      (ds.length : Int) ≥ minDigits ∧
      (digitsValue ds : Int) ≤ intMax ∧
      v = (digitsValue ds : Int) ∧
      nextIdx = start + ds.length
  else
    minDigits ≤ 0 ∧ v = 0 ∧ nextIdx = start

def SkipBlanksSpec (bs : List UInt8) (i j : Nat) : Prop :=
  if i ≥ bs.length then
    j = i
  else
    i ≤ j ∧ j ≤ bs.length ∧
    (∀ k, i ≤ k → k < j → ∃ b, bs[k]? = some b ∧ isBlank b = true) ∧
    (j = bs.length ∨ ∃ b, bs[j]? = some b ∧ isBlank b = false)

def ConvertLongSpec (raw : List UInt8) (isNull : Bool) (v : Int) : Prop :=
  if isNull then
    v = 0
  else
    IsDecimalIntSpec raw ∧
    ∃ (neg : Bool) (ds : List UInt8),
      (raw = ds ∧ neg = false ∨ raw = 43 :: ds ∧ neg = false ∨ raw = 45 :: ds ∧ neg = true) ∧
      ds ≠ [] ∧
      (∀ b ∈ ds, isDigit b = true) ∧
      let signedVal : Int := if neg then -(digitsValue ds : Int) else (digitsValue ds : Int)
      longMin ≤ signedVal ∧ signedVal ≤ longMax ∧ v = signedVal

-- ============================================================================
-- Section 3: Helper Lemmas
-- ============================================================================

private theorem bool_of_ne_false {b : Bool} (h : b ≠ false) : b = true := by
  cases b <;> simp_all

private theorem allDigits_iff (ds : List UInt8) :
    allDigits ds = true ↔ ∀ b ∈ ds, isDigit b = true := by
  induction ds with
  | nil => simp [allDigits]
  | cons b rest ih =>
    simp only [allDigits, Bool.and_eq_true, List.mem_cons, forall_eq_or_imp]
    rw [ih]

private theorem isSign_not_isDigit {b : UInt8} (h : isSign b = true) : isDigit b = false := by
  simp only [isSign, Bool.or_eq_true, beq_iff_eq] at h
  rcases h with rfl | rfl <;> decide

private theorem takeDigits_decompose (l : List UInt8) :
    ∃ tail, l = takeDigits l ++ tail ∧
      (∀ b ∈ takeDigits l, isDigit b = true) ∧
      (tail = [] ∨ ∃ t rest, tail = t :: rest ∧ isDigit t = false) := by
  induction l with
  | nil => exact ⟨[], rfl, by simp [takeDigits], Or.inl rfl⟩
  | cons b rest ih =>
    by_cases hb : isDigit b = true
    · rcases ih with ⟨tail, hEq, hDig, hTail⟩
      have htd : takeDigits (b :: rest) = b :: takeDigits rest := by
        simp [takeDigits, hb]
      refine ⟨tail, ?_, ?_, hTail⟩
      · rw [htd, List.cons_append, ← hEq]
      · intro x hx
        rw [htd, List.mem_cons] at hx
        rcases hx with rfl | hx
        · exact hb
        · exact hDig x hx
    · have hbf : isDigit b = false := Bool.eq_false_iff.mpr hb
      have htd : takeDigits (b :: rest) = [] := by simp [takeDigits, hbf]
      rw [htd]
      exact ⟨b :: rest, rfl, by simp, Or.inr ⟨b, rest, rfl, hbf⟩⟩

private theorem takeDigits_eq_self_of_all {ds : List UInt8} (h : ∀ b ∈ ds, isDigit b = true) :
    takeDigits ds = ds := by
  induction ds with
  | nil => rfl
  | cons b rest ih =>
    have hb := h b (by simp)
    have hrest := ih (fun x hx => h x (by simp [hx]))
    simp [takeDigits, hb, hrest]

private theorem takeDigits_append_nonDigit {ds : List UInt8} {t : UInt8} (rest : List UInt8)
    (hds : ∀ b ∈ ds, isDigit b = true) (ht : isDigit t = false) :
    takeDigits (ds ++ t :: rest) = ds := by
  induction ds with
  | nil => simp [takeDigits, ht]
  | cons b l ih =>
    have hb := hds b (by simp)
    have hl := ih (fun x hx => hds x (by simp [hx]))
    simp [takeDigits, hb, hl]

private theorem takeUpToDigits_decompose (k : Nat) (l : List UInt8) :
    ∃ tail, l = takeUpToDigits k l ++ tail ∧
      (∀ b ∈ takeUpToDigits k l, isDigit b = true) ∧
      (takeUpToDigits k l).length ≤ k ∧
      ((takeUpToDigits k l).length = k ∨ tail = [] ∨ ∃ t rest, tail = t :: rest ∧ isDigit t = false) := by
  induction k generalizing l with
  | zero =>
    cases l with
    | nil => exact ⟨[], rfl, by simp [takeUpToDigits], Nat.le_refl 0, Or.inl rfl⟩
    | cons b rest =>
      exact ⟨b :: rest, rfl, by simp [takeUpToDigits], Nat.le_refl 0, Or.inl rfl⟩
  | succ k ih =>
    cases l with
    | nil =>
      exact ⟨[], rfl, by simp [takeUpToDigits], Nat.zero_le _, Or.inr (Or.inl rfl)⟩
    | cons b rest =>
      by_cases hb : isDigit b = true
      · rcases ih rest with ⟨tail, hEq, hDig, hLen, hStop⟩
        have htu : takeUpToDigits (k + 1) (b :: rest) = b :: takeUpToDigits k rest := by
          simp [takeUpToDigits, hb]
        rw [htu]
        refine ⟨tail, ?_, ?_, ?_, ?_⟩
        · rw [List.cons_append, ← hEq]
        · intro x hx
          rw [List.mem_cons] at hx
          rcases hx with rfl | hx
          · exact hb
          · exact hDig x hx
        · exact Nat.succ_le_succ hLen
        · simp only [List.length_cons]
          rcases hStop with hLenEq | hNil | hNonDig
          · left; omega
          · right; left; exact hNil
          · right; right; exact hNonDig
      · have hbf : isDigit b = false := Bool.eq_false_iff.mpr hb
        have htu : takeUpToDigits (k + 1) (b :: rest) = [] := by
          simp [takeUpToDigits, hbf]
        rw [htu]
        exact ⟨b :: rest, rfl, by simp, Nat.zero_le _, Or.inr (Or.inr ⟨b, rest, rfl, hbf⟩)⟩

private theorem decompose_upTo_unique {k : Nat} {ds₁ ds₂ tail₁ tail₂ : List UInt8}
    (hEq : ds₁ ++ tail₁ = ds₂ ++ tail₂)
    (h₁ : ∀ b ∈ ds₁, isDigit b = true) (h₂ : ∀ b ∈ ds₂, isDigit b = true)
    (hlen₁ : ds₁.length ≤ k) (hlen₂ : ds₂.length ≤ k)
    (hs₁ : ds₁.length = k ∨ tail₁ = [] ∨ ∃ t rest, tail₁ = t :: rest ∧ isDigit t = false)
    (hs₂ : ds₂.length = k ∨ tail₂ = [] ∨ ∃ t rest, tail₂ = t :: rest ∧ isDigit t = false) :
    ds₁ = ds₂ ∧ tail₁ = tail₂ := by
  induction k generalizing ds₁ ds₂ with
  | zero =>
    have h0₁ : ds₁ = [] := List.length_eq_zero_iff.mp (Nat.le_zero.mp hlen₁)
    have h0₂ : ds₂ = [] := List.length_eq_zero_iff.mp (Nat.le_zero.mp hlen₂)
    subst h0₁ h0₂
    exact ⟨rfl, hEq⟩
  | succ k ih =>
    cases ds₁ with
    | nil =>
      cases ds₂ with
      | nil => exact ⟨rfl, hEq⟩
      | cons d₂ rest₂ =>
        simp only [List.nil_append, List.cons_append] at hEq
        rcases hs₁ with hLen0 | hNil | ⟨t, _, hTail, hNonDig⟩
        · cases hLen0
        · subst hNil; cases hEq
        · subst hTail
          injection hEq with hdt _
          have hd := h₂ d₂ (by simp)
          rw [← hdt] at hd
          rw [hd] at hNonDig
          cases hNonDig
    | cons d₁ rest₁ =>
      cases ds₂ with
      | nil =>
        simp only [List.nil_append, List.cons_append] at hEq
        rcases hs₂ with hLen0 | hNil | ⟨t, _, hTail, hNonDig⟩
        · cases hLen0
        · subst hNil; cases hEq
        · subst hTail
          injection hEq with hdt _
          have hd := h₁ d₁ (by simp)
          rw [hdt] at hd
          rw [hd] at hNonDig
          cases hNonDig
      | cons d₂ rest₂ =>
        simp only [List.cons_append] at hEq
        injection hEq with hd hrest
        have hs₁' : rest₁.length = k ∨ tail₁ = [] ∨ ∃ t rest, tail₁ = t :: rest ∧ isDigit t = false := by
          rcases hs₁ with hL | hN | hND
          · left; simp at hL; exact hL
          · right; left; exact hN
          · right; right; exact hND
        have hs₂' : rest₂.length = k ∨ tail₂ = [] ∨ ∃ t rest, tail₂ = t :: rest ∧ isDigit t = false := by
          rcases hs₂ with hL | hN | hND
          · left; simp at hL; exact hL
          · right; left; exact hN
          · right; right; exact hND
        have ⟨hr1, hr2⟩ := ih hrest (fun x hx => h₁ x (by simp [hx])) (fun x hx => h₂ x (by simp [hx]))
          (Nat.succ_le_succ_iff.mp hlen₁) (Nat.succ_le_succ_iff.mp hlen₂) hs₁' hs₂'
        exact ⟨by subst hd; rw [hr1], hr2⟩

-- Arithmetic accumulation lemmas

def foldSignedLong (neg : Bool) (acc : Int) : List UInt8 → Int
  | [] => acc
  | b :: rest =>
    let d : Int := (digitVal b : Nat)
    let nxt := if neg then acc * 10 - d else acc * 10 + d
    foldSignedLong neg nxt rest

private theorem foldSignedLong_false_eq (acc : Nat) (ds : List UInt8) :
    foldSignedLong false (acc : Int) ds = (evalDigitsNat acc ds : Int) := by
  induction ds generalizing acc with
  | nil => rfl
  | cons b rest ih =>
    unfold foldSignedLong evalDigitsNat
    dsimp only
    rw [ite_eq_right (fun h => absurd h Bool.false_ne_true)]
    have h : ((acc : Int) * 10 + ((digitVal b : Nat) : Int)) = ((acc * 10 + digitVal b : Nat) : Int) := by
      omega
    rw [h]
    exact ih (acc * 10 + digitVal b)

private theorem foldSignedLong_true_eq (acc : Nat) (ds : List UInt8) :
    foldSignedLong true (-(acc : Int)) ds = -(evalDigitsNat acc ds : Int) := by
  induction ds generalizing acc with
  | nil => rfl
  | cons b rest ih =>
    unfold foldSignedLong evalDigitsNat
    dsimp only
    simp only [↓reduceIte]
    have h : (-(acc : Int) * 10 - ((digitVal b : Nat) : Int)) = -((acc * 10 + digitVal b : Nat) : Int) := by
      omega
    rw [h]
    exact ih (acc * 10 + digitVal b)

private theorem foldSignedLong_false_mono_nonneg {a : Int} (ha : 0 ≤ a) (ds : List UInt8) :
    a ≤ foldSignedLong false a ds := by
  induction ds generalizing a with
  | nil => exact Int.le_refl a
  | cons b rest ih =>
    simp only [foldSignedLong, Bool.false_eq_true, ↓reduceIte]
    have hd : (0 : Int) ≤ ((digitVal b : Nat) : Int) := Int.natCast_nonneg _
    have hnext : 0 ≤ a * 10 + ((digitVal b : Nat) : Int) := by omega
    have h1 : a ≤ a * 10 + ((digitVal b : Nat) : Int) := by omega
    exact Int.le_trans h1 (ih hnext)

private theorem foldSignedLong_true_mono_nonpos {a : Int} (ha : a ≤ 0) (ds : List UInt8) :
    foldSignedLong true a ds ≤ a := by
  induction ds generalizing a with
  | nil => exact Int.le_refl a
  | cons b rest ih =>
    simp only [foldSignedLong, ↓reduceIte]
    have hd : (0 : Int) ≤ ((digitVal b : Nat) : Int) := Int.natCast_nonneg _
    have hnext : a * 10 - ((digitVal b : Nat) : Int) ≤ 0 := by omega
    have h1 : a * 10 - ((digitVal b : Nat) : Int) ≤ a := by omega
    exact Int.le_trans (ih hnext) h1

private theorem foldl_stepLong_none (neg : Bool) (ds : List UInt8) :
    ds.foldl (stepLong neg) none = none := by
  induction ds with
  | nil => rfl
  | cons _ _ ih => simp [stepLong, ih]

private theorem foldl_stepLong_false_iff {v : Int} (hv0 : 0 ≤ v) (hvMax : v ≤ longMax)
    (ds : List UInt8) :
    (∀ w, ds.foldl (stepLong false) (some v) = some w ↔
      w = foldSignedLong false v ds ∧ w ≤ longMax) := by
  induction ds generalizing v with
  | nil =>
    intro w
    simp only [List.foldl_nil, Option.some.injEq, foldSignedLong]
    constructor
    · intro h; subst h; exact ⟨rfl, hvMax⟩
    · intro h; exact h.1.symm
  | cons b rest ih =>
    intro w
    simp only [List.foldl_cons, foldSignedLong, Bool.false_eq_true, ↓reduceIte]
    by_cases hprod : v * 10 < longMin ∨ v * 10 > longMax
    · have hprodB : (decide (v * 10 < longMin) || decide (v * 10 > longMax)) = true := by
        rcases hprod with hlt | hgt
        · simp [hlt]
        · simp [hgt]
      have hstep : stepLong false (some v) b = none := by
        unfold stepLong
        dsimp only
        rw [hprodB]
        rfl
      rw [hstep, foldl_stepLong_none]
      constructor
      · intro h; cases h
      · intro ⟨hw, hwMax⟩
        have hgt : v * 10 > longMax := by
          rcases hprod with hlt | hgt
          · exfalso; dsimp [longMin] at hlt; omega
          · exact hgt
        have hd : (0 : Int) ≤ ((digitVal b : Nat) : Int) := Int.natCast_nonneg _
        have hnxtNonneg : 0 ≤ v * 10 + ((digitVal b : Nat) : Int) := by omega
        have hmono := foldSignedLong_false_mono_nonneg hnxtNonneg rest
        omega
    · have hprodB : (decide (v * 10 < longMin) || decide (v * 10 > longMax)) = false := by
        have h1 : ¬(v * 10 < longMin) := fun h => hprod (Or.inl h)
        have h2 : ¬(v * 10 > longMax) := fun h => hprod (Or.inr h)
        simp [h1, h2]
      let nxt := v * 10 + ((digitVal b : Nat) : Int)
      by_cases hnxt : nxt < longMin ∨ nxt > longMax
      · have hnxtB : (decide (nxt < longMin) || decide (nxt > longMax)) = true := by
          rcases hnxt with hlt | hgt
          · simp [hlt]
          · simp [hgt]
        have hstep : stepLong false (some v) b = none := by
          unfold stepLong
          dsimp only
          rw [hprodB]
          simp only [Bool.false_eq_true, ↓reduceIte]
          change (if nxt < longMin || nxt > longMax then none else some nxt) = none
          rw [hnxtB]
          rfl
        rw [hstep, foldl_stepLong_none]
        constructor
        · intro h; cases h
        · intro ⟨hw, hwMax⟩
          have hgt : nxt > longMax := by
            rcases hnxt with hlt | hgt
            · exfalso; dsimp [longMin] at hlt
              have hd : (0 : Int) ≤ ((digitVal b : Nat) : Int) := Int.natCast_nonneg _
              omega
            · exact hgt
          have hd : (0 : Int) ≤ ((digitVal b : Nat) : Int) := Int.natCast_nonneg _
          have hnxtNonneg : 0 ≤ nxt := by omega
          have hmono := foldSignedLong_false_mono_nonneg hnxtNonneg rest
          dsimp [nxt] at hmono
          omega
      · have hnxtB : (decide (nxt < longMin) || decide (nxt > longMax)) = false := by
          have h1 : ¬(nxt < longMin) := fun h => hnxt (Or.inl h)
          have h2 : ¬(nxt > longMax) := fun h => hnxt (Or.inr h)
          simp [h1, h2]
        have hstep : stepLong false (some v) b = some nxt := by
          unfold stepLong
          dsimp only
          rw [hprodB]
          simp only [Bool.false_eq_true, ↓reduceIte]
          change (if nxt < longMin || nxt > longMax then none else some nxt) = some nxt
          rw [hnxtB]
          rfl
        rw [hstep]
        have hd : (0 : Int) ≤ ((digitVal b : Nat) : Int) := Int.natCast_nonneg _
        have hnxtNonneg : 0 ≤ nxt := by omega
        have hnxtLe : nxt ≤ longMax := by
          have := not_or.mp hnxt
          omega
        exact ih hnxtNonneg hnxtLe w

private theorem foldl_stepLong_true_iff {v : Int} (hvMin : longMin ≤ v) (hv0 : v ≤ 0)
    (ds : List UInt8) :
    (∀ w, ds.foldl (stepLong true) (some v) = some w ↔
      w = foldSignedLong true v ds ∧ longMin ≤ w) := by
  induction ds generalizing v with
  | nil =>
    intro w
    simp only [List.foldl_nil, Option.some.injEq, foldSignedLong]
    constructor
    · intro h; subst h; exact ⟨rfl, hvMin⟩
    · intro h; exact h.1.symm
  | cons b rest ih =>
    intro w
    simp only [List.foldl_cons, foldSignedLong, ↓reduceIte]
    by_cases hprod : v * 10 < longMin ∨ v * 10 > longMax
    · have hprodB : (decide (v * 10 < longMin) || decide (v * 10 > longMax)) = true := by
        rcases hprod with hlt | hgt
        · simp [hlt]
        · simp [hgt]
      have hstep : stepLong true (some v) b = none := by
        unfold stepLong
        dsimp only
        rw [hprodB]
        rfl
      rw [hstep, foldl_stepLong_none]
      constructor
      · intro h; cases h
      · intro ⟨hw, hwMin⟩
        have hlt : v * 10 < longMin := by
          rcases hprod with hlt | hgt
          · exact hlt
          · exfalso; dsimp [longMax] at hgt; omega
        have hd : (0 : Int) ≤ ((digitVal b : Nat) : Int) := Int.natCast_nonneg _
        have hnxtNonpos : v * 10 - ((digitVal b : Nat) : Int) ≤ 0 := by omega
        have hmono := foldSignedLong_true_mono_nonpos hnxtNonpos rest
        omega
    · have hprodB : (decide (v * 10 < longMin) || decide (v * 10 > longMax)) = false := by
        have h1 : ¬(v * 10 < longMin) := fun h => hprod (Or.inl h)
        have h2 : ¬(v * 10 > longMax) := fun h => hprod (Or.inr h)
        simp [h1, h2]
      let nxt := v * 10 - ((digitVal b : Nat) : Int)
      by_cases hnxt : nxt < longMin ∨ nxt > longMax
      · have hnxtB : (decide (nxt < longMin) || decide (nxt > longMax)) = true := by
          rcases hnxt with hlt | hgt
          · simp [hlt]
          · simp [hgt]
        have hstep : stepLong true (some v) b = none := by
          unfold stepLong
          dsimp only
          rw [hprodB]
          simp only [Bool.false_eq_true, ↓reduceIte]
          change (if nxt < longMin || nxt > longMax then none else some nxt) = none
          rw [hnxtB]
          rfl
        rw [hstep, foldl_stepLong_none]
        constructor
        · intro h; cases h
        · intro ⟨hw, hwMin⟩
          have hlt : nxt < longMin := by
            rcases hnxt with hlt | hgt
            · exact hlt
            · exfalso; dsimp [longMax] at hgt
              have hd : (0 : Int) ≤ ((digitVal b : Nat) : Int) := Int.natCast_nonneg _
              omega
          have hd : (0 : Int) ≤ ((digitVal b : Nat) : Int) := Int.natCast_nonneg _
          have hnxtNonpos : nxt ≤ 0 := by omega
          have hmono := foldSignedLong_true_mono_nonpos hnxtNonpos rest
          dsimp [nxt] at hmono
          omega
      · have hnxtB : (decide (nxt < longMin) || decide (nxt > longMax)) = false := by
          have h1 : ¬(nxt < longMin) := fun h => hnxt (Or.inl h)
          have h2 : ¬(nxt > longMax) := fun h => hnxt (Or.inr h)
          simp [h1, h2]
        have hstep : stepLong true (some v) b = some nxt := by
          unfold stepLong
          dsimp only
          rw [hprodB]
          simp only [Bool.false_eq_true, ↓reduceIte]
          change (if nxt < longMin || nxt > longMax then none else some nxt) = some nxt
          rw [hnxtB]
          rfl
        rw [hstep]
        have hd : (0 : Int) ≤ ((digitVal b : Nat) : Int) := Int.natCast_nonneg _
        have hnxtNonpos : nxt ≤ 0 := by omega
        have hnxtMin : longMin ≤ nxt := by
          have := not_or.mp hnxt
          omega
        exact ih hnxtMin hnxtNonpos w

private theorem parseLongExact_false_iff (ds : List UInt8) (w : Int) :
    parseLongExact false ds = some w ↔ w = (digitsValue ds : Int) ∧ w ≤ longMax := by
  have h := foldl_stepLong_false_iff (by decide : (0 : Int) ≤ 0) (by decide : (0 : Int) ≤ longMax) ds w
  unfold parseLongExact digitsValue
  rw [← foldSignedLong_false_eq 0 ds]
  exact h

private theorem parseLongExact_true_iff (ds : List UInt8) (w : Int) :
    parseLongExact true ds = some w ↔ w = -(digitsValue ds : Int) ∧ longMin ≤ w := by
  have h := foldl_stepLong_true_iff (by decide : longMin ≤ (0 : Int)) (by decide : (0 : Int) ≤ 0) ds w
  unfold parseLongExact digitsValue
  have h0 : (-(0 : Nat) : Int) = (0 : Int) := by decide
  have hfs := foldSignedLong_true_eq 0 ds
  rw [h0] at hfs
  rw [← hfs]
  exact h

private theorem foldl_stepInt_none (ds : List UInt8) :
    ds.foldl stepInt none = none := by
  induction ds with
  | nil => rfl
  | cons _ _ ih => simp [stepInt, ih]

private theorem evalDigitsNat_mono (a : Nat) (ds : List UInt8) :
    a ≤ evalDigitsNat a ds := by
  induction ds generalizing a with
  | nil => exact Nat.le_refl a
  | cons d r ih =>
    unfold evalDigitsNat
    have h1 : a ≤ a * 10 + digitVal d := by omega
    exact Nat.le_trans h1 (ih (a * 10 + digitVal d))

private theorem foldl_stepInt_iff {v : Nat} (hvMax : (v : Int) ≤ intMax) (ds : List UInt8) :
    (∀ w, ds.foldl stepInt (some (v : Int)) = some w ↔
      w = (evalDigitsNat v ds : Int) ∧ w ≤ intMax) := by
  induction ds generalizing v with
  | nil =>
    intro w
    unfold evalDigitsNat
    simp only [List.foldl_nil, Option.some.injEq]
    constructor
    · intro h; subst h; exact ⟨rfl, hvMax⟩
    · intro h; exact h.1.symm
  | cons b rest ih =>
    intro w
    rw [List.foldl_cons]
    have hev : evalDigitsNat v (b :: rest) = evalDigitsNat (v * 10 + digitVal b) rest := rfl
    rw [hev]
    by_cases hprod : (v : Int) * 10 > intMax
    · have hstep : stepInt (some (v : Int)) b = none := by
        unfold stepInt
        dsimp only
        simp [hprod]
      rw [hstep, foldl_stepInt_none]
      constructor
      · intro h; cases h
      · intro ⟨hw, hwMax⟩
        have hgrow := evalDigitsNat_mono (v * 10 + digitVal b) rest
        have hd : (0 : Int) ≤ ((digitVal b : Nat) : Int) := Int.natCast_nonneg _
        omega
    · let nxtNat : Nat := v * 10 + digitVal b
      have hnxtCast : (v : Int) * 10 + ((digitVal b : Nat) : Int) = (nxtNat : Int) := by
        simp only [nxtNat, Int.natCast_add, Int.natCast_mul]; rfl
      by_cases hnxt : (nxtNat : Int) > intMax
      · have hstep : stepInt (some (v : Int)) b = none := by
          unfold stepInt
          dsimp only
          simp [hprod, hnxtCast, hnxt]
        rw [hstep, foldl_stepInt_none]
        constructor
        · intro h; cases h
        · intro ⟨hw, hwMax⟩
          have hgrow := evalDigitsNat_mono nxtNat rest
          dsimp [nxtNat] at hgrow
          omega
      · have hstep : stepInt (some (v : Int)) b = some (nxtNat : Int) := by
          unfold stepInt
          dsimp only
          simp [hprod, hnxtCast, hnxt]
        rw [hstep]
        have hnxtLe : (nxtNat : Int) ≤ intMax := Int.not_lt.mp hnxt
        exact ih hnxtLe w

-- ============================================================================
-- Section 4: Theorems (at least 3 non-trivial theorems per modeled function)
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 4.1 Theorems for `isDecimalInteger`
-- ----------------------------------------------------------------------------

/-- Soundness and completeness: `isDecimalInteger` accepts iff `IsDecimalIntSpec` holds. -/
theorem isDecimalInteger_iff_spec (bs : List UInt8) :
    isDecimalInteger bs = true ↔ IsDecimalIntSpec bs := by
  constructor
  · intro h
    cases bs with
    | nil => simp [isDecimalInteger] at h
    | cons b rest =>
      simp only [isDecimalInteger] at h
      by_cases hs : isSign b = true
      · simp only [hs, ↓reduceIte] at h
        cases rest with
        | nil => cases h
        | cons r rs =>
          rw [allDigits_iff] at h
          exact Or.inr ⟨b, r :: rs, rfl, hs, by simp, h⟩
      · have hsf : isSign b = false := Bool.eq_false_iff.mpr hs
        simp only [hsf, Bool.false_eq_true, ↓reduceIte] at h
        rw [allDigits_iff] at h
        exact Or.inl ⟨by simp, h⟩
  · intro h
    rcases h with ⟨hne, hdig⟩ | ⟨s, ds, rfl, hs, hne, hdig⟩
    · cases bs with
      | nil => exact absurd rfl hne
      | cons b rest =>
        have hb : isSign b = false := by
          apply Classical.byContradiction
          intro hsb
          have hst : isSign b = true := bool_of_ne_false hsb
          have hdb := hdig b (by simp)
          rw [isSign_not_isDigit hst] at hdb
          cases hdb
        simp only [isDecimalInteger, hb, Bool.false_eq_true, ↓reduceIte]
        rw [allDigits_iff]
        exact hdig
    · cases ds with
      | nil => exact absurd rfl hne
      | cons r rs =>
        simp only [isDecimalInteger, hs, ↓reduceIte]
        rw [allDigits_iff]
        exact hdig

/-- Rejection of blanks anywhere (guards against `String.to_integer` trimming whitespace). -/
theorem isDecimalInteger_rejects_blank {bs : List UInt8} {b : UInt8}
    (hmem : b ∈ bs) (hblank : isBlank b = true) :
    isDecimalInteger bs = false := by
  apply Classical.byContradiction
  intro h
  have htrue : isDecimalInteger bs = true := bool_of_ne_false h
  rw [isDecimalInteger_iff_spec] at htrue
  have hnotSign : isSign b = false := by
    simp only [isBlank, Bool.or_eq_true, beq_iff_eq] at hblank
    rcases hblank with rfl | rfl <;> decide
  have hnotDigit : isDigit b = false := by
    simp only [isBlank, Bool.or_eq_true, beq_iff_eq] at hblank
    rcases hblank with rfl | rfl <;> decide
  rcases htrue with ⟨_, hdig⟩ | ⟨s, ds, rfl, hs, _, hdig⟩
  · have := hdig b hmem
    rw [hnotDigit] at this; cases this
  · simp only [List.mem_cons] at hmem
    rcases hmem with rfl | hb
    · rw [hnotSign] at hs; cases hs
    · have := hdig b hb
      rw [hnotDigit] at this; cases this

/-- Rejection of `0x`/`0b`/`0o` prefixes (guards against `String.to_integer` auto-radix). -/
theorem isDecimalInteger_rejects_radix_prefix (p : UInt8) (rest : List UInt8)
    (hp : p == 120 ∨ p == 88 ∨ p == 98 ∨ p == 66 ∨ p == 111 ∨ p == 79) :
    isDecimalInteger (48 :: p :: rest) = false := by
  apply Classical.byContradiction
  intro h
  have htrue : isDecimalInteger (48 :: p :: rest) = true := bool_of_ne_false h
  rw [isDecimalInteger_iff_spec] at htrue
  have hpNotDigit : isDigit p = false := by
    rcases hp with h | h | h | h | h | h <;> { simp only [beq_iff_eq] at h; subst h; decide }
  rcases htrue with ⟨_, hdig⟩ | ⟨s, ds, hEq, hs, _, _⟩
  · have := hdig p (by simp)
    rw [hpNotDigit] at this; cases this
  · injection hEq with hs48 _
    subst hs48
    have : isSign 48 = false := by decide
    rw [this] at hs; cases hs

/-- Rejection of NUL bytes and non-ASCII bytes (`>= 128`). -/
theorem isDecimalInteger_ascii_bounds {bs : List UInt8} (h : isDecimalInteger bs = true) :
    bs ≠ [] ∧ (∀ s, isSign s = true → bs ≠ [s]) ∧ ∀ b ∈ bs, b ≠ 0 ∧ b < 128 := by
  rw [isDecimalInteger_iff_spec] at h
  have h128 : (128 : UInt8).toNat = 128 := rfl
  rcases h with ⟨hne, hdig⟩ | ⟨s, ds, rfl, hs, hne, hdig⟩
  · refine ⟨hne, ?_, ?_⟩
    · intro s hs heq
      subst heq
      have := hdig s (by simp)
      rw [isSign_not_isDigit hs] at this; cases this
    · intro b hb
      have hdb := hdig b hb
      simp only [isDigit, Bool.and_eq_true, decide_eq_true_eq] at hdb
      have hnat : 48 ≤ b.toNat ∧ b.toNat ≤ 57 := hdb
      refine ⟨?_, ?_⟩
      · intro h0; subst h0; simp at hnat
      · rw [UInt8.lt_iff_toNat_lt, h128]; omega
  · refine ⟨by simp, ?_, ?_⟩
    · intro s' _ heq
      injection heq with _ hnil
      exact hne hnil
    · intro b hb
      simp only [List.mem_cons] at hb
      rcases hb with rfl | hb
      · simp only [isSign, Bool.or_eq_true, beq_iff_eq] at hs
        rcases hs with rfl | rfl <;> exact ⟨by decide, by decide⟩
      · have hdb := hdig b hb
        simp only [isDigit, Bool.and_eq_true, decide_eq_true_eq] at hdb
        have hnat : 48 ≤ b.toNat ∧ b.toNat ≤ 57 := hdb
        refine ⟨?_, ?_⟩
        · intro h0; subst h0; simp at hnat
        · rw [UInt8.lt_iff_toNat_lt, h128]; omega

-- ----------------------------------------------------------------------------
-- 4.2 Theorems for `toLongSaturating`
-- ----------------------------------------------------------------------------

/-- Soundness and completeness: `toLongSaturating` matches `LeadingIntSpec`. -/
theorem toLongSaturating_iff_spec (bs : List UInt8) (v : Int) :
    toLongSaturating bs = some v ↔ LeadingIntSpec bs v := by
  constructor
  · intro h
    cases bs with
    | nil => simp [toLongSaturating] at h
    | cons b rest =>
      by_cases hsb : isSign b = true
      · simp only [toLongSaturating, hsb, ↓reduceIte] at h
        let ds := takeDigits rest
        change (if ds.isEmpty then none else
          match parseLongExact (b == 45) ds with
          | some v => some v
          | none => some (if (b == 45) = true then longMin else longMax)) = some v at h
        by_cases hds : ds.isEmpty = true
        · simp [ds, hds] at h
        · have hdsf : ds.isEmpty = false := Bool.eq_false_iff.mpr hds
          have hdsNe : ds ≠ [] := List.isEmpty_eq_false_iff.mp hdsf
          rcases takeDigits_decompose rest with ⟨tail, hEq, hDig, hTail⟩
          have hEq' : rest = ds ++ tail := hEq
          simp only [hdsf, Bool.false_eq_true, ↓reduceIte] at h
          have hsignPrefix :
              b :: rest = (if b == 45 then [45] else []) ++ ds ++ tail ∨
              b :: rest = [43] ++ ds ++ tail ∧ (b == 45) = false := by
            simp only [isSign, Bool.or_eq_true, beq_iff_eq] at hsb
            rcases hsb with rfl | rfl
            · right; exact ⟨by simp [hEq'], rfl⟩
            · left; simp [hEq']
          refine ⟨b == 45, ds, tail, hsignPrefix, hdsNe, hDig, hTail, ?_⟩
          cases hpe : parseLongExact (b == 45) ds with
          | some w =>
            rw [hpe] at h
            injection h with hw; subst hw
            by_cases hneg : (b == 45) = true
            · rw [hneg] at hpe
              rw [parseLongExact_true_iff] at hpe
              have hge : -(digitsValue ds : Int) ≥ longMin := hpe.1 ▸ hpe.2
              have hle : -(digitsValue ds : Int) ≤ longMax := by
                have : (0 : Int) ≤ (digitsValue ds : Int) := Int.natCast_nonneg _
                dsimp [longMax]; omega
              simp only [hneg, ↓reduceIte, clampLong]
              dsimp [longMin, longMax] at hge hle ⊢
              omega
            · have hnegf : (b == 45) = false := Bool.eq_false_iff.mpr hneg
              rw [hnegf] at hpe
              rw [parseLongExact_false_iff] at hpe
              have hle : (digitsValue ds : Int) ≤ longMax := hpe.1 ▸ hpe.2
              have hge : longMin ≤ (digitsValue ds : Int) := by
                have : (0 : Int) ≤ (digitsValue ds : Int) := Int.natCast_nonneg _
                dsimp [longMin]; omega
              simp only [hnegf, Bool.false_eq_true, ↓reduceIte, clampLong]
              dsimp [longMin, longMax] at hge hle ⊢
              omega
          | none =>
            rw [hpe] at h
            injection h with hw; subst hw
            by_cases hneg : (b == 45) = true
            · rw [hneg] at hpe
              have hlt : -(digitsValue ds : Int) < longMin := by
                apply Classical.byContradiction
                intro hge
                have hge' : longMin ≤ -(digitsValue ds : Int) := Int.not_lt.mp hge
                have hs := (parseLongExact_true_iff ds (-(digitsValue ds : Int))).mpr ⟨rfl, hge'⟩
                rw [hpe] at hs; cases hs
              simp only [hneg, ↓reduceIte, clampLong]
              omega
            · have hnegf : (b == 45) = false := Bool.eq_false_iff.mpr hneg
              rw [hnegf] at hpe
              have hgt : (digitsValue ds : Int) > longMax := by
                apply Classical.byContradiction
                intro hle
                have hle' : (digitsValue ds : Int) ≤ longMax := Int.not_lt.mp hle
                have hs := (parseLongExact_false_iff ds (digitsValue ds : Int)).mpr ⟨rfl, hle'⟩
                rw [hpe] at hs; cases hs
              simp only [hnegf, Bool.false_eq_true, ↓reduceIte, clampLong]
              dsimp [longMin, longMax] at hgt ⊢
              omega
      · have hsf : isSign b = false := Bool.eq_false_iff.mpr hsb
        simp only [toLongSaturating, hsf, Bool.false_eq_true, ↓reduceIte] at h
        let ds := takeDigits (b :: rest)
        change (if ds.isEmpty then none else
          match parseLongExact false ds with
          | some v => some v
          | none => some longMax) = some v at h
        by_cases hds : ds.isEmpty = true
        · simp [ds, hds] at h
        · have hdsf : ds.isEmpty = false := Bool.eq_false_iff.mpr hds
          have hdsNe : ds ≠ [] := List.isEmpty_eq_false_iff.mp hdsf
          rcases takeDigits_decompose (b :: rest) with ⟨tail, hEq, hDig, hTail⟩
          have hEq' : b :: rest = ds ++ tail := hEq
          simp only [hdsf, Bool.false_eq_true, ↓reduceIte] at h
          refine ⟨false, ds, tail, Or.inl (by simp [hEq']), hdsNe, hDig, hTail, ?_⟩
          cases hpe : parseLongExact false ds with
          | some w =>
            rw [hpe] at h
            injection h with hw; subst hw
            rw [parseLongExact_false_iff] at hpe
            have hle : (digitsValue ds : Int) ≤ longMax := hpe.1 ▸ hpe.2
            have hge : longMin ≤ (digitsValue ds : Int) := by
              have : (0 : Int) ≤ (digitsValue ds : Int) := Int.natCast_nonneg _
              dsimp [longMin]; omega
            simp only [Bool.false_eq_true, ↓reduceIte, clampLong]
            dsimp [longMin, longMax] at hge hle ⊢
            omega
          | none =>
            rw [hpe] at h
            injection h with hw; subst hw
            have hgt : (digitsValue ds : Int) > longMax := by
              apply Classical.byContradiction
              intro hle
              have hle' : (digitsValue ds : Int) ≤ longMax := Int.not_lt.mp hle
              have hs := (parseLongExact_false_iff ds (digitsValue ds : Int)).mpr ⟨rfl, hle'⟩
              rw [hpe] at hs; cases hs
            simp only [Bool.false_eq_true, ↓reduceIte, clampLong]
            dsimp [longMin, longMax] at hgt ⊢
            omega
  · rintro ⟨neg, ds, tail, hprefix, hdsNe, hDig, hTail, hv⟩
    rcases hprefix with hpref | ⟨hpref, hnegF⟩
    · cases neg with
      | true =>
        simp only [↓reduceIte, List.cons_append, List.nil_append] at hpref
        subst hpref
        have hSign : isSign 45 = true := by decide
        have hTake : takeDigits (ds ++ tail) = ds := by
          rcases hTail with rfl | ⟨t, rest, rfl, ht⟩
          · simp [takeDigits_eq_self_of_all hDig]
          · exact takeDigits_append_nonDigit rest hDig ht
        have hne : ds.isEmpty = false := List.isEmpty_eq_false_iff.mpr hdsNe
        simp only [toLongSaturating, hSign, ↓reduceIte, beq_self_eq_true, hTake, hne,
          Bool.false_eq_true]
        dsimp only at hv
        by_cases hlt : -(digitsValue ds : Int) < longMin
        · have hnone : parseLongExact true ds = none := by
            apply Classical.byContradiction
            intro hs
            cases hpe : parseLongExact true ds with
            | none => exact hs hpe
            | some w =>
              rw [parseLongExact_true_iff] at hpe
              omega
          rw [hnone]
          simp only [Option.some.injEq]
          simp only [clampLong] at hv
          dsimp [longMin, longMax] at hv hlt ⊢
          omega
        · have hge : longMin ≤ -(digitsValue ds : Int) := Int.not_lt.mp hlt
          have hsome : parseLongExact true ds = some (-(digitsValue ds : Int)) :=
            (parseLongExact_true_iff ds _).mpr ⟨rfl, hge⟩
          rw [hsome]
          simp only [Option.some.injEq]
          simp only [clampLong] at hv
          dsimp [longMin, longMax] at hv hge ⊢
          omega
      | false =>
        simp only [Bool.false_eq_true, ↓reduceIte, List.nil_append] at hpref
        cases ds with
        | nil => exact absurd rfl hdsNe
        | cons d rest =>
          have hdDig : isDigit d = true := hDig d (by simp)
          have hdNotSign : isSign d = false := by
            apply Classical.byContradiction
            intro hs
            have hst : isSign d = true := bool_of_ne_false hs
            rw [isSign_not_isDigit hst] at hdDig; cases hdDig
          have hTake : takeDigits ((d :: rest) ++ tail) = d :: rest := by
            rcases hTail with rfl | ⟨t, r, rfl, ht⟩
            · simp [takeDigits_eq_self_of_all hDig]
            · exact takeDigits_append_nonDigit r hDig ht
          have hne : (d :: rest).isEmpty = false := rfl
          rw [hpref]
          simp only [List.cons_append, toLongSaturating, hdNotSign, Bool.false_eq_true, ↓reduceIte]
          change (let ds := takeDigits ((d :: rest) ++ tail);
              if ds.isEmpty then none else
                match parseLongExact false ds with
                | some v => some v
                | none => some longMax) = some v
          dsimp only
          rw [hTake, hne]
          dsimp only at hv
          by_cases hgt : (digitsValue (d :: rest) : Int) > longMax
          · have hnone : parseLongExact false (d :: rest) = none := by
              apply Classical.byContradiction
              intro hs
              cases hpe : parseLongExact false (d :: rest) with
              | none => exact hs hpe
              | some w =>
                rw [parseLongExact_false_iff] at hpe
                omega
            rw [hnone]
            simp only [Bool.false_eq_true, ↓reduceIte, Option.some.injEq]
            simp only [clampLong] at hv
            dsimp [longMin, longMax] at hv hgt ⊢
            omega
          · have hle : (digitsValue (d :: rest) : Int) ≤ longMax := Int.not_lt.mp hgt
            have hsome : parseLongExact false (d :: rest) = some (digitsValue (d :: rest) : Int) :=
              (parseLongExact_false_iff (d :: rest) _).mpr ⟨rfl, hle⟩
            rw [hsome]
            simp only [Bool.false_eq_true, ↓reduceIte, Option.some.injEq]
            simp only [clampLong] at hv
            dsimp [longMin, longMax] at hv hle ⊢
            omega
    · subst hnegF
      simp only [List.cons_append, List.nil_append] at hpref
      subst hpref
      have hSign : isSign 43 = true := by decide
      have hTake : takeDigits (ds ++ tail) = ds := by
        rcases hTail with rfl | ⟨t, rest, rfl, ht⟩
        · simp [takeDigits_eq_self_of_all hDig]
        · exact takeDigits_append_nonDigit rest hDig ht
      have hne : ds.isEmpty = false := List.isEmpty_eq_false_iff.mpr hdsNe
      simp only [toLongSaturating, hSign, ↓reduceIte, hTake, hne, Bool.false_eq_true]
      have h43ne45 : ((43 : UInt8) == 45) = false := by decide
      rw [h43ne45]
      dsimp only at hv
      by_cases hgt : (digitsValue ds : Int) > longMax
      · have hnone : parseLongExact false ds = none := by
          apply Classical.byContradiction
          intro hs
          cases hpe : parseLongExact false ds with
          | none => exact hs hpe
          | some w =>
            rw [parseLongExact_false_iff] at hpe
            omega
        rw [hnone]
        simp only [Bool.false_eq_true, ↓reduceIte, Option.some.injEq]
        simp only [clampLong] at hv
        dsimp [longMin, longMax] at hv hgt ⊢
        omega
      · have hle : (digitsValue ds : Int) ≤ longMax := Int.not_lt.mp hgt
        have hsome : parseLongExact false ds = some (digitsValue ds : Int) :=
          (parseLongExact_false_iff ds _).mpr ⟨rfl, hle⟩
        rw [hsome]
        simp only [Option.some.injEq]
        simp only [clampLong] at hv
        dsimp [longMin, longMax] at hv hle ⊢
        omega

private theorem evalDigitsNat_eq_add (acc : Nat) (ds : List UInt8) :
    evalDigitsNat acc ds = acc * 10 ^ ds.length + digitsValue ds := by
  induction ds generalizing acc with
  | nil =>
    change evalDigitsNat acc [] = acc * 10 ^ [].length + evalDigitsNat 0 []
    have h1 : evalDigitsNat acc [] = acc := rfl
    have h2 : evalDigitsNat 0 [] = 0 := rfl
    rw [h1, h2]
    simp only [List.length_nil, Nat.pow_zero, Nat.mul_one, Nat.add_zero]
  | cons b bs ih =>
    have h1 : evalDigitsNat acc (b :: bs) = evalDigitsNat (acc * 10 + digitVal b) bs := rfl
    have h2 : digitsValue (b :: bs) = evalDigitsNat (digitVal b) bs := by
      unfold digitsValue
      have h0 : evalDigitsNat 0 (b :: bs) = evalDigitsNat (0 * 10 + digitVal b) bs := rfl
      rw [h0, Nat.zero_mul, Nat.zero_add]
    rw [h1, h2, ih (acc * 10 + digitVal b), ih (digitVal b)]
    simp only [List.length_cons]
    have hpow : 10 ^ (bs.length + 1) = 10 * 10 ^ bs.length := by
      rw [Nat.pow_succ, Nat.mul_comm]
    rw [Nat.add_mul, Nat.mul_assoc, ← hpow, Nat.add_assoc]

private theorem digitsValue_leading_zero (ds : List UInt8) :
    digitsValue (48 :: ds) = digitsValue ds := by
  have h0 : 0 * 10 + digitVal 48 = 0 := by decide
  change evalDigitsNat (0 * 10 + digitVal 48) ds = evalDigitsNat 0 ds
  rw [h0]

/-- Exactness & overflow saturation: every accepted `toLongSaturating` result either matches the exact
    positional decimal value (when in `[longMin, longMax]`) or saturates at `longMin`/`longMax`. -/
theorem toLongSaturating_exact_and_bounded {bs : List UInt8} {v : Int}
    (h : toLongSaturating bs = some v) :
    longMin ≤ v ∧ v ≤ longMax ∧
    ∃ (neg : Bool) (ds tail : List UInt8),
      (bs = (if neg then [45] else []) ++ ds ++ tail ∨ bs = [43] ++ ds ++ tail ∧ neg = false) ∧
      ds ≠ [] ∧ (∀ b ∈ ds, isDigit b = true) ∧
      (tail = [] ∨ ∃ t rest, tail = t :: rest ∧ isDigit t = false) ∧
      let signedVal : Int := if neg then -(digitsValue ds : Int) else (digitsValue ds : Int)
      v = clampLong signedVal ∧
      (longMin ≤ signedVal ∧ signedVal ≤ longMax → v = signedVal) ∧
      (signedVal > longMax → v = longMax) ∧
      (signedVal < longMin → v = longMin) := by
  rw [toLongSaturating_iff_spec] at h
  rcases h with ⟨neg, ds, tail, hshape, hne, hdig, htail, hv⟩
  refine ⟨?_, ?_, neg, ds, tail, hshape, hne, hdig, htail, hv, ?_, ?_, ?_⟩
  · rw [hv]; simp only [clampLong]; dsimp [longMin, longMax]; split; omega; split <;> omega
  · rw [hv]; simp only [clampLong]; dsimp [longMin, longMax]; split; omega; split <;> omega
  · intro hr; rw [hv]; simp only [clampLong]; dsimp [longMin, longMax] at *
    by_cases h1 : (if neg then -(digitsValue ds : Int) else (digitsValue ds : Int)) < -9223372036854775808
    · omega
    · by_cases h2 : (if neg then -(digitsValue ds : Int) else (digitsValue ds : Int)) > 9223372036854775807
      · omega
      · simp [h1, h2]
  · intro hgt; rw [hv]; simp only [clampLong]; dsimp [longMin, longMax] at *
    by_cases h1 : (if neg then -(digitsValue ds : Int) else (digitsValue ds : Int)) < -9223372036854775808
    · omega
    · by_cases h2 : (if neg then -(digitsValue ds : Int) else (digitsValue ds : Int)) > 9223372036854775807
      · simp [h1, h2]
      · omega
  · intro hlt; rw [hv]; simp only [clampLong]; dsimp [longMin, longMax] at *
    by_cases h1 : (if neg then -(digitsValue ds : Int) else (digitsValue ds : Int)) < -9223372036854775808
    · simp [h1]
    · omega

/-- Leading-zero invariance: prepending `'0'` to any non-empty digit run leaves `toLongSaturating` unchanged. -/
theorem toLongSaturating_leading_zero_invariance (ds tail : List UInt8)
    (hne : ds ≠ []) (hdig : ∀ b ∈ ds, isDigit b = true) :
    toLongSaturating (48 :: ds ++ tail) = toLongSaturating (ds ++ tail) ∧
    toLongSaturating (43 :: 48 :: ds ++ tail) = toLongSaturating (43 :: ds ++ tail) ∧
    toLongSaturating (45 :: 48 :: ds ++ tail) = toLongSaturating (45 :: ds ++ tail) := by
  have h0d : isDigit 48 = true := by decide
  have hsplit : ∃ (dsFull restTail : List UInt8),
      (ds ++ tail) = dsFull ++ restTail ∧
      dsFull ≠ [] ∧ (∀ b ∈ dsFull, isDigit b = true) ∧
      (restTail = [] ∨ ∃ t r, restTail = t :: r ∧ isDigit t = false) := by
    obtain ⟨r, h1, h2, h3⟩ := takeDigits_decompose (ds ++ tail)
    cases htd : takeDigits (ds ++ tail) with
    | nil =>
      cases ds with
      | nil => exact absurd rfl hne
      | cons d rest => have := hdig d (by simp); simp [takeDigits, this] at htd
    | cons a as =>
      rw [htd] at h1 h2
      exact ⟨a :: as, r, h1, by simp, h2, h3⟩
  rcases hsplit with ⟨dsFull, restTail, hdtEq, hneFull, hdigFull, hstopFull⟩
  have hspec_un1 : LeadingIntSpec (ds ++ tail) (clampLong (digitsValue dsFull : Int)) :=
    ⟨false, dsFull, restTail, Or.inl (by simpa using hdtEq), hneFull, hdigFull, hstopFull, rfl⟩
  have hspec_un0 : LeadingIntSpec (48 :: ds ++ tail) (clampLong (digitsValue (48 :: dsFull) : Int)) :=
    ⟨false, 48 :: dsFull, restTail, Or.inl (by simpa [List.cons_append] using congrArg (48 :: ·) hdtEq),
      by simp, fun b hb => by rcases List.mem_cons.mp hb with rfl | hb'; exact h0d; exact hdigFull b hb',
      hstopFull, rfl⟩
  have hspec_pl1 : LeadingIntSpec (43 :: ds ++ tail) (clampLong (digitsValue dsFull : Int)) :=
    ⟨false, dsFull, restTail, Or.inr ⟨by simpa [List.cons_append] using congrArg (43 :: ·) hdtEq, rfl⟩,
      hneFull, hdigFull, hstopFull, rfl⟩
  have hspec_pl0 : LeadingIntSpec (43 :: 48 :: ds ++ tail) (clampLong (digitsValue (48 :: dsFull) : Int)) :=
    ⟨false, 48 :: dsFull, restTail, Or.inr ⟨by simpa [List.cons_append] using congrArg (fun l => 43 :: 48 :: l) hdtEq, rfl⟩,
      by simp, fun b hb => by rcases List.mem_cons.mp hb with rfl | hb'; exact h0d; exact hdigFull b hb',
      hstopFull, rfl⟩
  have hspec_mi1 : LeadingIntSpec (45 :: ds ++ tail) (clampLong (-(digitsValue dsFull : Int))) :=
    ⟨true, dsFull, restTail, Or.inl (by simpa [List.cons_append] using congrArg (45 :: ·) hdtEq),
      hneFull, hdigFull, hstopFull, rfl⟩
  have hspec_mi0 : LeadingIntSpec (45 :: 48 :: ds ++ tail) (clampLong (-(digitsValue (48 :: dsFull) : Int))) :=
    ⟨true, 48 :: dsFull, restTail, Or.inl (by simpa [List.cons_append] using congrArg (fun l => 45 :: 48 :: l) hdtEq),
      by simp, fun b hb => by rcases List.mem_cons.mp hb with rfl | hb'; exact h0d; exact hdigFull b hb',
      hstopFull, rfl⟩
  have hdvFull : digitsValue (48 :: dsFull) = digitsValue dsFull := digitsValue_leading_zero dsFull
  rw [hdvFull] at hspec_un0 hspec_pl0 hspec_mi0
  refine ⟨?_, ?_, ?_⟩
  · rw [(toLongSaturating_iff_spec _ _).mpr hspec_un0, (toLongSaturating_iff_spec _ _).mpr hspec_un1]
  · rw [(toLongSaturating_iff_spec _ _).mpr hspec_pl0, (toLongSaturating_iff_spec _ _).mpr hspec_pl1]
  · rw [(toLongSaturating_iff_spec _ _).mpr hspec_mi0, (toLongSaturating_iff_spec _ _).mpr hspec_mi1]

/-- Exactness when in bounds, and saturation when overflowing `longMax` or underflowing `longMin`. -/
theorem toLongSaturating_clamps_and_exact {bs : List UInt8} (hdec : isDecimalInteger bs = true) :
    ∃ (neg : Bool) (ds : List UInt8),
      (bs = (if neg then [45] else []) ++ ds ∨ bs = [43] ++ ds ∧ neg = false) ∧
      ds ≠ [] ∧ (∀ b ∈ ds, isDigit b = true) ∧
      let x : Int := if neg then -(digitsValue ds : Int) else (digitsValue ds : Int)
      (longMin ≤ x ∧ x ≤ longMax → toLongSaturating bs = some x) ∧
      (x > longMax → toLongSaturating bs = some longMax) ∧
      (x < longMin → toLongSaturating bs = some longMin) := by
  rw [isDecimalInteger_iff_spec] at hdec
  rcases hdec with ⟨hne, hdig⟩ | ⟨s, ds, rfl, hs, hne, hdig⟩
  · refine ⟨false, bs, Or.inl (by simp), hne, hdig, ?_⟩
    have hspec : LeadingIntSpec bs (clampLong (digitsValue bs : Int)) :=
      ⟨false, bs, [], Or.inl (by simp), hne, hdig, Or.inl rfl, rfl⟩
    have hsat := (toLongSaturating_iff_spec bs _).mpr hspec
    have hnn : (0 : Int) ≤ (digitsValue bs : Int) := Int.natCast_nonneg _
    refine ⟨fun h => ?_, fun h => ?_, fun h => ?_⟩
    · rw [hsat]; simp [clampLong]; dsimp [longMin, longMax] at *; omega
    · rw [hsat]; simp [clampLong]; dsimp [longMin, longMax] at *; omega
    · exfalso; dsimp [longMin] at h; omega
  · simp only [isSign, Bool.or_eq_true, beq_iff_eq] at hs
    rcases hs with rfl | rfl
    · refine ⟨false, ds, Or.inr ⟨rfl, rfl⟩, hne, hdig, ?_⟩
      have hspec : LeadingIntSpec (43 :: ds) (clampLong (digitsValue ds : Int)) :=
        ⟨false, ds, [], Or.inr ⟨by simp, rfl⟩, hne, hdig, Or.inl rfl, rfl⟩
      have hsat := (toLongSaturating_iff_spec (43 :: ds) _).mpr hspec
      have hnn : (0 : Int) ≤ (digitsValue ds : Int) := Int.natCast_nonneg _
      refine ⟨fun h => ?_, fun h => ?_, fun h => ?_⟩
      · rw [hsat]; simp [clampLong]; dsimp [longMin, longMax] at *; omega
      · rw [hsat]; simp [clampLong]; dsimp [longMin, longMax] at *; omega
      · exfalso; dsimp [longMin] at h; omega
    · refine ⟨true, ds, Or.inl (by simp), hne, hdig, ?_⟩
      have hspec : LeadingIntSpec (45 :: ds) (clampLong (-(digitsValue ds : Int))) :=
        ⟨true, ds, [], Or.inl (by simp), hne, hdig, Or.inl rfl, rfl⟩
      have hsat := (toLongSaturating_iff_spec (45 :: ds) _).mpr hspec
      have hnn : (0 : Int) ≤ (digitsValue ds : Int) := Int.natCast_nonneg _
      refine ⟨fun h => ?_, fun h => ?_, fun h => ?_⟩
      · rw [hsat]; simp [clampLong]; dsimp [longMin, longMax] at *; omega
      · exfalso; dsimp [longMax] at h; omega
      · rw [hsat]; simp [clampLong]; dsimp [longMin, longMax] at *; omega

/-- `strtoll` termination: appending any non-digit delimiter and arbitrary suffix leaves the result unchanged;
    also leading blanks are rejected and `"0x..."` parses only the leading `'0'`. -/
theorem toLongSaturating_prefix_and_rejects (bs : List UInt8) :
    (∀ b, isBlank b = true → toLongSaturating (b :: bs) = none) ∧
    toLongSaturating (48 :: 120 :: bs) = some 0 ∧
    (∀ t rest, isDigit t = false → isDecimalInteger bs = true →
      toLongSaturating (bs ++ t :: rest) = toLongSaturating bs) := by
  refine ⟨?_, ?_, ?_⟩
  · intro b hb
    have hns : isSign b = false := by
      simp only [isBlank, Bool.or_eq_true, beq_iff_eq] at hb
      rcases hb with rfl | rfl <;> decide
    have hnd : isDigit b = false := by
      simp only [isBlank, Bool.or_eq_true, beq_iff_eq] at hb
      rcases hb with rfl | rfl <;> decide
    simp [toLongSaturating, hns, takeDigits, hnd]
  · have hspec : LeadingIntSpec (48 :: 120 :: bs) (clampLong (digitsValue [48] : Int)) :=
      ⟨false, [48], 120 :: bs, Or.inl rfl, by decide,
        fun b hb => by simp at hb; subst hb; decide,
        Or.inr ⟨120, bs, rfl, by decide⟩, rfl⟩
    have h := (toLongSaturating_iff_spec (48 :: 120 :: bs) _).mpr hspec
    have h0 : clampLong (digitsValue [48] : Int) = 0 := by decide
    rw [h0] at h
    exact h
  · intro t rest ht hdec
    rw [isDecimalInteger_iff_spec] at hdec
    rcases hdec with ⟨hne, hdig⟩ | ⟨s, ds, rfl, hs, hne, hdig⟩
    · cases bs with
      | nil => exact absurd rfl hne
      | cons d l =>
        have hspec1 : LeadingIntSpec (d :: l) (clampLong (digitsValue (d :: l) : Int)) :=
          ⟨false, d :: l, [], Or.inl (by simp), hne, hdig, Or.inl rfl, rfl⟩
        have hspec2 : LeadingIntSpec ((d :: l) ++ t :: rest) (clampLong (digitsValue (d :: l) : Int)) :=
          ⟨false, d :: l, t :: rest, Or.inl (by simp), hne, hdig, Or.inr ⟨t, rest, rfl, ht⟩, rfl⟩
        rw [(toLongSaturating_iff_spec _ _).mpr hspec2, (toLongSaturating_iff_spec _ _).mpr hspec1]
    · simp only [isSign, Bool.or_eq_true, beq_iff_eq] at hs
      rcases hs with rfl | rfl
      · have hspec1 : LeadingIntSpec (43 :: ds) (clampLong (digitsValue ds : Int)) :=
          ⟨false, ds, [], Or.inr ⟨by simp, rfl⟩, hne, hdig, Or.inl rfl, rfl⟩
        have hspec2 : LeadingIntSpec ((43 :: ds) ++ t :: rest) (clampLong (digitsValue ds : Int)) :=
          ⟨false, ds, t :: rest, Or.inr ⟨by simp, rfl⟩, hne, hdig, Or.inr ⟨t, rest, rfl, ht⟩, rfl⟩
        rw [(toLongSaturating_iff_spec _ _).mpr hspec2, (toLongSaturating_iff_spec _ _).mpr hspec1]
      · have hspec1 : LeadingIntSpec (45 :: ds) (clampLong (-(digitsValue ds : Int))) :=
          ⟨true, ds, [], Or.inl (by simp), hne, hdig, Or.inl rfl, rfl⟩
        have hspec2 : LeadingIntSpec ((45 :: ds) ++ t :: rest) (clampLong (-(digitsValue ds : Int))) :=
          ⟨true, ds, t :: rest, Or.inl (by simp), hne, hdig, Or.inr ⟨t, rest, rfl, ht⟩, rfl⟩
        rw [(toLongSaturating_iff_spec _ _).mpr hspec2, (toLongSaturating_iff_spec _ _).mpr hspec1]

-- ----------------------------------------------------------------------------
-- 4.3 Theorems for `readInt`
-- ----------------------------------------------------------------------------

/-- Soundness and completeness: `readInt` matches `ReadIntSpec`. -/
theorem readInt_iff_spec (bs : List UInt8) (start : Nat) (minD maxD v : Int) (nextIdx : Nat) :
    readInt bs start minD maxD = some (v, nextIdx) ↔ ReadIntSpec bs start minD maxD v nextIdx := by
  constructor
  · intro h
    by_cases hcond : start < bs.length ∧ maxD > 0
    · have hcondB : (start < bs.length && maxD > 0) = true := by
        simp [hcond.1, hcond.2]
      simp only [readInt, hcondB, ↓reduceIte] at h
      let ds := takeUpToDigits maxD.toNat (bs.drop start)
      change (if (ds.length : Int) < minD then none
        else if ds.length == 0 then some (0, start)
        else match ds.foldl stepInt (some 0) with
          | none => none
          | some v => some (v, start + ds.length)) = some (v, nextIdx) at h
      by_cases hmin : (ds.length : Int) < minD
      · simp [ds, hmin] at h
      · have hge : (ds.length : Int) ≥ minD := Int.not_lt.mp hmin
        simp only [ds, hmin, ↓reduceIte] at h
        rcases takeUpToDigits_decompose maxD.toNat (bs.drop start) with
          ⟨tail, hEq, hDig, hLen, hStop⟩
        have hEq' : bs.drop start = ds ++ tail := hEq
        by_cases hzero : (ds.length == 0) = true
        · have hnil : ds = [] := List.length_eq_zero_iff.mp (beq_iff_eq.mp hzero)
          have htakeNil : takeUpToDigits maxD.toNat (bs.drop start) = [] := hnil
          rw [htakeNil] at h
          simp only [List.length_nil, BEq.refl, ↓reduceIte, Option.some.injEq, Prod.mk.injEq] at h
          rcases h with ⟨hv, hnext⟩
          rw [htakeNil] at hEq hDig hLen hStop
          rw [hnil] at hge
          simp only [ReadIntSpec, hcond]
          exact ⟨[], tail, hEq, hDig, hLen, hStop, hge, by decide, hv.symm, hnext.symm⟩
        · have hzerof : (ds.length == 0) = false := Bool.eq_false_iff.mpr hzero
          have htakeNZ : ((takeUpToDigits maxD.toNat (bs.drop start)).length == 0) = false := hzerof
          rw [htakeNZ] at h
          simp only [Bool.false_eq_true, ↓reduceIte] at h
          cases hfold : ds.foldl stepInt (some 0) with
          | none =>
            have hfold' : List.foldl stepInt (some 0) (takeUpToDigits maxD.toNat (bs.drop start)) = none := hfold
            rw [hfold'] at h; cases h
          | some w =>
            have hfold' : List.foldl stepInt (some 0) (takeUpToDigits maxD.toNat (bs.drop start)) = some w := hfold
            rw [hfold'] at h
            injection h with hp
            injection hp with hw hnext
            have h0cast : (0 : Int) = ((0 : Nat) : Int) := rfl
            rw [h0cast] at hfold
            have hspec := (foldl_stepInt_iff (by decide : (0 : Int) ≤ intMax) ds w).mp hfold
            simp only [ReadIntSpec, hcond]
            refine ⟨ds, tail, hEq', hDig, hLen, hStop, hge, ?_, ?_, hnext.symm⟩
            · simpa [digitsValue, hspec.1] using hspec.2
            · unfold digitsValue; rw [← hw, hspec.1]
    · have hcondB : (decide (start < bs.length) && decide (maxD > 0)) = false := by
        by_cases h1 : start < bs.length <;> by_cases h2 : maxD > 0 <;> simp_all
      simp only [readInt, hcondB, Bool.false_eq_true, ↓reduceIte, List.length_nil] at h
      have h0cast : ((0 : Nat) : Int) = (0 : Int) := rfl
      rw [h0cast] at h
      by_cases hmin : (0 : Int) < minD
      · simp [hmin] at h
      · have hminLe : minD ≤ 0 := Int.not_lt.mp hmin
        rw [ite_eq_right (fun hlt => absurd hlt hmin)] at h
        simp only [BEq.refl, ↓reduceIte, Option.some.injEq, Prod.mk.injEq] at h
        rcases h with ⟨hv, hnext⟩
        simp only [ReadIntSpec, hcond]
        exact ⟨hminLe, hv.symm, hnext.symm⟩
  · intro h
    by_cases hcond : start < bs.length ∧ maxD > 0
    · simp only [ReadIntSpec, hcond] at h
      rcases h with ⟨ds, tail, hEq, hDig, hLen, hStop, hge, hmax, hv, hnext⟩
      rcases takeUpToDigits_decompose maxD.toNat (bs.drop start) with
        ⟨tail', hEq', hDig', hLen', hStop'⟩
      have ⟨hdsEq, _⟩ := decompose_upTo_unique (hEq'.symm.trans hEq)
        hDig' hDig hLen' hLen hStop' hStop
      have hcondB : (start < bs.length && maxD > 0) = true := by
        simp [hcond.1, hcond.2]
      simp only [readInt, hcondB, ↓reduceIte]
      rw [hdsEq]
      have hnotLt : ¬((ds.length : Int) < minD) := Int.not_lt.mpr hge
      simp only [hnotLt, ↓reduceIte]
      by_cases hzero : (ds.length == 0) = true
      · have hnil : ds = [] := List.length_eq_zero_iff.mp (beq_iff_eq.mp hzero)
        subst hnil
        have hd0 : digitsValue [] = 0 := rfl
        rw [hd0] at hv
        simp only [List.length_nil, BEq.refl, ↓reduceIte, Option.some.injEq, Prod.mk.injEq]
        exact ⟨by simpa using hv.symm, by simpa using hnext.symm⟩
      · have hzerof : (ds.length == 0) = false := Bool.eq_false_iff.mpr hzero
        simp only [hzerof, Bool.false_eq_true, ↓reduceIte]
        have hfold := (foldl_stepInt_iff (by decide : (0 : Int) ≤ intMax) ds (digitsValue ds : Int)).mpr
          ⟨rfl, hmax⟩
        have h0cast : ((0 : Nat) : Int) = (0 : Int) := rfl
        rw [h0cast] at hfold
        unfold digitsValue at hfold
        rw [hfold]
        simp only [Option.some.injEq, Prod.mk.injEq]
        exact ⟨hv.symm, hnext.symm⟩
    · simp only [ReadIntSpec, hcond] at h
      rcases h with ⟨hminLe, hv, hnext⟩
      have hcondB : (decide (start < bs.length) && decide (maxD > 0)) = false := by
        by_cases h1 : start < bs.length <;> by_cases h2 : maxD > 0 <;> simp_all
      have hnotLt : ¬((0 : Int) < minD) := Int.not_lt.mpr hminLe
      unfold readInt
      dsimp only
      rw [hcondB]
      simp only [Bool.false_eq_true, ↓reduceIte, List.length_nil]
      have h0cast : ((0 : Nat) : Int) = (0 : Int) := rfl
      rw [h0cast, ite_eq_right (fun hlt => absurd hlt hnotLt)]
      simp only [BEq.refl, ↓reduceIte, Option.some.injEq, Prod.mk.injEq]
      exact ⟨hv.symm, hnext.symm⟩

/-- Range / overflow freedom: `readInt` produces a non-negative 32-bit `int` in `[0, intMax]`. -/
theorem readInt_range {bs : List UInt8} {start : Nat} {minD maxD v : Int} {nextIdx : Nat}
    (h : readInt bs start minD maxD = some (v, nextIdx)) :
    0 ≤ v ∧ v ≤ intMax := by
  rw [readInt_iff_spec] at h
  by_cases hcond : start < bs.length ∧ maxD > 0
  · simp only [ReadIntSpec, hcond] at h
    rcases h with ⟨ds, _, _, _, _, _, _, hmax, hv, _⟩
    subst hv
    exact ⟨Int.natCast_nonneg _, hmax⟩
  · simp only [ReadIntSpec, hcond] at h
    rcases h with ⟨_, hv, _⟩
    subst hv
    decide

/-- Cursor bounds, monotonicity, digit count, and all-digits invariant on success. -/
theorem readInt_cursor_and_digits {bs : List UInt8} {start : Nat} {minD maxD v : Int} {nextIdx : Nat}
    (hstart : start ≤ bs.length) (h : readInt bs start minD maxD = some (v, nextIdx)) :
    start ≤ nextIdx ∧ nextIdx ≤ bs.length ∧
    (nextIdx - start : Int) ≥ minD ∧
    (maxD > 0 → nextIdx - start ≤ maxD.toNat) ∧
    (maxD ≤ 0 → nextIdx = start) ∧
    (∀ b ∈ (bs.drop start).take (nextIdx - start), isDigit b = true) := by
  rw [readInt_iff_spec] at h
  by_cases hcond : start < bs.length ∧ maxD > 0
  · simp only [ReadIntSpec, hcond] at h
    rcases h with ⟨ds, tail, hEq, hDig, hLen, _, hge, _, _, hnext⟩
    have hdropLen : (bs.drop start).length = bs.length - start := List.length_drop
    have hsumLen : ds.length + tail.length = bs.length - start := by
      have hlen := congrArg List.length hEq
      rw [List.length_append, hdropLen] at hlen
      exact hlen.symm
    have htake : (bs.drop start).take (nextIdx - start) = ds := by
      rw [hnext, Nat.add_sub_cancel_left, hEq, List.take_left]
    refine ⟨by omega, by omega, by omega, fun _ => by omega, fun hm => by omega, ?_⟩
    rw [htake]
    exact hDig
  · simp only [ReadIntSpec, hcond] at h
    rcases h with ⟨hminLe, _, hnext⟩
    rw [hnext]
    refine ⟨Nat.le_refl start, hstart, by omega, fun hm => by omega, fun _ => rfl, ?_⟩
    simp

/-- Rejection of sign/blank/NUL/non-digit when `minDigits >= 1`. -/
theorem readInt_rejects_non_digit {bs : List UInt8} {start : Nat} {minD maxD : Int} {b : UInt8}
    (hmin : 1 ≤ minD) (hat : bs[start]? = some b) (hnd : isDigit b = false) :
    readInt bs start minD maxD = none := by
  apply Classical.byContradiction
  intro h
  cases hres : readInt bs start minD maxD with
  | none => exact h hres
  | some p =>
    rcases p with ⟨v, nextIdx⟩
    have hlt : start < bs.length := (List.getElem?_eq_some_iff.mp hat).1
    have hspec := (readInt_iff_spec bs start minD maxD v nextIdx).mp hres
    by_cases hmax : maxD > 0
    · have hcond : start < bs.length ∧ maxD > 0 := ⟨hlt, hmax⟩
      simp only [ReadIntSpec, hcond] at hspec
      rcases hspec with ⟨ds, _, hEq, hDig, _, _, hge, _, _, _⟩
      cases ds with
      | nil => simp at hge; omega
      | cons d rest =>
        have hdrop0 : (bs.drop start)[0]? = some b := by
          simpa [List.getElem?_drop] using hat
        rw [hEq] at hdrop0
        simp only [List.cons_append, List.getElem?_cons_zero, Option.some.injEq] at hdrop0
        have hd := hDig d (by simp)
        rw [hdrop0] at hd
        rw [hd] at hnd
        cases hnd
    · have hcond : ¬(start < bs.length ∧ maxD > 0) := fun hc => hmax hc.2
      unfold ReadIntSpec at hspec
      rw [ite_eq_right (fun hc => absurd hc hcond)] at hspec
      omega

/-- Signed `readIntSigned` rejects negative `start` without reading or advancing the cursor. -/
theorem readIntSigned_rejects_negative_start (bs : List UInt8) (start minD maxD : Int)
    (hneg : start < 0) :
    readIntSigned bs start minD maxD = none := by
  simp [readIntSigned, hneg]

/-- Cursor non-mutation on `PARSE_ERROR`: whenever `readIntSigned` fails, `readIntExec` returns `(false, 0, start)`. -/
theorem readIntExec_cursor_unchanged_on_error (bs : List UInt8) (start minD maxD : Int)
    (herr : readIntSigned bs start minD maxD = none) :
    readIntExec bs start minD maxD = (false, 0, start) := by
  simp [readIntExec, herr]

/-- Overflow rejection: if a maximal bounded digit run exceeds `intMax`, `readInt` fails with `none`. -/
theorem readInt_rejects_overflow (bs : List UInt8) (start : Nat) (minD maxD : Int)
    (hcond : start < bs.length ∧ maxD > 0) (ds tail : List UInt8)
    (hEq : bs.drop start = ds ++ tail) (hDig : ∀ b ∈ ds, isDigit b = true)
    (hLen : ds.length ≤ maxD.toNat)
    (hStop : ds.length = maxD.toNat ∨ tail = [] ∨ ∃ t rest, tail = t :: rest ∧ isDigit t = false)
    (hovf : (digitsValue ds : Int) > intMax) :
    readInt bs start minD maxD = none := by
  cases hres : readInt bs start minD maxD with
  | none => rfl
  | some p =>
    exfalso
    rcases p with ⟨v, nxt⟩
    have hspec := (readInt_iff_spec bs start minD maxD v nxt).mp hres
    simp only [ReadIntSpec, hcond] at hspec
    rcases hspec with ⟨ds', tail', hEq', hDig', hLen', hStop', _, hmax, _, _⟩
    have hun := decompose_upTo_unique (ds₁ := ds) (ds₂ := ds') (tail₁ := tail) (tail₂ := tail')
      (by rw [← hEq, ← hEq']) hDig hDig' hLen hLen' hStop hStop'
    rcases hun with ⟨rfl, rfl⟩
    omega

/-- Sign rejection and radix-prefix stop: `readInt` rejects leading `'+'`/`'-'` when `minD ≥ 1`,
    and on `"0x..."` with `minD = 1, maxD ≥ 2` stops at `'0'` instead of decoding hex. -/
theorem readInt_rejects_sign_and_stops_at_radix (bs : List UInt8) (start : Nat) (minD maxD : Int) :
    (∀ s, isSign s = true → 1 ≤ minD → bs[start]? = some s → readInt bs start minD maxD = none) ∧
    (∀ rest, bs.drop start = 48 :: 120 :: rest → maxD ≥ 2 → readInt bs start 1 maxD = some (0, start + 1)) := by
  constructor
  · intro s hs hmin hat
    exact readInt_rejects_non_digit hmin hat (isSign_not_isDigit hs)
  · intro rest hdrop hmax
    apply (readInt_iff_spec bs start 1 maxD 0 (start + 1)).mpr
    have hlt : start < bs.length := by
      have hlen : (bs.drop start).length = (48 :: 120 :: rest).length := congrArg List.length hdrop
      simp only [List.length_drop, List.length_cons] at hlen
      omega
    have hcond : start < bs.length ∧ maxD > 0 := ⟨hlt, by omega⟩
    simp only [ReadIntSpec, hcond]
    refine ⟨[48], 120 :: rest, hdrop, ?_, by simp; omega, Or.inr (Or.inr ⟨120, rest, rfl, by decide⟩),
      by decide, ?_, ?_, rfl⟩
    · intro b hb; simp at hb; subst hb; decide
    · decide
    · decide

-- ----------------------------------------------------------------------------
-- 4.4 Theorems for `skipBlanks`
-- ----------------------------------------------------------------------------

private theorem trimLeftBlanks_decompose (l : List UInt8) :
    ∃ pfx, l = pfx ++ trimLeftBlanks l ∧
      (∀ b ∈ pfx, isBlank b = true) ∧
      (trimLeftBlanks l = [] ∨ ∃ b rest, trimLeftBlanks l = b :: rest ∧ isBlank b = false) := by
  induction l with
  | nil => exact ⟨[], rfl, by simp, Or.inl rfl⟩
  | cons b rest ih =>
    by_cases hb : isBlank b = true
    · rcases ih with ⟨pfx, hEq, hBl, hStop⟩
      have htb : trimLeftBlanks (b :: rest) = trimLeftBlanks rest := by
        simp [trimLeftBlanks, hb]
      rw [htb]
      refine ⟨b :: pfx, ?_, ?_, hStop⟩
      · rw [List.cons_append, ← hEq]
      · intro x hx
        rw [List.mem_cons] at hx
        rcases hx with rfl | hx
        · exact hb
        · exact hBl x hx
    · have hbf : isBlank b = false := Bool.eq_false_iff.mpr hb
      have htb : trimLeftBlanks (b :: rest) = b :: rest := by
        simp [trimLeftBlanks, hbf]
      rw [htb]
      exact ⟨[], rfl, by simp, Or.inr ⟨b, rest, rfl, hbf⟩⟩

private theorem skipBlanks_spec_self (bs : List UInt8) (i : Nat) :
    SkipBlanksSpec bs i (skipBlanks bs i) := by
  by_cases hi : i ≥ bs.length
  · simp [SkipBlanksSpec, skipBlanks, hi]
  · have hlt : i < bs.length := Nat.lt_of_not_ge hi
    rcases trimLeftBlanks_decompose (bs.drop i) with ⟨pfx, hEq, hBl, hStop⟩
    have hdropLen : (bs.drop i).length = bs.length - i := List.length_drop
    have hlenEq : pfx.length + (trimLeftBlanks (bs.drop i)).length = bs.length - i := by
      have hlen := congrArg List.length hEq
      rw [List.length_append, hdropLen] at hlen
      exact hlen.symm
    have hs : skipBlanks bs i = i + pfx.length := by
      simp only [skipBlanks, hi, ↓reduceIte]
      omega
    simp only [SkipBlanksSpec, hi, ↓reduceIte, hs]
    refine ⟨by omega, by omega, ?_, ?_⟩
    · intro k hik hkj
      have hdropk : bs[k]? = (bs.drop i)[k - i]? := by
        rw [List.getElem?_drop, Nat.add_sub_cancel' hik]
      rw [hdropk, hEq, List.getElem?_append_left (by omega)]
      exact ⟨pfx[k - i]'(by omega), List.getElem?_eq_getElem (by omega),
        hBl _ (List.getElem_mem (by omega))⟩
    · rcases hStop with hnil | ⟨b, rest, htrim, hnb⟩
      · left
        have : (trimLeftBlanks (bs.drop i)).length = 0 := by simp [hnil]
        omega
      · right
        have hdropj : bs[i + pfx.length]? = (bs.drop i)[pfx.length]? := by
          rw [List.getElem?_drop]
        rw [hdropj, hEq, List.getElem?_append_right (Nat.le_refl _),
          Nat.sub_self, htrim]
        exact ⟨b, rfl, hnb⟩

/-- Soundness and completeness: `skipBlanks` matches `SkipBlanksSpec`. -/
theorem skipBlanks_iff_spec (bs : List UInt8) (i j : Nat) :
    skipBlanks bs i = j ↔ SkipBlanksSpec bs i j := by
  constructor
  · intro h
    subst h
    exact skipBlanks_spec_self bs i
  · intro h
    by_cases hi : i ≥ bs.length
    · simp only [SkipBlanksSpec, hi, ↓reduceIte] at h
      simp [skipBlanks, hi, h]
    · have hlt : i < bs.length := Nat.lt_of_not_ge hi
      simp only [SkipBlanksSpec, hi, ↓reduceIte] at h
      rcases h with ⟨hij, hjlen, hallBl, hjStop⟩
      have hsSpec := skipBlanks_spec_self bs i
      simp only [SkipBlanksSpec, hi, ↓reduceIte] at hsSpec
      let s := skipBlanks bs i
      have hjle_s : j ≤ s := by
        apply Classical.byContradiction
        intro hgt
        have hslt : s < j := Nat.lt_of_not_ge hgt
        rcases hsSpec.2.2.2 with hseq | ⟨b, hsb, hbnb⟩
        · change s = bs.length at hseq; omega
        · obtain ⟨b', hjb', hbbl⟩ := hallBl s hsSpec.1 hslt
          change bs[s]? = some b at hsb
          rw [hsb] at hjb'
          injection hjb' with heqb
          rw [← heqb, hbnb] at hbbl
          cases hbbl
      have hsle_j : s ≤ j := by
        apply Classical.byContradiction
        intro hgt
        have hjlt : j < s := Nat.lt_of_not_ge hgt
        rcases hjStop with hjeq | ⟨b, hjb, hbnb⟩
        · omega
        · obtain ⟨b', hsb', hbbl⟩ := hsSpec.2.2.1 j hij hjlt
          rw [hjb] at hsb'
          injection hsb' with heqb
          rw [← heqb, hbnb] at hbbl
          cases hbbl
      exact Nat.le_antisymm hsle_j hjle_s

/-- Signed `skipBlanksSigned` exact characterization: preserves negative cursors and `i ≥ bs.length`,
    and otherwise advances strictly to the first non-blank byte or `bs.length`. -/
theorem skipBlanksSigned_exact (bs : List UInt8) (i : Int) :
    (i < 0 → skipBlanksSigned bs i = i) ∧
    (0 ≤ i → SkipBlanksSpec bs i.toNat (skipBlanksSigned bs i).toNat ∧
      (i.toNat ≥ bs.length → skipBlanksSigned bs i = i) ∧
      (i.toNat < bs.length → (skipBlanksSigned bs i).toNat = bs.length ∨
        ∃ b, bs[(skipBlanksSigned bs i).toNat]? = some b ∧ isBlank b = false)) := by
  refine ⟨fun h => by simp [skipBlanksSigned, h], fun hge => ?_⟩
  have hnot : ¬ (i < 0) := by omega
  have heq : skipBlanksSigned bs i = (skipBlanks bs i.toNat : Int) := by simp [skipBlanksSigned, hnot]
  have hnat : (skipBlanksSigned bs i).toNat = skipBlanks bs i.toNat := by omega
  have hspec := skipBlanks_spec_self bs i.toNat
  refine ⟨by rw [hnat]; exact hspec, fun hlen => ?_, fun hlt => ?_⟩
  · simp only [SkipBlanksSpec, hlen, ↓reduceIte] at hspec
    omega
  · have hng : ¬ (i.toNat ≥ bs.length) := by omega
    simp only [SkipBlanksSpec, hng, ↓reduceIte] at hspec
    rw [hnat]
    exact hspec.2.2.2

/-- Idempotence: skipping blanks twice is the same as skipping blanks once. -/
theorem skipBlanks_idempotent (bs : List UInt8) (i : Nat) :
    skipBlanks bs (skipBlanks bs i) = skipBlanks bs i := by
  let s := skipBlanks bs i
  change skipBlanks bs s = s
  have hspec : SkipBlanksSpec bs i s := skipBlanks_spec_self bs i
  by_cases hge : i ≥ bs.length
  · simp only [SkipBlanksSpec, hge, ↓reduceIte] at hspec
    rw [hspec]
    simp [skipBlanks, hge]
  · simp only [SkipBlanksSpec, hge, ↓reduceIte] at hspec
    rcases hspec with ⟨_, hjlen, _, hjStop⟩
    rcases hjStop with hjeq | ⟨b, hjb, hnb⟩
    · rw [hjeq]
      simp [skipBlanks]
    · have hjlt : s < bs.length := (List.getElem?_eq_some_iff.mp hjb).1
      have hdrop0 : (bs.drop s)[0]? = some b := by
        simpa [List.getElem?_drop] using hjb
      cases hdrop : bs.drop s with
      | nil => rw [hdrop] at hdrop0; cases hdrop0
      | cons d rest =>
        rw [hdrop] at hdrop0
        injection hdrop0 with hdb
        subst hdb
        have hlenDrop : (d :: rest).length = bs.length - s := by
          rw [← hdrop, List.length_drop]
        have hnotGe : ¬(s ≥ bs.length) := Nat.not_le.mpr hjlt
        unfold skipBlanks
        rw [ite_eq_right (fun h => absurd h hnotGe), hdrop]
        unfold trimLeftBlanks
        rw [ite_eq_right (fun h => by rw [hnb] at h; cases h)]
        rw [hlenDrop]
        omega

/-- Stopping condition: if `skipBlanks bs i < bs.length`, the byte at `skipBlanks bs i` is non-blank. -/
theorem skipBlanks_stops_at_non_blank {bs : List UInt8} {i : Nat}
    (hlt : skipBlanks bs i < bs.length) :
    ∃ b, bs[skipBlanks bs i]? = some b ∧ isBlank b = false := by
  have hspec := skipBlanks_spec_self bs i
  by_cases hge : i ≥ bs.length
  · simp only [SkipBlanksSpec, hge, ↓reduceIte] at hspec
    omega
  · simp only [SkipBlanksSpec, hge, ↓reduceIte] at hspec
    rcases hspec.2.2.2 with hEq | hStop
    · omega
    · exact hStop

-- ----------------------------------------------------------------------------
-- 4.5 Theorems for `convertBool` and `convertLong`
-- ----------------------------------------------------------------------------

/-- `convertBool` exact partition: returns `true` exclusively on non-NULL `"1"`, `"t"`, `"true"`,
    and silently returns `false` (never failing) on NULL and on all other strings. -/
theorem convertBool_exact_set (raw : List UInt8) (isNull : Bool) :
    (convertBool raw isNull = true ↔
      isNull = false ∧ (raw = [49] ∨ raw = [116] ∨ raw = [116, 114, 117, 101])) ∧
    (convertBool raw isNull = false ↔
      isNull = true ∨ (raw ≠ [49] ∧ raw ≠ [116] ∧ raw ≠ [116, 114, 117, 101])) := by
  have htrue : convertBool raw isNull = true ↔
      isNull = false ∧ (raw = [49] ∨ raw = [116] ∨ raw = [116, 114, 117, 101]) := by
    cases isNull <;> simp [convertBool, Bool.or_eq_true, beq_iff_eq, or_assoc]
  refine ⟨htrue, ?_⟩
  constructor
  · intro hf
    by_cases hn : isNull = true
    · exact Or.inl hn
    · right
      have hnb : isNull = false := by cases isNull <;> simp_all
      refine ⟨?_, ?_, ?_⟩ <;> intro heq <;>
      · have := htrue.mpr ⟨hnb, by simp [heq]⟩
        rw [hf] at this; cases this
  · intro hor
    rcases hor with rfl | ⟨h1, ht, htr⟩
    · rfl
    · cases hres : convertBool raw isNull with
      | false => rfl
      | true =>
        rcases htrue.mp hres with ⟨_, rfl | rfl | rfl⟩ <;> contradiction

/-- Permissive bool quirk: invalid/arbitrary strings (`"false"`, `"2"`, `"TRUE"`, `"yes"`) all silently
    decode to `false` with no error in `convertBool` / `convertBoolStore`. -/
theorem convertBool_invalid_strings_silently_false (raw : List UInt8)
    (hne1 : raw ≠ [49]) (hnet : raw ≠ [116]) (hnetrue : raw ≠ [116, 114, 117, 101]) :
    convertBool raw false = false ∧
    convertBool [102, 97, 108, 115, 101] false = false ∧
    convertBool [50] false = false ∧
    convertBool [84, 82, 85, 69] false = false ∧
    convertBool [121, 101, 115] false = false := by
  refine ⟨(convertBool_exact_set raw false).2.mpr (Or.inr ⟨hne1, hnet, hnetrue⟩),
    by decide, by decide, by decide, by decide⟩

/-- `convertBool` rejects blanks, uppercase ASCII (`'A'..'Z'`), and NUL bytes. -/
theorem convertBool_rejects_blank_upper_nul {raw : List UInt8} {isNull : Bool} {b : UInt8}
    (hmem : b ∈ raw) (hbad : isBlank b = true ∨ (65 ≤ b ∧ b ≤ 90) ∨ b = 0) :
    convertBool raw isNull = false := by
  apply Classical.byContradiction
  intro h
  have htrue : convertBool raw isNull = true := bool_of_ne_false h
  rw [(convertBool_exact_set raw isNull).1] at htrue
  rcases htrue with ⟨_, hEq⟩
  rcases hEq with rfl | rfl | rfl
  · simp at hmem; subst hmem
    rcases hbad with hb | ⟨h1, h2⟩ | h0
    · simp [isBlank] at hb
    · revert h1; decide
    · cases h0
  · simp at hmem; subst hmem
    rcases hbad with hb | ⟨h1, h2⟩ | h0
    · simp [isBlank] at hb
    · revert h2; decide
    · cases h0
  · simp only [List.mem_cons, List.not_mem_nil, or_false] at hmem
    rcases hmem with rfl | rfl | rfl | rfl <;>
    · rcases hbad with hb | ⟨h1, h2⟩ | h0
      · simp [isBlank] at hb
      · revert h1 h2; decide
      · cases h0

/-- Soundness and completeness: `convertLong` matches `ConvertLongSpec`. -/
theorem convertLong_iff_spec (raw : List UInt8) (isNull : Bool) (v : Int) :
    convertLong raw isNull = some v ↔ ConvertLongSpec raw isNull v := by
  cases isNull with
  | true => simp [convertLong, ConvertLongSpec, eq_comm]
  | false =>
    simp only [ConvertLongSpec, Bool.false_eq_true, ↓reduceIte]
    constructor
    · intro h
      simp only [convertLong, Bool.false_eq_true, ↓reduceIte] at h
      by_cases hdec : isDecimalInteger raw = true
      · have hnot : (!isDecimalInteger raw) = false := by simp [hdec]
        simp only [hnot, Bool.false_eq_true, ↓reduceIte] at h
        have hspec := (isDecimalInteger_iff_spec raw).mp hdec
        rcases hspec with ⟨hne, hdig⟩ | ⟨s, ds, rfl, hs, hne, hdig⟩
        · cases raw with
          | nil => exact absurd rfl hne
          | cons b rest =>
            have hns : isSign b = false := by
              apply Classical.byContradiction
              intro hsb
              have hst : isSign b = true := bool_of_ne_false hsb
              have := hdig b (by simp)
              rw [isSign_not_isDigit hst] at this; cases this
            simp only [hns, Bool.false_eq_true, ↓reduceIte] at h
            rw [parseLongExact_false_iff] at h
            have hge : longMin ≤ (digitsValue (b :: rest) : Int) := by
              have : (0 : Int) ≤ (digitsValue (b :: rest) : Int) := Int.natCast_nonneg _
              dsimp [longMin]; omega
            refine ⟨Or.inl ⟨hne, hdig⟩,
              false, b :: rest, Or.inl ⟨rfl, rfl⟩, hne, hdig, ?_⟩
            simp only [Bool.false_eq_true, ↓reduceIte]
            exact ⟨h.1 ▸ hge, h.1 ▸ h.2, h.1⟩
        · simp only [hs, ↓reduceIte] at h
          simp only [isSign, Bool.or_eq_true, beq_iff_eq] at hs
          rcases hs with rfl | rfl
          · have h43ne : ((43 : UInt8) == 45) = false := by decide
            rw [h43ne] at h
            rw [parseLongExact_false_iff] at h
            have hge : longMin ≤ (digitsValue ds : Int) := by
              have : (0 : Int) ≤ (digitsValue ds : Int) := Int.natCast_nonneg _
              dsimp [longMin]; omega
            refine ⟨Or.inr ⟨43, ds, rfl, by decide, hne, hdig⟩,
              false, ds, Or.inr (Or.inl ⟨rfl, rfl⟩), hne, hdig, ?_⟩
            simp only [Bool.false_eq_true, ↓reduceIte]
            exact ⟨h.1 ▸ hge, h.1 ▸ h.2, h.1⟩
          · rw [beq_self_eq_true] at h
            rw [parseLongExact_true_iff] at h
            have hle : -(digitsValue ds : Int) ≤ longMax := by
              have : (0 : Int) ≤ (digitsValue ds : Int) := Int.natCast_nonneg _
              dsimp [longMax]; omega
            refine ⟨Or.inr ⟨45, ds, rfl, by decide, hne, hdig⟩,
              true, ds, Or.inr (Or.inr ⟨rfl, rfl⟩), hne, hdig, ?_⟩
            simp only [↓reduceIte]
            exact ⟨h.1 ▸ h.2, h.1 ▸ hle, h.1⟩
      · have hdecf : isDecimalInteger raw = false := Bool.eq_false_iff.mpr hdec
        simp [hdecf] at h
    · rintro ⟨hdec, neg, ds, hshape, hne, hdig, hmin, hmax, hv⟩
      have hdecTrue : isDecimalInteger raw = true := (isDecimalInteger_iff_spec raw).mpr hdec
      simp only [convertLong, Bool.false_eq_true, ↓reduceIte, hdecTrue, Bool.not_true]
      rcases hshape with ⟨rfl, rfl⟩ | ⟨rfl, rfl⟩ | ⟨rfl, rfl⟩
      · cases raw with
        | nil => exact absurd rfl hne
        | cons d rest =>
          have hd : isDigit d = true := hdig d (by simp)
          have hns : isSign d = false := by
            apply Classical.byContradiction
            intro hs
            have hst : isSign d = true := bool_of_ne_false hs
            rw [isSign_not_isDigit hst] at hd; cases hd
          simp only [hns, Bool.false_eq_true, ↓reduceIte]
          rw [parseLongExact_false_iff]
          exact ⟨by simpa using hv, by simpa [hv] using hmax⟩
      · have hs : isSign 43 = true := by decide
        have h43ne : ((43 : UInt8) == 45) = false := by decide
        simp only [hs, ↓reduceIte, h43ne]
        rw [parseLongExact_false_iff]
        exact ⟨by simpa using hv, by simpa [hv] using hmax⟩
      · have hs : isSign 45 = true := by decide
        simp only [hs, ↓reduceIte, beq_self_eq_true]
        rw [parseLongExact_true_iff]
        exact ⟨by simpa using hv, by simpa [hv] using hmin⟩

/-- Range and strictness: any non-NULL value accepted by `convertLong` is a strict decimal integer in `[longMin, longMax]`
    and agrees with `toLongSaturating`. -/
theorem convertLong_strict_and_range {raw : List UInt8} {v : Int}
    (h : convertLong raw false = some v) :
    isDecimalInteger raw = true ∧ longMin ≤ v ∧ v ≤ longMax ∧ toLongSaturating raw = some v := by
  rw [convertLong_iff_spec] at h
  rcases h with ⟨hdec, neg, ds, hshape, hne, hdig, hmin, hmax, hv⟩
  have hdecB : isDecimalInteger raw = true := (isDecimalInteger_iff_spec raw).mpr hdec
  refine ⟨hdecB, by simp only [hv]; exact hmin, by simp only [hv]; exact hmax, ?_⟩
  rw [toLongSaturating_iff_spec]
  rcases hshape with ⟨rfl, rfl⟩ | ⟨rfl, rfl⟩ | ⟨rfl, rfl⟩
  · refine ⟨false, raw, [], Or.inl (by simp), hne, hdig, Or.inl rfl, ?_⟩
    simp only [Bool.false_eq_true, ↓reduceIte, clampLong] at hv hmin hmax ⊢
    dsimp [longMin, longMax] at hmin hmax ⊢
    omega
  · refine ⟨false, ds, [], Or.inr ⟨by simp, rfl⟩, hne, hdig, Or.inl rfl, ?_⟩
    simp only [Bool.false_eq_true, ↓reduceIte, clampLong] at hv hmin hmax ⊢
    dsimp [longMin, longMax] at hmin hmax ⊢
    omega
  · refine ⟨true, ds, [], Or.inl (by simp), hne, hdig, Or.inl rfl, ?_⟩
    simp only [↓reduceIte, clampLong] at hv hmin hmax ⊢
    dsimp [longMin, longMax] at hmin hmax ⊢
    omega

/-- `convertLong` always stays within `[longMin, longMax]` (whether NULL or non-NULL),
    and rejects any non-digit byte after a non-empty prefix (`raw ≠ []`). -/
theorem convertLong_range_and_rejects (raw : List UInt8) (isNull : Bool) :
    (∀ v, convertLong raw isNull = some v → longMin ≤ v ∧ v ≤ longMax) ∧
    (raw ≠ [] → ∀ b rest, isDigit b = false → convertLong (raw ++ b :: rest) false = none) := by
  constructor
  · intro v hv
    cases isNull with
    | true =>
      simp [convertLong] at hv
      subst hv
      dsimp [longMin, longMax]; omega
    | false =>
      have h := convertLong_strict_and_range hv
      exact ⟨h.2.1, h.2.2.1⟩
  · intro hne b rest hb
    apply Classical.byContradiction
    intro h
    cases hres : convertLong (raw ++ b :: rest) false with
    | none => exact h hres
    | some v =>
      have hsr := convertLong_strict_and_range hres
      have hspec := (isDecimalInteger_iff_spec (raw ++ b :: rest)).mp hsr.1
      rcases hspec with ⟨_, hdig⟩ | ⟨s, ds, hEq, _, _, hdig⟩
      · have := hdig b (by simp)
        rw [this] at hb; cases hb
      · cases raw with
        | nil => exact absurd rfl hne
        | cons r rs =>
          simp only [List.cons_append] at hEq
          injection hEq with _ hds
          have hmem : b ∈ ds := by
            rw [← hds]
            simp
          have := hdig b hmem
          rw [this] at hb; cases hb

/-- Soundness & equivalence of `convertIntWidth .long` with `convertLong`. -/
theorem convertIntWidth_long_eq_convertLong (raw : List UInt8) (isNull : Bool) :
    convertIntWidth .long raw isNull = convertLong raw isNull := by
  have hmne : (intWidthMin .long == 0) = false := by decide
  have hminEq : intWidthMin .long = longMin := rfl
  have hmaxEq : intWidthMax .long = longMax := rfl
  cases isNull with
  | true => rfl
  | false =>
    cases hcw : convertIntWidth .long raw false with
    | none =>
      cases hcl : convertLong raw false with
      | none => rfl
      | some v =>
        exfalso
        have hs := (convertLong_iff_spec raw false v).mp hcl
        rcases hs with ⟨hdec, neg, ds, hsh, hne, hdig, hmin, hmax, hv⟩
        have hdecB : isDecimalInteger raw = true := (isDecimalInteger_iff_spec raw).mpr hdec
        rcases hsh with ⟨rfl, rfl⟩ | ⟨rfl, rfl⟩ | ⟨rfl, rfl⟩
        · cases raw with
          | nil => exact absurd rfl hne
          | cons d rest =>
            have hd := hdig d (by simp)
            have hns : isSign d = false := by
              cases hsd : isSign d
              · rfl
              · rw [isSign_not_isDigit hsd] at hd; cases hd
            simp only [Bool.false_eq_true, ↓reduceIte] at hmin hmax
            have hrw : convertIntWidth .long (d :: rest) false = some (digitsValue (d :: rest) : Int) := by
              simp only [convertIntWidth, hdecB, Bool.not_true, Bool.false_eq_true, ↓reduceIte,
                hns, Bool.false_and, hminEq, hmaxEq]
              rw [ite_eq_left (by simp [hmin, hmax])]
            rw [hrw] at hcw
            cases hcw
        · have hs43 : isSign 43 = true := by decide
          have hn43 : (43 == (45 : UInt8)) = false := by decide
          simp only [Bool.false_eq_true, ↓reduceIte] at hmin hmax
          have hrw : convertIntWidth .long (43 :: ds) false = some (digitsValue ds : Int) := by
            simp only [convertIntWidth, hdecB, Bool.not_true, Bool.false_eq_true, ↓reduceIte,
              hs43, hn43, Bool.true_and, Bool.false_and, hminEq, hmaxEq]
            rw [ite_eq_left (by simp [hmin, hmax])]
          rw [hrw] at hcw
          cases hcw
        · have hs45 : isSign 45 = true := by decide
          have hn45 : (45 == (45 : UInt8)) = true := by decide
          have hlm0 : (longMin == 0) = false := by decide
          simp only [↓reduceIte] at hmin hmax
          have hrw : convertIntWidth .long (45 :: ds) false = some (-(digitsValue ds : Int)) := by
            simp only [convertIntWidth, hdecB, Bool.not_true, Bool.false_eq_true, ↓reduceIte,
              hs45, hn45, Bool.true_and, hminEq, hmaxEq, hlm0, Bool.and_false]
            rw [ite_eq_left (by simp [hmin, hmax])]
          rw [hrw] at hcw
          cases hcw
    | some v =>
      simp only [convertIntWidth] at hcw
      by_cases hdec : isDecimalInteger raw = true
      · cases raw with
        | nil => simp [isDecimalInteger] at hdec
        | cons b rest =>
          have hlm0 : (longMin == 0) = false := by decide
          simp only [hdec, Bool.not_true, Bool.false_eq_true, ↓reduceIte,
            hminEq, hmaxEq, hlm0, Bool.and_false] at hcw
          by_cases hrange :
              (longMin ≤ (if (isSign b && b == 45) = true then -(digitsValue (if isSign b = true then rest else b :: rest) : Int)
                  else (digitsValue (if isSign b = true then rest else b :: rest) : Int)) ∧
                (if (isSign b && b == 45) = true then -(digitsValue (if isSign b = true then rest else b :: rest) : Int)
                  else (digitsValue (if isSign b = true then rest else b :: rest) : Int)) ≤ longMax)
          · rw [ite_eq_left (by simpa [Bool.and_eq_true, decide_eq_true_eq] using hrange)] at hcw
            simp only [Option.some.injEq] at hcw
            have hdecSpec := (isDecimalInteger_iff_spec (b :: rest)).mp hdec
            have hspec : ConvertLongSpec (b :: rest) false v := by
              by_cases hs : isSign b = true
              · simp only [isSign, Bool.or_eq_true, beq_iff_eq] at hs
                rcases hs with rfl | rfl
                · have hds : rest ≠ [] ∧ ∀ c ∈ rest, isDigit c = true := by
                    rcases hdecSpec with ⟨_, hd⟩ | ⟨_, _, heq, _, hn, hd⟩
                    · exact absurd (hd 43 (by simp)) (by decide)
                    · injection heq with _ hr'; subst hr'; exact ⟨hn, hd⟩
                  refine ⟨hdecSpec, false, rest, Or.inr (Or.inl ⟨rfl, rfl⟩), hds.1, hds.2, ?_, ?_, ?_⟩
                  · simpa [show isSign 43 = true by decide, show (43 == (45 : UInt8)) = false by decide] using hrange.1
                  · simpa [show isSign 43 = true by decide, show (43 == (45 : UInt8)) = false by decide] using hrange.2
                  · simpa [show isSign 43 = true by decide, show (43 == (45 : UInt8)) = false by decide] using hcw.symm
                · have hds : rest ≠ [] ∧ ∀ c ∈ rest, isDigit c = true := by
                    rcases hdecSpec with ⟨_, hd⟩ | ⟨_, _, heq, _, hn, hd⟩
                    · exact absurd (hd 45 (by simp)) (by decide)
                    · injection heq with _ hr'; subst hr'; exact ⟨hn, hd⟩
                  refine ⟨hdecSpec, true, rest, Or.inr (Or.inr ⟨rfl, rfl⟩), hds.1, hds.2, ?_, ?_, ?_⟩
                  · simpa [show isSign 45 = true by decide] using hrange.1
                  · simpa [show isSign 45 = true by decide] using hrange.2
                  · simpa [show isSign 45 = true by decide] using hcw.symm
              · have hsf : isSign b = false := Bool.eq_false_iff.mpr hs
                have hds : b :: rest ≠ [] ∧ ∀ c ∈ b :: rest, isDigit c = true := by
                  rcases hdecSpec with ⟨hn, hd⟩ | ⟨_, _, heq, hsd, _, _⟩
                  · exact ⟨hn, hd⟩
                  · injection heq with hbs _; subst hbs; rw [hsf] at hsd; cases hsd
                refine ⟨hdecSpec, false, b :: rest, Or.inl ⟨rfl, rfl⟩, hds.1, hds.2, ?_, ?_, ?_⟩
                · simpa [hsf] using hrange.1
                · simpa [hsf] using hrange.2
                · simpa [hsf] using hcw.symm
            exact ((convertLong_iff_spec (b :: rest) false v).mpr hspec).symm
          · rw [ite_eq_right (by simpa [Bool.and_eq_true, decide_eq_true_eq] using hrange)] at hcw
            cases hcw
      · have hnd : isDecimalInteger raw = false := Bool.eq_false_iff.mpr hdec
        simp [hnd] at hcw

/-- Unsigned C3 integer types (`char`, `ushort`, `uint`, `ulong`, `uint128`) reject leading `'-'`,
    even for `"-0"` (mirroring `string::to_integer{UIntType}` returning `NEGATIVE_VALUE~`). -/
theorem convertIntWidth_unsigned_rejects_negative (w : IntWidth) (huint : intWidthMin w = 0)
    (ds : List UInt8) :
    convertIntWidth w (45 :: ds) false = none := by
  simp only [convertIntWidth]
  by_cases hdec : isDecimalInteger (45 :: ds) = true
  · simp [hdec, isSign, huint]
  · have hnd : isDecimalInteger (45 :: ds) = false := Bool.eq_false_iff.mpr hdec
    simp [hnd]

/-- Every accepted `convertIntWidth` value validates strict decimal syntax and stays within `[intWidthMin w, intWidthMax w]`. -/
theorem convertIntWidth_exact_and_range (w : IntWidth) (raw : List UInt8) (v : Int)
    (h : convertIntWidth w raw false = some v) :
    isDecimalInteger raw = true ∧ intWidthMin w ≤ v ∧ v ≤ intWidthMax w := by
  simp only [convertIntWidth] at h
  by_cases hdec : isDecimalInteger raw = true
  · cases raw with
    | nil => simp [isDecimalInteger] at hdec
    | cons b rest =>
      simp only [hdec, Bool.not_true, Bool.false_eq_true, ↓reduceIte] at h
      by_cases hneg : ((isSign b && b == 45) && intWidthMin w == 0) = true
      · simp [hneg] at h
      · have hnegf : ((isSign b && b == 45) && intWidthMin w == 0) = false := Bool.eq_false_iff.mpr hneg
        simp only [hnegf, Bool.false_eq_true, ↓reduceIte] at h
        by_cases hrange :
            (intWidthMin w ≤ (if (isSign b && b == 45) = true then -(digitsValue (if isSign b = true then rest else b :: rest) : Int)
                else (digitsValue (if isSign b = true then rest else b :: rest) : Int)) ∧
              (if (isSign b && b == 45) = true then -(digitsValue (if isSign b = true then rest else b :: rest) : Int)
                else (digitsValue (if isSign b = true then rest else b :: rest) : Int)) ≤ intWidthMax w)
        · rw [ite_eq_left (by simpa [Bool.and_eq_true, decide_eq_true_eq] using hrange)] at h
          simp only [Option.some.injEq] at h
          subst h
          exact ⟨hdec, hrange⟩
        · rw [ite_eq_right (by simpa [Bool.and_eq_true, decide_eq_true_eq] using hrange)] at h
          cases h
  · have hnd : isDecimalInteger raw = false := Bool.eq_false_iff.mpr hdec
    simp [hnd] at h

/-- `storeModel` semantics for `.ptr`, `.val`, and `.mismatch` destinations. -/
theorem storeModel_semantics {α : Type} (zero val : α) (isNull : Bool) (st : DestState α) :
    (st.kind = .ptr →
      storeModel zero val isNull st = Except.ok { st with ptrSlot := if isNull then .nullPtr else .allocated val }) ∧
    (st.kind = .val →
      storeModel zero val isNull st = Except.ok { st with valSlot := if isNull then zero else val }) ∧
    (st.kind = .mismatch →
      storeModel zero val isNull st = Except.error .typeMismatch) := by
  refine ⟨fun hk => by simp [storeModel, hk], fun hk => by simp [storeModel, hk], fun hk => by simp [storeModel, hk]⟩

/-- `convertNumberStore` semantics: `PARSE_ERROR` never mutates `st`, `TYPE_MISMATCH` fails even on `isNull`,
    and valid inputs update `.ptr` / `.val` according to `storeModel`. -/
theorem convertNumberStore_semantics (w : IntWidth) (raw : List UInt8) (isNull : Bool) (st : DestState Int) :
    (isNull = false → convertIntWidth w raw false = none →
      convertNumberStore w raw false st = Except.error .parseError) ∧
    (isNull = true → st.kind = .mismatch →
      convertNumberStore w raw true st = Except.error .typeMismatch) ∧
    (isNull = false → ∀ v, convertIntWidth w raw false = some v →
      convertNumberStore w raw false st = storeModel 0 v false st) := by
  refine ⟨fun _ hnone => by simp [convertNumberStore, hnone],
    fun _ hm => by simp [convertNumberStore, storeModel, hm],
    fun _ v hv => by simp [convertNumberStore, hv]⟩

/-- `convertValueInt` returns `.unsupportedScanType` on unsupported destination types. -/
theorem convertValueInt_unsupported_type (raw : List UInt8) (isNull : Bool) (st : DestState Int) :
    convertValueInt .unsupportedTy raw isNull st = Except.error .unsupportedScanType := by
  rfl

-- ----------------------------------------------------------------------------
-- 4.6 Cross-Module Equivalence Theorems (`Integers` and `Arrays`)
-- ----------------------------------------------------------------------------

private theorem isDigit_iff_integers (b : UInt8) :
    isDigit b = true ↔ SqlSpec.Integers.isDigitSpec b := by
  have h48 : (48 : UInt8).toNat = 48 := rfl
  have h57 : (57 : UInt8).toNat = 57 := rfl
  simp only [isDigit, SqlSpec.Integers.isDigitSpec, Bool.and_eq_true, decide_eq_true_eq,
    UInt8.le_iff_toNat_le, h48, h57]

private theorem digitsValue_eq_arrays (ds : List UInt8) :
    digitsValue ds = SqlSpec.Arrays.DigitsNatVal ds := by
  induction ds with
  | nil => rfl
  | cons b bs ih =>
    have h1 : digitsValue (b :: bs) = evalDigitsNat (digitVal b) bs := by
      unfold digitsValue
      have h0 : evalDigitsNat 0 (b :: bs) = evalDigitsNat (0 * 10 + digitVal b) bs := rfl
      rw [h0, Nat.zero_mul, Nat.zero_add]
    rw [h1, evalDigitsNat_eq_add (digitVal b) bs, SqlSpec.Arrays.DigitsNatVal, digitVal, ih]

private theorem digitsValue_eq_integers (ds : List UInt8) :
    digitsValue ds = SqlSpec.Integers.evalDigits ds := by
  induction ds with
  | nil => rfl
  | cons b bs ih =>
    have h1 : digitsValue (b :: bs) = evalDigitsNat (digitVal b) bs := by
      unfold digitsValue
      have h0 : evalDigitsNat 0 (b :: bs) = evalDigitsNat (0 * 10 + digitVal b) bs := rfl
      rw [h0, Nat.zero_mul, Nat.zero_add]
    rw [h1, evalDigitsNat_eq_add (digitVal b) bs, SqlSpec.Integers.evalDigits, SqlSpec.Integers.digitNat, digitVal, ih]

/-- Cross-module equivalence: `OtherText.skipBlanksSigned` equals `Arrays.skipBlanksSigned`. -/
theorem othertext_eq_arrays_skipBlanksSigned (bs : List UInt8) (i : Int) :
    skipBlanksSigned bs i = SqlSpec.Arrays.skipBlanksSigned bs i := by
  by_cases hneg : i < 0
  · simp [skipBlanksSigned, SqlSpec.Arrays.skipBlanksSigned, hneg]
  · have hsb_eq : skipBlanks bs i.toNat = SqlSpec.Arrays.skipBlanks bs i.toNat := by
      have has := SqlSpec.Arrays.skipBlanks_sound bs i.toNat
      apply (skipBlanks_iff_spec bs i.toNat (SqlSpec.Arrays.skipBlanks bs i.toNat)).mpr
      by_cases hlen : i.toNat ≥ bs.length
      · simp only [SqlSpec.Arrays.SkipBlanksSpec, hlen, ↓reduceIte] at has
        simp [SkipBlanksSpec, hlen, has]
      · simp only [SqlSpec.Arrays.SkipBlanksSpec, hlen, ↓reduceIte] at has
        rcases has with ⟨hij, hjlen, hbl, hstop⟩
        simp only [SkipBlanksSpec, hlen, ↓reduceIte]
        refine ⟨hij, hjlen, ?_, ?_⟩
        · intro k hk1 hk2
          have hkt : k < bs.length := by omega
          have hbl' : isBlank (bs[k]'hkt) = true := by
            rcases hbl k hkt hk1 hk2 with hb | hb <;>
            · simp [isBlank, hb, SqlSpec.Arrays.bSpace, SqlSpec.Arrays.bTab]
          exact ⟨bs[k]'hkt, List.getElem?_eq_getElem hkt, hbl'⟩
        · by_cases hje : SqlSpec.Arrays.skipBlanks bs i.toNat = bs.length
          · exact Or.inl hje
          · right
            have hjlt : SqlSpec.Arrays.skipBlanks bs i.toNat < bs.length := by omega
            have hnb := hstop hjlt
            have hnb' : isBlank (bs[SqlSpec.Arrays.skipBlanks bs i.toNat]'hjlt) = false := by
              cases hb : isBlank (bs[SqlSpec.Arrays.skipBlanks bs i.toNat]'hjlt)
              · rfl
              · exfalso; apply hnb
                simp only [isBlank, Bool.or_eq_true, beq_iff_eq] at hb
                rcases hb with h | h
                · exact Or.inl h
                · exact Or.inr h
            exact ⟨bs[SqlSpec.Arrays.skipBlanks bs i.toNat]'hjlt, List.getElem?_eq_getElem hjlt, hnb'⟩
    simp [skipBlanksSigned, SqlSpec.Arrays.skipBlanksSigned, hneg, hsb_eq]

/-- Cross-module equivalence: non-NULL `OtherText.convertLong` equals `Arrays.parseLong`. -/
theorem othertext_eq_arrays_parseLong (raw : List UInt8) :
    convertLong raw false = SqlSpec.Arrays.parseLong raw := by
  have hallDig : ∀ ds, (∀ b ∈ ds, isDigit b = true) ↔ SqlSpec.Arrays.AllDigitBytes ds := by
    intro ds
    constructor <;> intro h b hb
    · have hb' := h b hb
      simp only [isDigit, Bool.and_eq_true, decide_eq_true_eq, UInt8.le_iff_toNat_le] at hb'
      exact hb'
    · have hb' := h b hb
      simp only [isDigit, Bool.and_eq_true, decide_eq_true_eq, UInt8.le_iff_toNat_le]
      exact hb'
  have hminEq : longMin = SqlSpec.Arrays.INT64_MIN := rfl
  have hmaxEq : longMax = SqlSpec.Arrays.INT64_MAX := rfl
  have hiff : ∀ v, convertLong raw false = some v ↔ SqlSpec.Arrays.parseLong raw = some v := by
    intro v
    rw [convertLong_iff_spec]
    constructor
    · intro hs
      apply SqlSpec.Arrays.parseLong_complete
      rcases hs with ⟨_, neg, ds, hsh, hne, hdig, hmin, hmax, hv⟩
      have had := (hallDig ds).mp hdig
      have hdv := digitsValue_eq_arrays ds
      have hbounds : SqlSpec.Arrays.INT64_MIN ≤ v ∧ v ≤ SqlSpec.Arrays.INT64_MAX :=
        ⟨hminEq ▸ hv ▸ hmin, hmaxEq ▸ hv ▸ hmax⟩
      rcases hsh with ⟨hraw, rfl⟩ | ⟨rfl, rfl⟩ | ⟨rfl, rfl⟩
      · subst hraw
        cases raw with
        | nil => exact absurd rfl hne
        | cons d rest =>
          exact SqlSpec.Arrays.ParseLongSpec.unsigned d rest v
            ((hallDig (d :: rest)).mp hdig d (by simp))
            (fun b hb => (hallDig (d :: rest)).mp hdig b (by simp [hb]))
            (by simpa [hdv] using hv) hbounds
      · exact SqlSpec.Arrays.ParseLongSpec.plus ds v hne had (by simpa [hdv] using hv) hbounds
      · exact SqlSpec.Arrays.ParseLongSpec.minus ds v hne had (by simpa [hdv] using hv) hbounds
    · intro hp
      have hps := SqlSpec.Arrays.parseLong_sound raw v hp
      cases hps with
      | unsigned d rest _ hd hrest hv hbounds =>
        have hdig : ∀ b ∈ d :: rest, isDigit b = true := fun b hb => by
          rcases List.mem_cons.mp hb with hbd | hb'
          · subst hbd; exact (hallDig [b]).mpr (fun x hx => by simp at hx; subst hx; exact hd) b (by simp)
          · exact (hallDig rest).mpr hrest b hb'
        refine ⟨Or.inl ⟨by simp, hdig⟩, false, d :: rest, Or.inl ⟨rfl, rfl⟩, by simp, hdig, ?_, ?_, ?_⟩
        · simpa [digitsValue_eq_arrays, hminEq, hv] using hbounds.1
        · simpa [digitsValue_eq_arrays, hmaxEq, hv] using hbounds.2
        · simp [digitsValue_eq_arrays, hv]
      | plus ds _ hne had hv hbounds =>
        have hdig := (hallDig ds).mpr had
        refine ⟨Or.inr ⟨43, ds, rfl, by decide, hne, hdig⟩, false, ds, Or.inr (Or.inl ⟨rfl, rfl⟩),
          hne, hdig, ?_, ?_, ?_⟩
        · simpa [digitsValue_eq_arrays, hminEq, hv] using hbounds.1
        · simpa [digitsValue_eq_arrays, hmaxEq, hv] using hbounds.2
        · simp [digitsValue_eq_arrays, hv]
      | minus ds _ hne had hv hbounds =>
        have hdig := (hallDig ds).mpr had
        refine ⟨Or.inr ⟨45, ds, rfl, by decide, hne, hdig⟩, true, ds, Or.inr (Or.inr ⟨rfl, rfl⟩),
          hne, hdig, ?_, ?_, ?_⟩
        · simpa [digitsValue_eq_arrays, hminEq, hv] using hbounds.1
        · simpa [digitsValue_eq_arrays, hmaxEq, hv] using hbounds.2
        · simp [digitsValue_eq_arrays, hv]
  cases h1 : convertLong raw false with
  | none =>
    cases h2 : SqlSpec.Arrays.parseLong raw with
    | none => rfl
    | some v => exfalso; have := (hiff v).mpr h2; rw [h1] at this; cases this
  | some v =>
    exact ((hiff v).mp h1).symm

/-- Cross-module equivalence: `OtherText.readIntSigned` equals `Integers.readIntSigned`. -/
theorem othertext_eq_integers_readIntSigned (bs : List UInt8) (start minD maxD : Int) :
    readIntSigned bs start minD maxD = SqlSpec.Integers.readIntSigned bs start minD maxD := by
  by_cases hneg : start < 0
  · simp [readIntSigned, SqlSpec.Integers.readIntSigned, hneg]
  · have hnat : readInt bs start.toNat minD maxD =
        SqlSpec.Integers.readIntModel bs start.toNat minD maxD := by
      have hiff : ∀ v nxt, readInt bs start.toNat minD maxD = some (v, nxt) ↔
          SqlSpec.Integers.readIntModel bs start.toNat minD maxD = some (v, nxt) := by
        intro v nxt
        have hintMaxEq : intMax = SqlSpec.Integers.INT_MAX := rfl
        rw [readInt_iff_spec, SqlSpec.Integers.readInt_sound_complete]
        by_cases hcond : start.toNat < bs.length ∧ maxD > 0
        · have hcap : SqlSpec.Integers.digitCap maxD = maxD.toNat := by
            simp [SqlSpec.Integers.digitCap, hcond.2]
          constructor
          · intro hs
            simp only [ReadIntSpec, hcond] at hs
            rcases hs with ⟨ds, tail, hEq, hDig, hLen, hStop, hmin, hmax, hv, hnxt⟩
            have hdropTake : (bs.drop start.toNat).take ds.length = ds := by
              rw [hEq, List.take_left]
            have hrun : SqlSpec.Integers.isMaximalBoundedDigitRun (bs.drop start.toNat) maxD ds.length := by
              refine ⟨by omega, ?_, ?_, ?_⟩
              · have := congrArg List.length hEq
                simp only [List.length_append] at this
                omega
              · intro b hb
                rw [hdropTake] at hb
                exact (isDigit_iff_integers b).mp (hDig b hb)
              · rcases hStop with h1 | rfl | ⟨t, rest, rfl, hnd⟩
                · left; rw [hcap]; exact h1
                · right; left
                  have := congrArg List.length hEq
                  simp only [List.append_nil] at this
                  exact this.symm
                · right; right
                  refine ⟨t, ?_, fun hsp => by rw [(isDigit_iff_integers t).mpr hsp] at hnd; cases hnd⟩
                  rw [hEq, List.getElem?_append_right (Nat.le_refl _)]
                  simp
            refine ⟨ds.length, hrun, hmin, hnxt, ?_, ?_, ?_⟩
            · rw [hdropTake, hv, digitsValue_eq_integers]
            · rw [hv]; exact Int.natCast_nonneg _
            · rw [hv, ← hintMaxEq]; exact hmax
          · intro hi
            dsimp only [SqlSpec.Integers.readIntSpec] at hi
            rcases hi with ⟨k, hrun, hkmin, hnxt, hv, _, hmax⟩
            rcases hrun with ⟨hkcap, hklen, htakeDig, hkstop⟩
            simp only [ReadIntSpec, hcond]
            refine ⟨(bs.drop start.toNat).take k, (bs.drop start.toNat).drop k, (List.take_append_drop k _).symm,
              ?_, by rw [List.length_take]; omega, ?_, ?_, ?_, ?_, ?_⟩
            · intro b hb; exact (isDigit_iff_integers b).mpr (htakeDig b hb)
            · rcases hkstop with h1 | h2 | ⟨b, hget, hnb⟩
              · left; rw [List.length_take, hcap] at *; omega
              · right; left; exact List.drop_eq_nil_of_le (by omega)
              · right; right
                have hdl : ((bs.drop start.toNat).drop k)[0]? = some b := by
                  simpa [List.getElem?_drop] using hget
                cases hd : (bs.drop start.toNat).drop k with
                | nil => rw [hd] at hdl; cases hdl
                | cons c cs =>
                  rw [hd] at hdl
                  injection hdl with hcb
                  have hcnb : isDigit c = false := by
                    cases hd' : isDigit c
                    · rfl
                    · exfalso; rw [← hcb] at hnb; exact hnb ((isDigit_iff_integers c).mp hd')
                  exact ⟨c, cs, rfl, hcnb⟩
            · rw [List.length_take]; omega
            · rw [digitsValue_eq_integers, hintMaxEq, ← hv]; exact hmax
            · rw [hv, digitsValue_eq_integers]
            · rw [List.length_take]; omega
        · have hnotPos : ¬ (maxD > 0) ∨ start.toNat ≥ bs.length := by omega
          have hzeroRun : ∀ k, SqlSpec.Integers.isMaximalBoundedDigitRun (bs.drop start.toNat) maxD k → k = 0 := by
            intro k ⟨hcapk, hklen, _, _⟩
            rcases hnotPos with hnp | hge
            · have : SqlSpec.Integers.digitCap maxD = 0 := by
                simp only [SqlSpec.Integers.digitCap]
                split
                · contradiction
                · rfl
              omega
            · have : (bs.drop start.toNat).length = 0 := by rw [List.length_drop]; omega
              omega
          constructor
          · intro hs
            simp only [ReadIntSpec, hcond] at hs
            rcases hs with ⟨hmin0, rfl, rfl⟩
            refine ⟨0, ⟨by omega, by omega, by simp, ?_⟩, hmin0, by simp, by simp [SqlSpec.Integers.evalDigits],
              by decide, by decide⟩
            rcases hnotPos with hnp | hge
            · left; simp only [SqlSpec.Integers.digitCap]
              split
              · contradiction
              · rfl
            · right; left; simp; omega
          · intro hi
            dsimp only [SqlSpec.Integers.readIntSpec] at hi
            rcases hi with ⟨k, hrun, hkmin, hnxt, hv, _, _⟩
            have hk0 := hzeroRun k hrun
            subst hk0
            simp only [ReadIntSpec, hcond]
            exact ⟨hkmin, by simpa [SqlSpec.Integers.evalDigits] using hv, hnxt⟩
      cases h1 : readInt bs start.toNat minD maxD with
      | none =>
        cases h2 : SqlSpec.Integers.readIntModel bs start.toNat minD maxD with
        | none => rfl
        | some p => exfalso; have := (hiff p.1 p.2).mpr h2; rw [h1] at this; cases this
      | some p =>
        rcases p with ⟨v, nxt⟩
        exact ((hiff v nxt).mp h1).symm
    simp [readIntSigned, SqlSpec.Integers.readIntSigned, hneg, hnat]
    rfl

/-- Cross-module equivalence: `OtherText.toLongSaturating` equals `Integers.toLongSaturatingModel`. -/
theorem othertext_eq_integers_toLongSaturating (bs : List UInt8) :
    toLongSaturating bs = SqlSpec.Integers.toLongSaturatingModel bs := by
  have hpl : SqlSpec.Integers.PLUS_BYTE = 43 := rfl
  have hmn : SqlSpec.Integers.MINUS_BYTE = 45 := rfl
  have hmaxPref : ∀ l ds rest,
      (ds ≠ [] ∧ (∀ b ∈ ds, isDigit b = true) ∧ l = ds ++ rest ∧
        (rest = [] ∨ ∃ t r, rest = t :: r ∧ isDigit t = false)) ↔
      SqlSpec.Integers.isMaximalDigitPrefix l ds rest := by
    intro l ds rest
    constructor
    · rintro ⟨hne, hdig, hEq, hstop⟩
      refine ⟨hne, fun b hb => (isDigit_iff_integers b).mp (hdig b hb), hEq, fun c hc => ?_⟩
      rcases hstop with rfl | ⟨t, r, rfl, ht⟩
      · simp at hc
      · simp at hc; subst hc
        intro hsp; rw [(isDigit_iff_integers t).mpr hsp] at ht; cases ht
    · rintro ⟨hne, hdig, hEq, hstop⟩
      refine ⟨hne, fun b hb => (isDigit_iff_integers b).mpr (hdig b hb), hEq, ?_⟩
      cases hr : rest with
      | nil => exact Or.inl rfl
      | cons t r =>
        right
        refine ⟨t, r, rfl, ?_⟩
        cases ht : isDigit t
        · rfl
        · exfalso; exact hstop t (by simp [hr]) ((isDigit_iff_integers t).mp ht)
  have hclamp : ∀ x, clampLong x = SqlSpec.Integers.clampLong x := fun _ => rfl
  have hiff : ∀ v, toLongSaturating bs = some v ↔
      SqlSpec.Integers.toLongSaturatingModel bs = some v := by
    intro v
    rw [toLongSaturating_iff_spec, SqlSpec.Integers.toLongSaturating_sound_complete]
    constructor
    · rintro ⟨neg, ds, tail, hsh, hne, hdig, htail, hv⟩
      have hdv := digitsValue_eq_integers ds
      rcases hsh with hEq | ⟨hEq, rfl⟩
      · cases neg
        · have hbs' : bs = ds ++ tail := by simpa using hEq
          have hmp := (hmaxPref bs ds tail).mp ⟨hne, hdig, hbs', htail⟩
          refine ⟨1, ds, ⟨tail, Or.inl ⟨rfl, hmp⟩⟩, ?_⟩
          simpa [hdv, hclamp] using hv
        · have hbs' : bs = 45 :: (ds ++ tail) := by simpa [List.cons_append] using hEq
          have hmp := (hmaxPref (ds ++ tail) ds tail).mp ⟨hne, hdig, rfl, htail⟩
          refine ⟨-1, ds, ⟨tail, Or.inr (Or.inr ⟨rfl, ds ++ tail, hmn ▸ hbs', hmp⟩)⟩, ?_⟩
          rw [hv, hclamp, hdv]
          simp [Int.neg_one_mul]
      · have hbs' : bs = 43 :: (ds ++ tail) := by simpa [List.cons_append] using hEq
        have hmp := (hmaxPref (ds ++ tail) ds tail).mp ⟨hne, hdig, rfl, htail⟩
        refine ⟨1, ds, ⟨tail, Or.inr (Or.inl ⟨rfl, ds ++ tail, hpl ▸ hbs', hmp⟩)⟩, ?_⟩
        simpa [hdv, hclamp] using hv
    · rintro ⟨sign, ds, ⟨rest, hs | ⟨hsign, r, hEq, hmp⟩ | ⟨hsign, r, hEq, hmp⟩⟩, hv⟩
      · rcases hs with ⟨rfl, hmp⟩
        obtain ⟨hne, hdig, hbs, hstop⟩ := (hmaxPref bs ds rest).mpr hmp
        refine ⟨false, ds, rest, Or.inl (by simpa using hbs), hne, hdig, hstop, ?_⟩
        simpa [digitsValue_eq_integers, hclamp] using hv
      · rcases hEq with rfl
        obtain ⟨hne, hdig, hr, hstop⟩ := (hmaxPref r ds rest).mpr hmp
        refine ⟨false, ds, rest, Or.inr ⟨by rw [hpl, hr]; simp, rfl⟩, hne, hdig, hstop, ?_⟩
        simp only [Bool.false_eq_true, ↓reduceIte]
        rw [hv, digitsValue_eq_integers, hsign, Int.one_mul, hclamp]
      · rcases hEq with rfl
        obtain ⟨hne, hdig, hr, hstop⟩ := (hmaxPref r ds rest).mpr hmp
        refine ⟨true, ds, rest, Or.inl (by rw [hmn, hr]; simp), hne, hdig, hstop, ?_⟩
        simp only [↓reduceIte]
        rw [hv, digitsValue_eq_integers, hsign, Int.neg_one_mul, hclamp]
  cases h1 : toLongSaturating bs with
  | none =>
    cases h2 : SqlSpec.Integers.toLongSaturatingModel bs with
    | none => rfl
    | some v => exfalso; have := (hiff v).mpr h2; rw [h1] at this; cases this
  | some v =>
    exact ((hiff v).mp h1).symm

-- ============================================================================
-- Section 5: Test Vectors (Curated Adversarial + Bounded Exhaustive)
-- ============================================================================

private def allWordsOfLen (alphabet : List UInt8) : Nat → List (List UInt8)
  | 0 => [[]]
  | n + 1 =>
    let shorter := allWordsOfLen alphabet n
    shorter.flatMap (fun w => alphabet.map (fun c => c :: w))

private def allWordsUpTo (alphabet : List UInt8) : Nat → List (List UInt8)
  | 0 => [[]]
  | n + 1 => allWordsUpTo alphabet n ++ allWordsOfLen alphabet (n + 1)

-- 5.1 Vectors for `is_decimal_integer`

private def curatedDecimalInputs : List (List UInt8) :=
  [ bytesOf ""
  , bytesOf "+"
  , bytesOf "-"
  , bytesOf "0"
  , bytesOf "+0"
  , bytesOf "-0"
  , bytesOf "00000"
  , bytesOf "+00042"
  , bytesOf "-00042"
  , bytesOf "42"
  , bytesOf "9223372036854775807"
  , bytesOf "-9223372036854775808"
  , bytesOf "99999999999999999999999999"
  , bytesOf "-99999999999999999999999999"
  , bytesOf " 42"
  , bytesOf "42 "
  , bytesOf "\t42"
  , bytesOf "42\t"
  , bytesOf "\n42"
  , bytesOf "\r42"
  , bytesOf "+ 42"
  , bytesOf "- 42"
  , bytesOf "0x10"
  , bytesOf "0X10"
  , bytesOf "0b101"
  , bytesOf "0B101"
  , bytesOf "0o77"
  , bytesOf "0O77"
  , bytesOf "-0x10"
  , bytesOf "+0b1"
  , bytesOf "++1"
  , bytesOf "--1"
  , bytesOf "+-1"
  , bytesOf "-+1"
  , bytesOf "1+2"
  , bytesOf "1-2"
  , bytesOf "1+"
  , bytesOf "1-"
  , bytesOf "1.0"
  , bytesOf ".5"
  , bytesOf "1e5"
  , bytesOf "1_000"
  , bytesOf "abc"
  , bytesOf "12a"
  , bytesOf "a12"
  , [0]
  , [49, 0]
  , [0, 49]
  , [49, 0, 50]
  , [45, 0]
  , [128]
  , [255]
  , [49, 128]
  ]

private def exhaustiveDecimalInputs : List (List UInt8) :=
  allWordsUpTo [48, 57, 43, 45, 32, 120, 0] 2 ++
  allWordsOfLen [48, 57, 43, 45, 32, 120] 3

private def decimalInputs : List (List UInt8) :=
  curatedDecimalInputs ++ exhaustiveDecimalInputs

-- 5.2 Vectors for `to_long_saturating`

private def curatedSaturatingInputs : List (List UInt8) :=
  [ bytesOf ""
  , bytesOf "+"
  , bytesOf "-"
  , bytesOf "0"
  , bytesOf "+0"
  , bytesOf "-0"
  , bytesOf "-00000000000000000000"
  , bytesOf "+0000000000000000000042"
  , bytesOf "1"
  , bytesOf "-1"
  , bytesOf "+1"
  , bytesOf "42"
  , bytesOf "-42"
  , bytesOf "12abc"
  , bytesOf "-12abc"
  , bytesOf "+12xyz"
  , bytesOf "0x10"
  , bytesOf "0b11"
  , bytesOf "0o77"
  , [49, 50, 0, 57, 57]
  , [45, 49, 50, 0, 57, 57]
  , [0, 49, 50]
  , bytesOf " 12"
  , bytesOf "\t12"
  , bytesOf "+ 12"
  , bytesOf "- 12"
  , bytesOf "abc"
  , bytesOf "++1"
  , bytesOf "--1"
  , bytesOf "9223372036854775806"
  , bytesOf "9223372036854775807"
  , bytesOf "9223372036854775808"
  , bytesOf "9223372036854775809"
  , bytesOf "+9223372036854775807"
  , bytesOf "+9223372036854775808"
  , bytesOf "92233720368547758070"
  , bytesOf "99999999999999999999"
  , bytesOf "000000000000000000009223372036854775807"
  , bytesOf "000000000000000000009223372036854775808"
  , bytesOf "-9223372036854775807"
  , bytesOf "-9223372036854775808"
  , bytesOf "-9223372036854775809"
  , bytesOf "-9223372036854775810"
  , bytesOf "-92233720368547758080"
  , bytesOf "-99999999999999999999"
  , bytesOf "-000000000000000000009223372036854775808"
  , bytesOf "-000000000000000000009223372036854775809"
  , bytesOf "9223372036854775808abc"
  , bytesOf "-9223372036854775809xyz"
  , bytesOf "-9223372036854775808abc"
  , [49, 128]
  ]

private def exhaustiveSaturatingInputs : List (List UInt8) :=
  allWordsUpTo [48, 49, 57, 43, 45, 32, 97] 2 ++
  allWordsOfLen [48, 57, 43, 45, 32, 97] 3

private def saturatingInputs : List (List UInt8) :=
  curatedSaturatingInputs ++ exhaustiveSaturatingInputs

-- 5.3 Vectors for `read_int`

private structure ReadIntCase where
  bs : List UInt8
  start : Int
  minD : Int
  maxD : Int

private def curatedReadIntCases : List ReadIntCase :=
  [ ⟨bytesOf "", 0, 0, 0⟩
  , ⟨bytesOf "", 0, 0, 2⟩
  , ⟨bytesOf "", 0, 1, 2⟩
  , ⟨bytesOf "123", -1, 0, 2⟩
  , ⟨bytesOf "123", -5, 1, 2⟩
  , ⟨bytesOf "123", 3, 0, 2⟩
  , ⟨bytesOf "123", 3, 1, 2⟩
  , ⟨bytesOf "123", 5, 0, 2⟩
  , ⟨bytesOf "123", 5, 1, 2⟩
  , ⟨bytesOf "123", 0, 0, 0⟩
  , ⟨bytesOf "123", 0, 1, 0⟩
  , ⟨bytesOf "123", 0, 0, -1⟩
  , ⟨bytesOf "123", 0, -1, 0⟩
  , ⟨bytesOf "1234", 0, 3, 2⟩
  , ⟨bytesOf "abc", 0, 0, 2⟩
  , ⟨bytesOf "abc", 0, -1, 2⟩
  , ⟨bytesOf "abc", 0, 1, 2⟩
  , ⟨bytesOf "12a34", 0, 1, 5⟩
  , ⟨bytesOf "12a34", 3, 1, 5⟩
  , ⟨bytesOf "12-34", 0, 1, 5⟩
  , ⟨bytesOf "0x10", 0, 1, 4⟩
  , ⟨[49, 50, 0, 51, 52], 0, 1, 5⟩
  , ⟨[49, 50, 0, 51, 52], 3, 1, 5⟩
  , ⟨bytesOf "123456", 0, 1, 2⟩
  , ⟨bytesOf "123456", 2, 1, 3⟩
  , ⟨bytesOf "0007", 0, 1, 4⟩
  , ⟨bytesOf "00000000000000042", 0, 1, 20⟩
  , ⟨bytesOf "2147483646", 0, 1, 10⟩
  , ⟨bytesOf "2147483647", 0, 1, 10⟩
  , ⟨bytesOf "2147483648", 0, 1, 10⟩
  , ⟨bytesOf "2147483648", 0, 1, 9⟩
  , ⟨bytesOf "9999999999", 0, 1, 10⟩
  , ⟨bytesOf "00000000002147483647", 0, 1, 20⟩
  , ⟨bytesOf "00000000002147483648", 0, 1, 20⟩
  , ⟨bytesOf "+12", 0, 1, 4⟩
  , ⟨bytesOf "-12", 0, 1, 4⟩
  , ⟨bytesOf " 12", 0, 1, 4⟩
  , ⟨bytesOf "\t12", 0, 1, 4⟩
  , ⟨bytesOf "2026-11-28", 0, 1, 6⟩
  , ⟨bytesOf "2026-11-28", 5, 1, 2⟩
  , ⟨bytesOf "2026-11-28", 8, 1, 2⟩
  ]

private def exhaustiveReadIntCases : List ReadIntCase :=
  let short := allWordsUpTo [48, 57, 45, 120] 2
  let params : List (Int × Int × Int) :=
    [(0, 0, 2), (0, 1, 2), (0, 2, 4), (1, 0, 2), (1, 1, 2)]
  let fromShort := short.flatMap (fun w => params.map (fun (s, mn, mx) => ⟨w, s, mn, mx⟩))
  let len3 := allWordsOfLen [48, 57, 45, 120] 3
  let fromLen3 := len3.map (fun w => ⟨w, 0, 1, 2⟩)
  fromShort ++ fromLen3

private def readIntCases : List ReadIntCase :=
  curatedReadIntCases ++ exhaustiveReadIntCases

-- 5.4 Vectors for `skip_blanks`

private structure SkipBlanksCase where
  bs : List UInt8
  start : Int

private def curatedSkipBlanksCases : List SkipBlanksCase :=
  [ ⟨bytesOf "", 0⟩
  , ⟨bytesOf "", 3⟩
  , ⟨bytesOf "", -1⟩
  , ⟨bytesOf "   ", -5⟩
  , ⟨bytesOf " ", 0⟩
  , ⟨bytesOf "\t", 0⟩
  , ⟨bytesOf " \t \t ", 0⟩
  , ⟨bytesOf "\n", 0⟩
  , ⟨bytesOf "\r", 0⟩
  , ⟨[11], 0⟩
  , ⟨[12], 0⟩
  , ⟨[128], 0⟩
  , ⟨[255], 0⟩
  , ⟨[128, 32], 0⟩
  , ⟨[255, 9], 0⟩
  , ⟨bytesOf "  abc", 0⟩
  , ⟨bytesOf "  abc", 1⟩
  , ⟨bytesOf "  abc", 2⟩
  , ⟨bytesOf "\t\tabc", 0⟩
  , ⟨bytesOf " \t\nabc", 0⟩
  , ⟨bytesOf "abc   ", 0⟩
  , ⟨bytesOf "abc   ", 3⟩
  , ⟨bytesOf "abc   ", 6⟩
  , ⟨bytesOf "abc   ", 10⟩
  , ⟨[0, 32, 9], 0⟩
  , ⟨[32, 9, 0, 32], 0⟩
  , ⟨[32, 9, 0, 32], 1⟩
  , ⟨[32, 9, 0, 32], 2⟩
  ]

private def exhaustiveSkipBlanksCases : List SkipBlanksCase :=
  let words := allWordsUpTo [32, 9, 10, 97] 3
  words.flatMap (fun w => [⟨w, 0⟩, ⟨w, 1⟩])

private def skipBlanksCases : List SkipBlanksCase :=
  curatedSkipBlanksCases ++ exhaustiveSkipBlanksCases

-- 5.5 Vectors for `convert_value` (`bool` and `long`)

private def curatedBoolStrings : List (List UInt8) :=
  [ bytesOf ""
  , bytesOf "0"
  , bytesOf "1"
  , bytesOf "t"
  , bytesOf "f"
  , bytesOf "true"
  , bytesOf "false"
  , bytesOf "TRUE"
  , bytesOf "T"
  , bytesOf "True"
  , bytesOf "yes"
  , bytesOf "on"
  , bytesOf " 1"
  , bytesOf "1 "
  , bytesOf "t "
  , bytesOf " true"
  , [116, 114, 117, 101, 0]
  , [0]
  , bytesOf "2"
  , bytesOf "-1"
  , bytesOf "true "
  , bytesOf "true1"
  , bytesOf "1true"
  , bytesOf "tr"
  , bytesOf "tru"
  , bytesOf "false "
  , bytesOf "\n1"
  , bytesOf "\t1"
  , [116, 0]
  , [0, 49]
  , [255]
  ]

private def convertBoolCases : List (List UInt8 × Bool) :=
  let inputs := curatedBoolStrings ++ allWordsUpTo [49, 116, 32, 48] 2
  inputs.flatMap (fun raw => [(raw, false), (raw, true)])

private def curatedConvertLongStrings : List (List UInt8) :=
  [ bytesOf ""
  , bytesOf "+"
  , bytesOf "-"
  , bytesOf "0"
  , bytesOf "+0"
  , bytesOf "-0"
  , bytesOf "42"
  , bytesOf "+42"
  , bytesOf "-42"
  , bytesOf " 42"
  , bytesOf "42 "
  , bytesOf "\t42"
  , bytesOf "0x10"
  , bytesOf "0b10"
  , bytesOf "0o10"
  , bytesOf "12abc"
  , [49, 0, 50]
  , bytesOf "9223372036854775807"
  , bytesOf "-9223372036854775808"
  , bytesOf "9223372036854775808"
  , bytesOf "-9223372036854775809"
  , bytesOf "99999999999999999999"
  , bytesOf "garbage"
  , bytesOf "000000000000000000009223372036854775807"
  , bytesOf "-000000000000000000009223372036854775808"
  , bytesOf "+9223372036854775807"
  , bytesOf "+9223372036854775808"
  , bytesOf "9223372036854775810"
  , bytesOf "-9223372036854775810"
  , bytesOf "18446744073709551615"
  , bytesOf "++1"
  , bytesOf "--1"
  , bytesOf "1.0"
  , bytesOf "1\n"
  , [11, 49]
  , [255]
  , [0, 49]
  , [49, 0]
  ]

private def convertLongCases : List (List UInt8 × Bool) :=
  let curatedPairs := curatedConvertLongStrings.flatMap (fun raw => [(raw, false), (raw, true)])
  let exPairs := (allWordsUpTo [48, 57, 43, 45, 32, 120] 2).map (fun raw => (raw, false))
  curatedPairs ++ exPairs

-- 5.6 Vectors for `convert_value` across all integer widths, pointers, and error paths

private structure WidthCase where
  width : IntWidth
  raw : List UInt8
  isNull : Bool

private def intWidthInputs (w : IntWidth) : List (List UInt8 × Bool) :=
  let texts : List (List UInt8) :=
    match w with
    | .char    => [bytesOf "0", bytesOf "-0", bytesOf "-1", bytesOf "255", bytesOf "256", bytesOf "000255", bytesOf "0x10", bytesOf " 1", bytesOf ""]
    | .ichar   => [bytesOf "0", bytesOf "-0", bytesOf "-128", bytesOf "127", bytesOf "128", bytesOf "-129", bytesOf "+127", bytesOf "0x10", bytesOf "abc"]
    | .short   => [bytesOf "0", bytesOf "-0", bytesOf "-32768", bytesOf "32767", bytesOf "32768", bytesOf "-32769", bytesOf "+32767", bytesOf " 5", bytesOf ""]
    | .ushort  => [bytesOf "0", bytesOf "-0", bytesOf "-1", bytesOf "65535", bytesOf "65536", bytesOf "+65535", bytesOf "0x10", bytesOf "1.0"]
    | .int     => [bytesOf "0", bytesOf "-0", bytesOf "-2147483648", bytesOf "2147483647", bytesOf "2147483648", bytesOf "-2147483649", bytesOf "0000002147483647", bytesOf "0x10", bytesOf " 42"]
    | .uint    => [bytesOf "0", bytesOf "-0", bytesOf "-1", bytesOf "4294967295", bytesOf "4294967296", bytesOf "+4294967295", bytesOf "0x10", bytesOf ""]
    | .ulong   => [bytesOf "0", bytesOf "-0", bytesOf "-1", bytesOf "18446744073709551615", bytesOf "18446744073709551616", bytesOf "+18446744073709551615", bytesOf "0x10", bytesOf "bad"]
    | .int128  => [bytesOf "0", bytesOf "-0", bytesOf "-170141183460469231731687303715884105728", bytesOf "170141183460469231731687303715884105727", bytesOf "170141183460469231731687303715884105728", bytesOf "-170141183460469231731687303715884105729", bytesOf "9223372036854775808", bytesOf "-9223372036854775809", bytesOf "0x10", bytesOf ""]
    | .uint128 => [bytesOf "0", bytesOf "-0", bytesOf "-1", bytesOf "340282366920938463463374607431768211455", bytesOf "340282366920938463463374607431768211456", bytesOf "18446744073709551616", bytesOf "0x10", bytesOf "bad"]
    | .long    => []
  texts.flatMap (fun raw => [(raw, false), (raw, true)])

private def charCases : List (List UInt8 × Bool) := intWidthInputs .char
private def icharCases : List (List UInt8 × Bool) := intWidthInputs .ichar
private def shortCases : List (List UInt8 × Bool) := intWidthInputs .short
private def ushortCases : List (List UInt8 × Bool) := intWidthInputs .ushort
private def intCases : List (List UInt8 × Bool) := intWidthInputs .int
private def uintCases : List (List UInt8 × Bool) := intWidthInputs .uint
private def ulongCases : List (List UInt8 × Bool) := intWidthInputs .ulong
private def int128Cases : List (List UInt8 × Bool) := intWidthInputs .int128
private def uint128Cases : List (List UInt8 × Bool) := intWidthInputs .uint128

private def ptrLongCases : List (List UInt8 × Bool × Bool) :=
  -- (raw, isNull, startNonNull)
  [ (bytesOf "42", false, false)
  , (bytesOf "-7", false, true)
  , (bytesOf "9223372036854775807", false, false)
  , (bytesOf "", true, false)
  , (bytesOf "ignored", true, true)
  , (bytesOf "9223372036854775808", false, false)
  , (bytesOf "9223372036854775808", false, true)
  , (bytesOf "0x10", false, true)
  , (bytesOf "", false, false)
  ]

private def ptrBoolCases : List (List UInt8 × Bool × Bool) :=
  [ (bytesOf "true", false, false)
  , (bytesOf "1", false, true)
  , (bytesOf "t", false, false)
  , (bytesOf "false", false, true)
  , (bytesOf "maybe", false, false)
  , (bytesOf "", true, false)
  , (bytesOf "1", true, true)
  ]

private def emitWidthLit (w : IntWidth) (i : Int) : String :=
  match w with
  | .char    => toString i
  | .ichar   => "(ichar)(" ++ toString i ++ ")"
  | .short   => "(short)(" ++ toString i ++ ")"
  | .ushort  => "(ushort)(" ++ toString i ++ ")"
  | .int     => if i == -2147483648 then "(-2147483647 - 1)" else toString i
  | .uint    => toString i ++ "U"
  | .long    => c3Long i
  | .ulong   => toString i ++ "UL"
  | .int128  =>
    if i == int128Min then "int128::min"
    else if i == int128Max then "int128::max"
    else
      let q := i / 18446744073709551616
      let r := i % 18446744073709551616
      "((int128)" ++ c3Long q ++ " * ((int128)1 << 64) + (int128)" ++ toString r ++ "UL)"
  | .uint128 =>
    if i == uint128Max then "uint128::max"
    else
      let q := i / 18446744073709551616
      let r := i % 18446744073709551616
      "((uint128)" ++ toString q ++ "UL * ((uint128)1 << 64) + (uint128)" ++ toString r ++ "UL)"

-- ============================================================================
-- Section 6: C3 Conformance Test Generation (`lean_othertext_conformance_test.c3`)
-- ============================================================================

private def emitDecimalVec (bs : List UInt8) : String :=
  "\t{ " ++ c3Bytes bs ++ ", " ++ c3Bool (isDecimalInteger bs) ++ " },"

private def emitSaturatingVec (bs : List UInt8) : String :=
  match toLongSaturating bs with
  | some v => "\t{ " ++ c3Bytes bs ++ ", true, " ++ c3Long v ++ " },"
  | none => "\t{ " ++ c3Bytes bs ++ ", false, 0L },"

private def emitReadIntVec (c : ReadIntCase) : String :=
  match readIntSigned c.bs c.start c.minD c.maxD with
  | some (v, nxt) =>
    "\t{ " ++ c3Bytes c.bs ++ ", " ++ toString c.start ++ ", " ++ toString c.minD ++ ", " ++
    toString c.maxD ++ ", true, " ++ toString v ++ ", " ++ toString nxt ++ " },"
  | none =>
    "\t{ " ++ c3Bytes c.bs ++ ", " ++ toString c.start ++ ", " ++ toString c.minD ++ ", " ++
    toString c.maxD ++ ", false, 0, " ++ toString c.start ++ " },"

private def emitSkipBlanksVec (c : SkipBlanksCase) : String :=
  "\t{ " ++ c3Bytes c.bs ++ ", " ++ toString c.start ++ ", " ++
  toString (skipBlanksSigned c.bs c.start) ++ " },"

private def emitConvertBoolVec (p : List UInt8 × Bool) : String :=
  "\t{ " ++ c3Bytes p.1 ++ ", " ++ c3Bool p.2 ++ ", " ++
  c3Bool (convertBool p.1 p.2) ++ " },"

private def emitConvertLongVec (p : List UInt8 × Bool) : String :=
  match convertLong p.1 p.2 with
  | some v =>
    "\t{ " ++ c3Bytes p.1 ++ ", " ++ c3Bool p.2 ++ ", true, " ++ c3Long v ++ " },"
  | none =>
    "\t{ " ++ c3Bytes p.1 ++ ", " ++ c3Bool p.2 ++ ", false, 0L },"

private def emitWidthVec (w : IntWidth) (p : List UInt8 × Bool) : String :=
  match convertIntWidth w p.1 p.2 with
  | some v =>
    "\t{ " ++ c3Bytes p.1 ++ ", " ++ c3Bool p.2 ++ ", true, " ++ emitWidthLit w v ++ " },"
  | none =>
    "\t{ " ++ c3Bytes p.1 ++ ", " ++ c3Bool p.2 ++ ", false, " ++ emitWidthLit w 0 ++ " },"

private def emitPtrLongVec (t : List UInt8 × Bool × Bool) : String :=
  let (raw, isNull, startNonNull) := t
  let st0 : DestState Int :=
    { kind := .ptr, valSlot := 0, ptrSlot := if startNonNull then .allocated 777 else .nullPtr }
  match convertNumberStore .long raw isNull st0 with
  | .error _ =>
    "\t{ " ++ c3Bytes raw ++ ", " ++ c3Bool isNull ++ ", " ++ c3Bool startNonNull ++ ", false, false, 0L },"
  | .ok st1 =>
    match st1.ptrSlot with
    | .nullPtr =>
      "\t{ " ++ c3Bytes raw ++ ", " ++ c3Bool isNull ++ ", " ++ c3Bool startNonNull ++ ", true, false, 0L },"
    | .allocated v =>
      "\t{ " ++ c3Bytes raw ++ ", " ++ c3Bool isNull ++ ", " ++ c3Bool startNonNull ++ ", true, true, " ++ c3Long v ++ " },"

private def emitPtrBoolVec (t : List UInt8 × Bool × Bool) : String :=
  let (raw, isNull, startNonNull) := t
  let st0 : DestState Bool :=
    { kind := .ptr, valSlot := false, ptrSlot := if startNonNull then .allocated true else .nullPtr }
  match convertBoolStore raw isNull st0 with
  | .error _ =>
    "\t{ " ++ c3Bytes raw ++ ", " ++ c3Bool isNull ++ ", " ++ c3Bool startNonNull ++ ", false, false, false },"
  | .ok st1 =>
    match st1.ptrSlot with
    | .nullPtr =>
      "\t{ " ++ c3Bytes raw ++ ", " ++ c3Bool isNull ++ ", " ++ c3Bool startNonNull ++ ", true, false, false },"
    | .allocated v =>
      "\t{ " ++ c3Bytes raw ++ ", " ++ c3Bool isNull ++ ", " ++ c3Bool startNonNull ++ ", true, true, " ++ c3Bool v ++ " },"

private def emitWidthBlock (w : IntWidth) (c3Ty structName constName fnSuffix : String)
    (cases : List (List UInt8 × Bool)) : List String :=
  [ ""
  , "struct " ++ structName
  , "{"
  , "\tString raw;"
  , "\tbool is_null;"
  , "\tbool ok;"
  , "\t" ++ c3Ty ++ " expected;"
  , "}"
  , ""
  , "const " ++ structName ++ "[*] " ++ constName ++ " = {"
  , String.intercalate "\n" (cases.map (emitWidthVec w))
  , "};"
  , ""
  , "fn void test_lean_othertext_convert_" ++ fnSuffix ++ "() @test"
  , "{"
  , "\t" ++ c3Ty ++ " sentinel = " ++ emitWidthLit w 99 ++ ";"
  , "\tforeach (idx, v : " ++ constName ++ ")"
  , "\t{"
  , "\t\t" ++ c3Ty ++ " out = sentinel;"
  , "\t\tif (v.ok)"
  , "\t\t{"
  , "\t\t\tif (catch err = convert_value(v.raw, v.is_null, &out))"
  , "\t\t\t{"
  , "\t\t\t\tassert(false, \"convert_value(" ++ c3Ty ++ ") vector %d failed: %s\", idx, err);"
  , "\t\t\t}"
  , "\t\t\tassert(out == v.expected, \"convert_value(" ++ c3Ty ++ ") vector %d mismatch\", idx);"
  , "\t\t}"
  , "\t\telse"
  , "\t\t{"
  , "\t\t\tif (catch convert_value(v.raw, v.is_null, &out))"
  , "\t\t\t{"
  , "\t\t\t\tassert(out == sentinel, \"convert_value(" ++ c3Ty ++ ") vector %d mutated output on error\", idx);"
  , "\t\t\t}"
  , "\t\t\telse"
  , "\t\t\t{"
  , "\t\t\t\tassert(false, \"convert_value(" ++ c3Ty ++ ") vector %d expected error\", idx);"
  , "\t\t\t}"
  , "\t\t}"
  , "\t}"
  , "}"
  ]

private def joinLines (lines : List String) : String :=
  String.intercalate "\n" lines

private def c3Source : String :=
  joinLines
    ([ "module sql;"
    , ""
    , "struct LeanOtherTextDecimalVec"
    , "{"
    , "\tString text;"
    , "\tbool expected;"
    , "}"
    , ""
    , "const LeanOtherTextDecimalVec[*] LEAN_OTHERTEXT_DECIMAL_VECS = {"
    , joinLines (decimalInputs.map emitDecimalVec)
    , "};"
    , ""
    , "fn void test_lean_othertext_is_decimal_integer() @test"
    , "{"
    , "\tforeach (idx, v : LEAN_OTHERTEXT_DECIMAL_VECS)"
    , "\t{"
    , "\t\tbool got = is_decimal_integer(v.text);"
    , "\t\tassert(got == v.expected, \"is_decimal_integer vector %d mismatch\", idx);"
    , "\t}"
    , "}"
    , ""
    , "struct LeanOtherTextSaturatingVec"
    , "{"
    , "\tString text;"
    , "\tbool ok;"
    , "\tlong expected;"
    , "}"
    , ""
    , "const LeanOtherTextSaturatingVec[*] LEAN_OTHERTEXT_SATURATING_VECS = {"
    , joinLines (saturatingInputs.map emitSaturatingVec)
    , "};"
    , ""
    , "fn void test_lean_othertext_to_long_saturating() @test"
    , "{"
    , "\tforeach (idx, v : LEAN_OTHERTEXT_SATURATING_VECS)"
    , "\t{"
    , "\t\tlong? got = to_long_saturating(v.text);"
    , "\t\tif (v.ok)"
    , "\t\t{"
    , "\t\t\tif (try val = got)"
    , "\t\t\t{"
    , "\t\t\t\tassert(val == v.expected, \"to_long_saturating vector %d value mismatch: got %d, expected %d\", idx, val, v.expected);"
    , "\t\t\t}"
    , "\t\t\telse"
    , "\t\t\t{"
    , "\t\t\t\tassert(false, \"to_long_saturating vector %d expected %d, got error\", idx, v.expected);"
    , "\t\t\t}"
    , "\t\t}"
    , "\t\telse"
    , "\t\t{"
    , "\t\t\tif (try val = got)"
    , "\t\t\t{"
    , "\t\t\t\tassert(false, \"to_long_saturating vector %d expected error, got %d\", idx, val);"
    , "\t\t\t}"
    , "\t\t}"
    , "\t}"
    , "}"
    , ""
    , "struct LeanOtherTextReadIntVec"
    , "{"
    , "\tString text;"
    , "\tsz start;"
    , "\tint min_digits;"
    , "\tint max_digits;"
    , "\tbool ok;"
    , "\tint expected;"
    , "\tsz expected_next;"
    , "}"
    , ""
    , "const LeanOtherTextReadIntVec[*] LEAN_OTHERTEXT_READ_INT_VECS = {"
    , joinLines (readIntCases.map emitReadIntVec)
    , "};"
    , ""
    , "fn void test_lean_othertext_read_int() @test"
    , "{"
    , "\tforeach (idx, v : LEAN_OTHERTEXT_READ_INT_VECS)"
    , "\t{"
    , "\t\tsz cursor = v.start;"
    , "\t\tint? got = read_int(v.text, &cursor, v.min_digits, v.max_digits);"
    , "\t\tif (v.ok)"
    , "\t\t{"
    , "\t\t\tif (try val = got)"
    , "\t\t\t{"
    , "\t\t\t\tassert(val == v.expected, \"read_int vector %d value mismatch: got %d, expected %d\", idx, val, v.expected);"
    , "\t\t\t\tassert(cursor == v.expected_next, \"read_int vector %d cursor mismatch: got %d, expected %d\", idx, cursor, v.expected_next);"
    , "\t\t\t}"
    , "\t\t\telse"
    , "\t\t\t{"
    , "\t\t\t\tassert(false, \"read_int vector %d expected %d, got error\", idx, v.expected);"
    , "\t\t\t}"
    , "\t\t}"
    , "\t\telse"
    , "\t\t{"
    , "\t\t\tif (try val = got)"
    , "\t\t\t{"
    , "\t\t\t\tassert(false, \"read_int vector %d expected error, got %d\", idx, val);"
    , "\t\t\t}"
    , "\t\t\tassert(cursor == v.start, \"read_int vector %d cursor mutated on error: got %d, expected %d\", idx, cursor, v.start);"
    , "\t\t}"
    , "\t}"
    , "}"
    , ""
    , "struct LeanOtherTextSkipBlanksVec"
    , "{"
    , "\tString text;"
    , "\tsz start;"
    , "\tsz expected;"
    , "}"
    , ""
    , "const LeanOtherTextSkipBlanksVec[*] LEAN_OTHERTEXT_SKIP_BLANKS_VECS = {"
    , joinLines (skipBlanksCases.map emitSkipBlanksVec)
    , "};"
    , ""
    , "fn void test_lean_othertext_skip_blanks() @test"
    , "{"
    , "\tforeach (idx, v : LEAN_OTHERTEXT_SKIP_BLANKS_VECS)"
    , "\t{"
    , "\t\tsz got = skip_blanks{String}(v.text, v.start);"
    , "\t\tassert(got == v.expected, \"skip_blanks vector %d mismatch: got %d, expected %d\", idx, got, v.expected);"
    , "\t}"
    , "}"
    , ""
    , "struct LeanOtherTextConvertBoolVec"
    , "{"
    , "\tString raw;"
    , "\tbool is_null;"
    , "\tbool expected;"
    , "}"
    , ""
    , "const LeanOtherTextConvertBoolVec[*] LEAN_OTHERTEXT_CONVERT_BOOL_VECS = {"
    , joinLines (convertBoolCases.map emitConvertBoolVec)
    , "};"
    , ""
    , "fn void test_lean_othertext_convert_bool() @test"
    , "{"
    , "\tforeach (idx, v : LEAN_OTHERTEXT_CONVERT_BOOL_VECS)"
    , "\t{"
    , "\t\tbool out = !v.expected;"
    , "\t\tif (catch err = convert_value(v.raw, v.is_null, &out))"
    , "\t\t{"
    , "\t\t\tassert(false, \"convert_value(bool) vector %d failed: %s\", idx, err);"
    , "\t\t}"
    , "\t\tassert(out == v.expected, \"convert_value(bool) vector %d mismatch\", idx);"
    , "\t}"
    , "}"
    , ""
    , "struct LeanOtherTextConvertLongVec"
    , "{"
    , "\tString raw;"
    , "\tbool is_null;"
    , "\tbool ok;"
    , "\tlong expected;"
    , "}"
    , ""
    , "const LeanOtherTextConvertLongVec[*] LEAN_OTHERTEXT_CONVERT_LONG_VECS = {"
    , joinLines (convertLongCases.map emitConvertLongVec)
    , "};"
    , ""
    , "fn void test_lean_othertext_convert_long() @test"
    , "{"
    , "\tforeach (idx, v : LEAN_OTHERTEXT_CONVERT_LONG_VECS)"
    , "\t{"
    , "\t\tlong out = -1;"
    , "\t\tif (v.ok)"
    , "\t\t{"
    , "\t\t\tif (catch err = convert_value(v.raw, v.is_null, &out))"
    , "\t\t\t{"
    , "\t\t\t\tassert(false, \"convert_value(long) vector %d expected %d, got %s\", idx, v.expected, err);"
    , "\t\t\t}"
    , "\t\t\tassert(out == v.expected, \"convert_value(long) vector %d mismatch: got %d, expected %d\", idx, out, v.expected);"
    , "\t\t}"
    , "\t\telse"
    , "\t\t{"
    , "\t\t\tif (catch convert_value(v.raw, v.is_null, &out))"
    , "\t\t\t{"
    , "\t\t\t\tassert(out == -1, \"convert_value(long) vector %d mutated output on error\", idx);"
    , "\t\t\t}"
    , "\t\t\telse"
    , "\t\t\t{"
    , "\t\t\t\tassert(false, \"convert_value(long) vector %d expected error, got %d\", idx, out);"
    , "\t\t\t}"
    , "\t\t}"
    , "\t}"
    , "}"
    ] ++
    emitWidthBlock .char "char" "LeanOtherTextCharVec" "LEAN_OTHERTEXT_CHAR_VECS" "char" charCases ++
    emitWidthBlock .ichar "ichar" "LeanOtherTextIcharVec" "LEAN_OTHERTEXT_ICHAR_VECS" "ichar" icharCases ++
    emitWidthBlock .short "short" "LeanOtherTextShortVec" "LEAN_OTHERTEXT_SHORT_VECS" "short" shortCases ++
    emitWidthBlock .ushort "ushort" "LeanOtherTextUshortVec" "LEAN_OTHERTEXT_USHORT_VECS" "ushort" ushortCases ++
    emitWidthBlock .int "int" "LeanOtherTextIntVec" "LEAN_OTHERTEXT_INT_VECS" "int" intCases ++
    emitWidthBlock .uint "uint" "LeanOtherTextUintVec" "LEAN_OTHERTEXT_UINT_VECS" "uint" uintCases ++
    emitWidthBlock .ulong "ulong" "LeanOtherTextUlongVec" "LEAN_OTHERTEXT_ULONG_VECS" "ulong" ulongCases ++
    emitWidthBlock .int128 "int128" "LeanOtherTextInt128Vec" "LEAN_OTHERTEXT_INT128_VECS" "int128" int128Cases ++
    emitWidthBlock .uint128 "uint128" "LeanOtherTextUint128Vec" "LEAN_OTHERTEXT_UINT128_VECS" "uint128" uint128Cases ++
    [ ""
    , "struct LeanOtherTextPtrLongVec"
    , "{"
    , "\tString raw;"
    , "\tbool is_null;"
    , "\tbool start_non_null;"
    , "\tbool ok;"
    , "\tbool expect_non_null;"
    , "\tlong expected;"
    , "}"
    , ""
    , "const LeanOtherTextPtrLongVec[*] LEAN_OTHERTEXT_PTR_LONG_VECS = {"
    , joinLines (ptrLongCases.map emitPtrLongVec)
    , "};"
    , ""
    , "fn void test_lean_othertext_convert_ptr_long() @test"
    , "{"
    , "\tforeach (idx, v : LEAN_OTHERTEXT_PTR_LONG_VECS)"
    , "\t{"
    , "\t\tlong* ptr = null;"
    , "\t\tlong* initial_slot = null;"
    , "\t\tlong pre_val = 777L;"
    , "\t\tif (v.start_non_null)"
    , "\t\t{"
    , "\t\t\tptr = mem::new(long, pre_val);"
    , "\t\t\tinitial_slot = ptr;"
    , "\t\t}"
    , "\t\tdefer"
    , "\t\t{"
    , "\t\t\tif (ptr != null)"
    , "\t\t\t{"
    , "\t\t\t\tmem::free(ptr);"
    , "\t\t\t}"
    , "\t\t\telse if (initial_slot != null)"
    , "\t\t\t{"
    , "\t\t\t\tmem::free(initial_slot);"
    , "\t\t\t}"
    , "\t\t}"
    , "\t\tif (v.ok)"
    , "\t\t{"
    , "\t\t\tif (catch err = convert_value(v.raw, v.is_null, &ptr))"
    , "\t\t\t{"
    , "\t\t\t\tassert(false, \"convert_value(long*) vector %d failed: %s\", idx, err);"
    , "\t\t\t}"
    , "\t\t\tif (v.expect_non_null)"
    , "\t\t\t{"
    , "\t\t\t\tassert(ptr != null, \"convert_value(long*) vector %d expected non-null\", idx);"
    , "\t\t\t\tassert(*ptr == v.expected, \"convert_value(long*) vector %d value mismatch\", idx);"
    , "\t\t\t}"
    , "\t\t\telse"
    , "\t\t\t{"
    , "\t\t\t\tassert(ptr == null, \"convert_value(long*) vector %d expected null\", idx);"
    , "\t\t\t}"
    , "\t\t}"
    , "\t\telse"
    , "\t\t{"
    , "\t\t\tif (catch err = convert_value(v.raw, v.is_null, &ptr))"
    , "\t\t\t{"
    , "\t\t\t\tassert(err == PARSE_ERROR, \"convert_value(long*) vector %d expected PARSE_ERROR\", idx);"
    , "\t\t\t\tassert(ptr == initial_slot, \"convert_value(long*) vector %d mutated pointer on error\", idx);"
    , "\t\t\t\tif (ptr != null)"
    , "\t\t\t\t{"
    , "\t\t\t\t\tassert(*ptr == pre_val, \"convert_value(long*) vector %d mutated pointee on error\", idx);"
    , "\t\t\t\t}"
    , "\t\t\t}"
    , "\t\t\telse"
    , "\t\t\t{"
    , "\t\t\t\tassert(false, \"convert_value(long*) vector %d expected error\", idx);"
    , "\t\t\t}"
    , "\t\t}"
    , "\t}"
    , "}"
    , ""
    , "struct LeanOtherTextPtrBoolVec"
    , "{"
    , "\tString raw;"
    , "\tbool is_null;"
    , "\tbool start_non_null;"
    , "\tbool ok;"
    , "\tbool expect_non_null;"
    , "\tbool expected;"
    , "}"
    , ""
    , "const LeanOtherTextPtrBoolVec[*] LEAN_OTHERTEXT_PTR_BOOL_VECS = {"
    , joinLines (ptrBoolCases.map emitPtrBoolVec)
    , "};"
    , ""
    , "fn void test_lean_othertext_convert_ptr_bool() @test"
    , "{"
    , "\tforeach (idx, v : LEAN_OTHERTEXT_PTR_BOOL_VECS)"
    , "\t{"
    , "\t\tbool* ptr = null;"
    , "\t\tbool* initial_slot = null;"
    , "\t\tif (v.start_non_null)"
    , "\t\t{"
    , "\t\t\tptr = mem::new(bool, true);"
    , "\t\t\tinitial_slot = ptr;"
    , "\t\t}"
    , "\t\tdefer"
    , "\t\t{"
    , "\t\t\tif (ptr != null)"
    , "\t\t\t{"
    , "\t\t\t\tmem::free(ptr);"
    , "\t\t\t}"
    , "\t\t\telse if (initial_slot != null)"
    , "\t\t\t{"
    , "\t\t\t\tmem::free(initial_slot);"
    , "\t\t\t}"
    , "\t\t}"
    , "\t\tif (catch err = convert_value(v.raw, v.is_null, &ptr))"
    , "\t\t{"
    , "\t\t\tassert(false, \"convert_value(bool*) vector %d failed: %s\", idx, err);"
    , "\t\t}"
    , "\t\tif (v.expect_non_null)"
    , "\t\t{"
    , "\t\t\tassert(ptr != null, \"convert_value(bool*) vector %d expected non-null\", idx);"
    , "\t\t\tassert(*ptr == v.expected, \"convert_value(bool*) vector %d value mismatch\", idx);"
    , "\t\t}"
    , "\t\telse"
    , "\t\t{"
    , "\t\t\tassert(ptr == null, \"convert_value(bool*) vector %d expected null\", idx);"
    , "\t\t}"
    , "\t}"
    , "}"
    , ""
    , "struct LeanOtherTextUnsupported"
    , "{"
    , "\tint marker;"
    , "}"
    , ""
    , "fn void test_lean_othertext_type_mismatch_and_unsupported() @test"
    , "{"
    , "\tint int_dest = 123;"
    , "\tif (catch err = store{long}(mem, 7L, false, &int_dest))"
    , "\t{"
    , "\t\tassert(err == TYPE_MISMATCH, \"store type mismatch non-null\");"
    , "\t}"
    , "\telse"
    , "\t{"
    , "\t\tassert(false, \"store expected TYPE_MISMATCH\");"
    , "\t}"
    , "\tassert(int_dest == 123, \"store mutated dest on TYPE_MISMATCH\");"
    , ""
    , "\tif (catch err = convert_number{int}(mem, \"\", true, &int_dest))"
    , "\t{"
    , "\t\tassert(false, \"sanity convert_number null\");"
    , "\t}"
    , "\tassert(int_dest == 0, \"sanity convert_number null zeroed\");"
    , ""
    , "\tlong long_dest = 456L;"
    , "\tif (catch err = convert_number{int}(mem, \"\", true, &long_dest))"
    , "\t{"
    , "\t\tassert(err == TYPE_MISMATCH, \"convert_number null TYPE_MISMATCH\");"
    , "\t}"
    , "\telse"
    , "\t{"
    , "\t\tassert(false, \"convert_number expected TYPE_MISMATCH on long dest\");"
    , "\t}"
    , "\tassert(long_dest == 456L, \"convert_number mutated dest on TYPE_MISMATCH\");"
    , ""
    , "\tLeanOtherTextUnsupported unsupp = { .marker = 99 };"
    , "\tif (catch err = convert_value(\"123\", false, &unsupp))"
    , "\t{"
    , "\t\tassert(err == UNSUPPORTED_SCAN_TYPE, \"convert_value expected UNSUPPORTED_SCAN_TYPE\");"
    , "\t}"
    , "\telse"
    , "\t{"
    , "\t\tassert(false, \"convert_value expected UNSUPPORTED_SCAN_TYPE\");"
    , "\t}"
    , "\tassert(unsupp.marker == 99, \"convert_value mutated unsupported value\");"
    , ""
    , "\tLeanOtherTextUnsupported* unsupp_ptr = null;"
    , "\tif (catch err = convert_value(\"\", true, &unsupp_ptr))"
    , "\t{"
    , "\t\tassert(err == UNSUPPORTED_SCAN_TYPE, \"convert_value expected UNSUPPORTED_SCAN_TYPE for ptr\");"
    , "\t}"
    , "\telse"
    , "\t{"
    , "\t\tassert(false, \"convert_value expected UNSUPPORTED_SCAN_TYPE for ptr\");"
    , "\t}"
    , "\tassert(unsupp_ptr == null, \"convert_value mutated unsupported ptr\");"
    , "}"
    ])

def totalVectorCount : Nat :=
  decimalInputs.length +
  saturatingInputs.length +
  readIntCases.length +
  skipBlanksCases.length +
  convertBoolCases.length +
  convertLongCases.length +
  charCases.length +
  icharCases.length +
  shortCases.length +
  ushortCases.length +
  intCases.length +
  uintCases.length +
  ulongCases.length +
  int128Cases.length +
  uint128Cases.length +
  ptrLongCases.length +
  ptrBoolCases.length +
  4

def generated : List (String × String) :=
  [("lean_othertext_conformance_test.c3", c3Source)]

end SqlSpec.OtherText
