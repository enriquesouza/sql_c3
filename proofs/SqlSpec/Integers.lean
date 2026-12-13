import SqlSpec.Emit

namespace SqlSpec.Integers

open SqlSpec.Emit

/-!
  Formal model, declarative specification, safety/correctness proofs, and
  conformance vector generator for `src/sql/text.c3`:
  - `read_int`
  - `is_decimal_integer`
  - `to_long_saturating`
-/

-- ============================================================================
-- 1. Constants & Byte Predicates
-- ============================================================================

def INT_MIN : Int := -2147483648
def INT_MAX : Int := 2147483647
def LONG_MIN : Int := -9223372036854775808
def LONG_MAX : Int := 9223372036854775807

def PLUS_BYTE : UInt8 := 43
def MINUS_BYTE : UInt8 := 45
def ZERO_BYTE : UInt8 := 48
def NINE_BYTE : UInt8 := 57

def isDigit (b : UInt8) : Bool :=
  48 ≤ b.toNat && b.toNat ≤ 57

def digitNat (b : UInt8) : Nat :=
  b.toNat - 48

-- ============================================================================
-- 2. Executable Models (byte-for-byte mirror of src/sql/text.c3 + stdlib)
-- ============================================================================

def countLeadingDigits : List UInt8 → Nat → Nat
  | [], _ => 0
  | _, 0 => 0
  | b :: bs, k + 1 => if isDigit b then countLeadingDigits bs k + 1 else 0

def parseNatWithCap : List UInt8 → Nat → Nat → Option Nat
  | [], _, acc => some acc
  | b :: bs, cap, acc =>
    if isDigit b then
      let next := acc * 10 + digitNat b
      if next ≤ cap then parseNatWithCap bs cap next else none
    else
      none

def readIntModel (s : List UInt8) (start : Nat) (minDigits maxDigits : Int) : Option (Int × Nat) :=
  let count : Nat :=
    if start < s.length && maxDigits > 0 then
      let avail := min (s.length - start) maxDigits.toNat
      countLeadingDigits (s.drop start) avail
    else
      0
  if (count : Int) < minDigits then
    none
  else if count == 0 then
    some (0, start)
  else
    let digits := (s.drop start).take count
    match parseNatWithCap digits INT_MAX.toNat 0 with
    | some v => some ((v : Int), start + count)
    | none => none

def readIntSigned (s : List UInt8) (start minDigits maxDigits : Int) : Option (Int × Int) :=
  if start < 0 then
    none
  else
    match readIntModel s start.toNat minDigits maxDigits with
    | some (v, nxt) => some (v, (nxt : Int))
    | none => none

def readIntExec (s : List UInt8) (start minDigits maxDigits : Int) : Bool × Int × Int :=
  match readIntSigned s start minDigits maxDigits with
  | some (v, nxt) => (true, v, nxt)
  | none => (false, 0, start)

def allDigits : List UInt8 → Bool
  | [] => true
  | b :: bs => isDigit b && allDigits bs

def isDecimalIntegerModel (bs : List UInt8) : Bool :=
  match bs with
  | [] => false
  | b :: rest =>
    if b == MINUS_BYTE || b == PLUS_BYTE then
      match rest with
      | [] => false
      | _ => allDigits rest
    else
      allDigits (b :: rest)

def parseLongPrefix : List UInt8 → Bool → Int → Option Int
  | [], _, acc => some acc
  | b :: rest, negative, acc =>
    if isDigit b then
      let d : Int := (digitNat b : Int)
      let next : Int := if negative then acc * 10 - d else acc * 10 + d
      if LONG_MIN ≤ next && next ≤ LONG_MAX then
        parseLongPrefix rest negative next
      else
        none
    else
      none

def toLongSaturatingModel (bs : List UInt8) : Option Int :=
  match bs with
  | [] => none
  | b :: rest =>
    let negative := b == MINUS_BYTE
    let hasSign := b == MINUS_BYTE || b == PLUS_BYTE
    let digits := if hasSign then rest else bs
    if hasSign && digits.isEmpty then
      none
    else
      let digitCount := countLeadingDigits digits digits.length
      if digitCount == 0 then
        none
      else
        let scanned := digits.take digitCount
        match parseLongPrefix scanned negative 0 with
        | some v => some v
        | none => some (if negative then LONG_MIN else LONG_MAX)

-- ============================================================================
-- 3. Declarative Specifications (independent of model loops)
-- ============================================================================

def isDigitSpec (b : UInt8) : Prop :=
  48 ≤ b.toNat ∧ b.toNat ≤ 57

def validDigits (ds : List UInt8) : Prop :=
  ds ≠ [] ∧ ∀ b ∈ ds, isDigitSpec b

def evalDigits : List UInt8 → Nat
  | [] => 0
  | b :: bs => digitNat b * 10 ^ bs.length + evalDigits bs

def isDecimalIntegerSpec (bs : List UInt8) : Prop :=
  validDigits bs ∨ (∃ ds, validDigits ds ∧ (bs = PLUS_BYTE :: ds ∨ bs = MINUS_BYTE :: ds))

def evalDecimalSigned : List UInt8 → Int
  | b :: rest =>
    if b == MINUS_BYTE then -(evalDigits rest : Int)
    else if b == PLUS_BYTE then (evalDigits rest : Int)
    else (evalDigits (b :: rest) : Int)
  | [] => 0

def isCanonicalDecimal (bs : List UInt8) : Prop :=
  isDecimalIntegerSpec bs ∧
  bs.head? ≠ some PLUS_BYTE ∧
  (bs = [ZERO_BYTE] ∨
    (∃ d rest, bs = d :: rest ∧ isDigitSpec d ∧ d ≠ ZERO_BYTE) ∨
    (∃ d rest, bs = MINUS_BYTE :: d :: rest ∧ isDigitSpec d ∧ d ≠ ZERO_BYTE))

def digitCap (maxDigits : Int) : Nat :=
  if maxDigits > 0 then maxDigits.toNat else 0

def isMaximalBoundedDigitRun (tail : List UInt8) (maxDigits : Int) (k : Nat) : Prop :=
  k ≤ digitCap maxDigits ∧
  k ≤ tail.length ∧
  (∀ b ∈ tail.take k, isDigitSpec b) ∧
  (k = digitCap maxDigits ∨ k = tail.length ∨ ∃ b, tail[k]? = some b ∧ ¬ isDigitSpec b)

def readIntSpec (s : List UInt8) (start : Nat) (minDigits maxDigits : Int) : Option (Int × Nat) → Prop
  | some (v, nextIdx) =>
    ∃ k : Nat,
      isMaximalBoundedDigitRun (s.drop start) maxDigits k ∧
      (k : Int) ≥ minDigits ∧
      nextIdx = start + k ∧
      v = (evalDigits ((s.drop start).take k) : Int) ∧
      0 ≤ v ∧ v ≤ INT_MAX
  | none =>
    ∀ k : Nat, isMaximalBoundedDigitRun (s.drop start) maxDigits k →
      (k : Int) < minDigits ∨ (evalDigits ((s.drop start).take k) : Int) > INT_MAX

def isMaximalDigitPrefix (bs ds rest : List UInt8) : Prop :=
  ds ≠ [] ∧
  (∀ b ∈ ds, isDigitSpec b) ∧
  bs = ds ++ rest ∧
  (∀ c, rest.head? = some c → ¬ isDigitSpec c)

def isScannedLongPrefix (bs : List UInt8) (sign : Int) (ds : List UInt8) : Prop :=
  ∃ rest,
    (sign = 1 ∧ isMaximalDigitPrefix bs ds rest) ∨
    (sign = 1 ∧ ∃ r, bs = PLUS_BYTE :: r ∧ isMaximalDigitPrefix r ds rest) ∨
    (sign = -1 ∧ ∃ r, bs = MINUS_BYTE :: r ∧ isMaximalDigitPrefix r ds rest)

def clampLong (x : Int) : Int :=
  if x < LONG_MIN then LONG_MIN else if x > LONG_MAX then LONG_MAX else x

def toLongSaturatingSpec (bs : List UInt8) : Option Int → Prop
  | some v => ∃ sign ds, isScannedLongPrefix bs sign ds ∧ v = clampLong (sign * (evalDigits ds : Int))
  | none => ¬ ∃ sign ds, isScannedLongPrefix bs sign ds

-- ============================================================================
-- 4. Foundational Arithmetic & Positional Evaluation Theorems
-- ============================================================================

theorem isDigit_iff (b : UInt8) : isDigit b = true ↔ isDigitSpec b := by
  simp [isDigit, isDigitSpec]

theorem isDigit_false_iff (b : UInt8) : isDigit b = false ↔ ¬ isDigitSpec b := by
  simp [isDigit, isDigitSpec]

theorem not_isDigitSpec_plus : ¬ isDigitSpec PLUS_BYTE := by
  simp [isDigitSpec, PLUS_BYTE]

theorem not_isDigitSpec_minus : ¬ isDigitSpec MINUS_BYTE := by
  simp [isDigitSpec, MINUS_BYTE]

theorem digitNat_le_nine {b : UInt8} (hb : isDigitSpec b) : digitNat b ≤ 9 := by
  simp only [isDigitSpec] at hb
  simp only [digitNat]
  omega

theorem digitNat_eq_iff {a b : UInt8} (ha : isDigitSpec a) (hb : isDigitSpec b) :
    digitNat a = digitNat b ↔ a = b := by
  constructor
  · intro h
    simp only [digitNat] at h
    simp only [isDigitSpec] at ha hb
    have hto : a.toNat = b.toNat := by omega
    exact UInt8.eq_of_toBitVec_eq (BitVec.eq_of_toNat_eq hto)
  · intro h
    subst h
    rfl

theorem evalDigits_append (a b : List UInt8) :
    evalDigits (a ++ b) = evalDigits a * 10 ^ b.length + evalDigits b := by
  induction a with
  | nil => simp [evalDigits]
  | cons x xs ih =>
    simp only [List.cons_append, evalDigits, List.length_append, ih]
    rw [Nat.pow_add, Nat.add_mul, Nat.mul_assoc]
    omega

theorem evalDigits_bound (ds : List UInt8) (h : ∀ b ∈ ds, isDigitSpec b) :
    evalDigits ds < 10 ^ ds.length := by
  induction ds with
  | nil => simp [evalDigits]
  | cons d rest ih =>
    have hd : isDigitSpec d := h d (by simp)
    have hrest : ∀ b ∈ rest, isDigitSpec b := fun b hb => h b (by simp [hb])
    have hd9 : digitNat d ≤ 9 := digitNat_le_nine hd
    have hih : evalDigits rest < 10 ^ rest.length := ih hrest
    simp only [evalDigits, List.length_cons, Nat.pow_succ]
    have h1 : digitNat d * 10 ^ rest.length ≤ 9 * 10 ^ rest.length :=
      Nat.mul_le_mul_right (10 ^ rest.length) hd9
    omega

theorem evalDigits_pos_of_nonzero_head {d : UInt8} {rest : List UInt8}
    (hd : isDigitSpec d) (hne : d ≠ ZERO_BYTE) :
    10 ^ rest.length ≤ evalDigits (d :: rest) := by
  have hd_pos : 1 ≤ digitNat d := by
    simp only [isDigitSpec] at hd
    simp only [digitNat]
    have hne48 : d.toNat ≠ 48 := by
      intro heq
      apply hne
      exact UInt8.eq_of_toBitVec_eq (BitVec.eq_of_toNat_eq heq)
    omega
  simp only [evalDigits]
  have hmul : 1 * 10 ^ rest.length ≤ digitNat d * 10 ^ rest.length :=
    Nat.mul_le_mul_right (10 ^ rest.length) hd_pos
  omega

theorem evalDigits_injective_same_len (a b : List UInt8)
    (hlen : a.length = b.length)
    (ha : ∀ x ∈ a, isDigitSpec x) (hb : ∀ x ∈ b, isDigitSpec x)
    (heq : evalDigits a = evalDigits b) : a = b := by
  induction a generalizing b with
  | nil =>
    cases b with
    | nil => rfl
    | cons _ _ => simp at hlen
  | cons x xs ih =>
    cases b with
    | nil => simp at hlen
    | cons y ys =>
      simp only [List.length_cons] at hlen
      have hlen' : xs.length = ys.length := by omega
      have hx : isDigitSpec x := ha x (by simp)
      have hy : isDigitSpec y := hb y (by simp)
      have hxs : ∀ z ∈ xs, isDigitSpec z := fun z hz => ha z (by simp [hz])
      have hys : ∀ z ∈ ys, isDigitSpec z := fun z hz => hb z (by simp [hz])
      have hb1 : evalDigits xs < 10 ^ ys.length := by
        rw [← hlen']
        exact evalDigits_bound xs hxs
      have hb2 : evalDigits ys < 10 ^ ys.length := evalDigits_bound ys hys
      simp only [evalDigits, hlen'] at heq
      have hdig : digitNat x = digitNat y := by
        rcases Nat.lt_trichotomy (digitNat x) (digitNat y) with hlt | heqd | hgt
        · have hle : digitNat x + 1 ≤ digitNat y := hlt
          have h1 : (digitNat x + 1) * 10 ^ ys.length ≤ digitNat y * 10 ^ ys.length :=
            Nat.mul_le_mul_right _ hle
          rw [Nat.add_mul, Nat.one_mul] at h1
          omega
        · exact heqd
        · have hle : digitNat y + 1 ≤ digitNat x := hgt
          have h1 : (digitNat y + 1) * 10 ^ ys.length ≤ digitNat x * 10 ^ ys.length :=
            Nat.mul_le_mul_right _ hle
          rw [Nat.add_mul, Nat.one_mul] at h1
          omega
      have hxy : x = y := (digitNat_eq_iff hx hy).mp hdig
      have hrest : evalDigits xs = evalDigits ys := by
        rw [hdig] at heq
        omega
      have htail : xs = ys := ih ys hlen' hxs hys hrest
      rw [hxy, htail]

theorem evalDigits_injective_no_leading_zero (a b : List UInt8)
    (ha : ∀ x ∈ a, isDigitSpec x) (hb : ∀ x ∈ b, isDigitSpec x)
    (hza : a = [ZERO_BYTE] ∨ ∃ d r, a = d :: r ∧ d ≠ ZERO_BYTE)
    (hzb : b = [ZERO_BYTE] ∨ ∃ d r, b = d :: r ∧ d ≠ ZERO_BYTE)
    (heq : evalDigits a = evalDigits b) : a = b := by
  rcases hza with rfl | ⟨da, ra, rfl, hda⟩
  · rcases hzb with rfl | ⟨db, rb, rfl, hdb⟩
    · rfl
    · have h0 : evalDigits [ZERO_BYTE] = 0 := by decide
      have hdb_spec : isDigitSpec db := hb db (by simp)
      have hpos : 10 ^ rb.length ≤ evalDigits (db :: rb) := evalDigits_pos_of_nonzero_head hdb_spec hdb
      have hp : 1 ≤ 10 ^ rb.length := Nat.one_le_pow _ _ (by omega)
      omega
  · rcases hzb with rfl | ⟨db, rb, rfl, hdb⟩
    · have h0 : evalDigits [ZERO_BYTE] = 0 := by decide
      have hda_spec : isDigitSpec da := ha da (by simp)
      have hpos : 10 ^ ra.length ≤ evalDigits (da :: ra) := evalDigits_pos_of_nonzero_head hda_spec hda
      have hp : 1 ≤ 10 ^ ra.length := Nat.one_le_pow _ _ (by omega)
      omega
    · have hda_spec : isDigitSpec da := ha da (by simp)
      have hdb_spec : isDigitSpec db := hb db (by simp)
      have hlen : (da :: ra).length = (db :: rb).length := by
        rcases Nat.lt_trichotomy ra.length rb.length with hlt | heql | hgt
        · have hbound : evalDigits (da :: ra) < 10 ^ (ra.length + 1) := by
            simpa [List.length_cons] using evalDigits_bound (da :: ra) ha
          have hpow : 10 ^ (ra.length + 1) ≤ 10 ^ rb.length :=
            Nat.pow_le_pow_right (by omega) (by omega)
          have hlow : 10 ^ rb.length ≤ evalDigits (db :: rb) :=
            evalDigits_pos_of_nonzero_head hdb_spec hdb
          omega
        · simp [heql]
        · have hbound : evalDigits (db :: rb) < 10 ^ (rb.length + 1) := by
            simpa [List.length_cons] using evalDigits_bound (db :: rb) hb
          have hpow : 10 ^ (rb.length + 1) ≤ 10 ^ ra.length :=
            Nat.pow_le_pow_right (by omega) (by omega)
          have hlow : 10 ^ ra.length ≤ evalDigits (da :: ra) :=
            evalDigits_pos_of_nonzero_head hda_spec hda
          omega
      exact evalDigits_injective_same_len _ _ hlen ha hb heq

-- ============================================================================
-- 5. Theorems for `is_decimal_integer`
-- ============================================================================

theorem allDigits_iff (bs : List UInt8) :
    allDigits bs = true ↔ ∀ b ∈ bs, isDigitSpec b := by
  induction bs with
  | nil => simp [allDigits]
  | cons b rest ih =>
    simp only [allDigits, Bool.and_eq_true, isDigit_iff, ih]
    constructor
    · rintro ⟨hb, hrest⟩ x hx
      rcases List.mem_cons.mp hx with rfl | hmem
      · exact hb
      · exact hrest x hmem
    · intro h
      exact ⟨h b (by simp), fun x hx => h x (by simp [hx])⟩

theorem isDecimalInteger_sound_complete (bs : List UInt8) :
    isDecimalIntegerModel bs = true ↔ isDecimalIntegerSpec bs := by
  cases bs with
  | nil =>
    simp only [isDecimalIntegerModel, isDecimalIntegerSpec, validDigits, ne_eq, not_true_eq_false,
      false_and, reduceCtorEq, or_self, and_false, exists_false, Bool.false_eq_true]
  | cons b rest =>
    by_cases hsign : b = MINUS_BYTE ∨ b = PLUS_BYTE
    · have hcond : (b == MINUS_BYTE || b == PLUS_BYTE) = true := by
        rcases hsign with rfl | rfl <;> decide
      simp only [isDecimalIntegerModel, hcond, ite_true]
      cases rest with
      | nil =>
        simp only [isDecimalIntegerSpec, validDigits]
        constructor
        · intro h
          simp at h
        · intro h
          rcases h with ⟨_, hforall⟩ | ⟨ds, hds, hcases⟩
          · have hb : isDigitSpec b := hforall b (by simp)
            rcases hsign with rfl | rfl
            · exact absurd hb not_isDigitSpec_minus
            · exact absurd hb not_isDigitSpec_plus
          · rcases hcases with heq | heq <;>
            · injection heq with _ htail
              exact absurd htail.symm hds.1
      | cons c cs =>
        rw [allDigits_iff]
        constructor
        · intro hall
          right
          refine ⟨c :: cs, ⟨by simp, hall⟩, ?_⟩
          rcases hsign with rfl | rfl
          · right; rfl
          · left; rfl
        · intro hspec
          rcases hspec with ⟨_, hforall⟩ | ⟨ds, hds, hcases⟩
          · have hb : isDigitSpec b := hforall b (by simp)
            rcases hsign with rfl | rfl
            · exact absurd hb not_isDigitSpec_minus
            · exact absurd hb not_isDigitSpec_plus
          · rcases hcases with heq | heq <;>
            · injection heq with _ htail
              intro x hx
              rw [htail] at hx
              exact hds.2 x hx
    · have hnb1 : b ≠ MINUS_BYTE := fun h => hsign (Or.inl h)
      have hnb2 : b ≠ PLUS_BYTE := fun h => hsign (Or.inr h)
      have hcond : (b == MINUS_BYTE || b == PLUS_BYTE) = false := by
        simp [beq_false_of_ne hnb1, beq_false_of_ne hnb2]
      simp only [isDecimalIntegerModel, hcond, Bool.false_eq_true, ite_false]
      rw [allDigits_iff]
      constructor
      · intro hall
        left
        exact ⟨by simp, hall⟩
      · intro hspec
        rcases hspec with ⟨_, hforall⟩ | ⟨ds, _, hcases⟩
        · exact hforall
        · rcases hcases with heq | heq <;>
          · injection heq with hhead _
            rw [hhead] at hnb1 hnb2
            first | exact absurd rfl hnb2 | exact absurd rfl hnb1

theorem isDecimalInteger_signed_iff (b : UInt8) (ds : List UInt8)
    (hs : b = PLUS_BYTE ∨ b = MINUS_BYTE) :
    isDecimalIntegerModel (b :: ds) = true ↔ ds ≠ [] ∧ ∀ c ∈ ds, isDigitSpec c := by
  rw [isDecimalInteger_sound_complete]
  constructor
  · intro h
    rcases h with ⟨_, hdig⟩ | ⟨ds', hval, hcases⟩
    · have hb := hdig b (by simp)
      rcases hs with rfl | rfl
      · exact absurd hb not_isDigitSpec_plus
      · exact absurd hb not_isDigitSpec_minus
    · rcases hcases with heq | heq <;>
      · injection heq with _ htail
        rw [htail]
        exact hval
  · intro hval
    right
    refine ⟨ds, hval, ?_⟩
    rcases hs with rfl | rfl
    · left; rfl
    · right; rfl

theorem isDecimalInteger_evalSigned_valid (bs : List UInt8)
    (h : isDecimalIntegerModel bs = true) :
    bs ≠ [] ∧
    (bs.head? = some MINUS_BYTE → evalDecimalSigned bs ≤ 0) ∧
    (bs.head? ≠ some MINUS_BYTE → 0 ≤ evalDecimalSigned bs) ∧
    (bs.head? = some PLUS_BYTE ∨ bs.head? = some MINUS_BYTE → 2 ≤ bs.length) := by
  have hspec := (isDecimalInteger_sound_complete bs).mp h
  rcases hspec with ⟨hne, hdig⟩ | ⟨ds, ⟨hdne, hddig⟩, hcases⟩
  · cases bs with
    | nil => exact absurd rfl hne
    | cons b rest =>
      have hb := hdig b (by simp)
      have hnbm : b ≠ MINUS_BYTE := fun heq => by subst heq; exact not_isDigitSpec_minus hb
      have hnbp : b ≠ PLUS_BYTE := fun heq => by subst heq; exact not_isDigitSpec_plus hb
      refine ⟨by simp, ?_, ?_, ?_⟩
      · intro hhead
        simp only [List.head?_cons, Option.some.injEq] at hhead
        exact absurd hhead hnbm
      · intro _
        simp [evalDecimalSigned, beq_false_of_ne hnbm, beq_false_of_ne hnbp]
      · intro hsign
        simp only [List.head?_cons, Option.some.injEq] at hsign
        rcases hsign with heq | heq
        · exact absurd heq hnbp
        · exact absurd heq hnbm
  · rcases hcases with rfl | rfl
    · cases ds with
      | nil => exact absurd rfl hdne
      | cons d rest =>
        have hpm : PLUS_BYTE ≠ MINUS_BYTE := by decide
        refine ⟨by simp, ?_, ?_, ?_⟩
        · intro hhead
          simp only [List.head?_cons, Option.some.injEq] at hhead
          exact absurd hhead hpm
        · intro _
          simp [evalDecimalSigned, PLUS_BYTE, MINUS_BYTE]
        · intro _; simp
    · cases ds with
      | nil => exact absurd rfl hdne
      | cons d rest =>
        refine ⟨by simp, ?_, ?_, ?_⟩
        · intro _
          simp [evalDecimalSigned, MINUS_BYTE]
        · intro hne_m
          simp at hne_m
        · intro _; simp

theorem isDecimalInteger_rejects_whitespace (bs : List UInt8) (w : UInt8)
    (hw : w = 32 ∨ w = 9 ∨ w = 10 ∨ w = 11 ∨ w = 12 ∨ w = 13)
    (hmem : w ∈ bs) :
    isDecimalIntegerModel bs = false := by
  have hnd : ¬ isDigitSpec w := by
    rcases hw with rfl | rfl | rfl | rfl | rfl | rfl <;> simp [isDigitSpec]
  have hnp : w ≠ PLUS_BYTE := by
    rcases hw with rfl | rfl | rfl | rfl | rfl | rfl <;> decide
  have hnm : w ≠ MINUS_BYTE := by
    rcases hw with rfl | rfl | rfl | rfl | rfl | rfl <;> decide
  cases h : isDecimalIntegerModel bs with
  | false => rfl
  | true =>
    exfalso
    have hspec := (isDecimalInteger_sound_complete bs).mp h
    rcases hspec with ⟨_, hdig⟩ | ⟨ds, hval, hcases⟩
    · exact hnd (hdig w hmem)
    · rcases hcases with rfl | rfl
      · simp only [List.mem_cons] at hmem
        rcases hmem with h0 | hmem'
        · exact hnp h0
        · exact hnd (hval.2 w hmem')
      · simp only [List.mem_cons] at hmem
        rcases hmem with h0 | hmem'
        · exact hnm h0
        · exact hnd (hval.2 w hmem')

theorem isDecimalInteger_rejects_radix_prefix (bs rest : List UInt8) (pfx : UInt8)
    (hpfx : pfx = 120 ∨ pfx = 88 ∨ pfx = 98 ∨ pfx = 66 ∨ pfx = 111 ∨ pfx = 79)
    (hbs : bs = ZERO_BYTE :: pfx :: rest ∨
      bs = PLUS_BYTE :: ZERO_BYTE :: pfx :: rest ∨
      bs = MINUS_BYTE :: ZERO_BYTE :: pfx :: rest) :
    isDecimalIntegerModel bs = false := by
  have hnd : ¬ isDigitSpec pfx := by
    rcases hpfx with rfl | rfl | rfl | rfl | rfl | rfl <;> simp [isDigitSpec]
  cases h : isDecimalIntegerModel bs with
  | false => rfl
  | true =>
    exfalso
    have hspec := (isDecimalInteger_sound_complete bs).mp h
    rcases hbs with rfl | rfl | rfl
    · rcases hspec with ⟨_, hdig⟩ | ⟨ds, _, hcases⟩
      · exact hnd (hdig pfx (by simp))
      · rcases hcases with heq | heq <;>
        · injection heq with hh _
          have : ZERO_BYTE ≠ PLUS_BYTE ∧ ZERO_BYTE ≠ MINUS_BYTE := by decide
          first | exact absurd hh this.1 | exact absurd hh this.2
    · rcases hspec with ⟨_, hdig⟩ | ⟨ds, hval, hcases⟩
      · exact not_isDigitSpec_plus (hdig PLUS_BYTE (by simp))
      · rcases hcases with heq | heq
        · injection heq with _ ht
          rw [← ht] at hval
          exact hnd (hval.2 pfx (by simp))
        · injection heq with hh _
          have : PLUS_BYTE ≠ MINUS_BYTE := by decide
          exact absurd hh this
    · rcases hspec with ⟨_, hdig⟩ | ⟨ds, hval, hcases⟩
      · exact not_isDigitSpec_minus (hdig MINUS_BYTE (by simp))
      · rcases hcases with heq | heq
        · injection heq with hh _
          have : MINUS_BYTE ≠ PLUS_BYTE := by decide
          exact absurd hh this
        · injection heq with _ ht
          rw [← ht] at hval
          exact hnd (hval.2 pfx (by simp))

theorem isDecimalInteger_rejects_nul (bs : List UInt8) (hmem : (0 : UInt8) ∈ bs) :
    isDecimalIntegerModel bs = false := by
  have hnd : ¬ isDigitSpec 0 := by simp [isDigitSpec]
  have hnp : (0 : UInt8) ≠ PLUS_BYTE := by decide
  have hnm : (0 : UInt8) ≠ MINUS_BYTE := by decide
  cases h : isDecimalIntegerModel bs with
  | false => rfl
  | true =>
    exfalso
    have hspec := (isDecimalInteger_sound_complete bs).mp h
    rcases hspec with ⟨_, hdig⟩ | ⟨ds, hval, hcases⟩
    · exact hnd (hdig 0 hmem)
    · rcases hcases with rfl | rfl
      · simp only [List.mem_cons] at hmem
        rcases hmem with h0 | hmem'
        · exact hnp h0
        · exact hnd (hval.2 0 hmem')
      · simp only [List.mem_cons] at hmem
        rcases hmem with h0 | hmem'
        · exact hnm h0
        · exact hnd (hval.2 0 hmem')

theorem isDecimalInteger_rejects_non_digit_in_tail (bs : List UInt8) (c : UInt8)
    (hc : c ∈ bs.tail) (hnd : ¬ isDigitSpec c) :
    isDecimalIntegerModel bs = false := by
  cases bs with
  | nil => simp at hc
  | cons b rest =>
    simp only [List.tail_cons] at hc
    have hnot : allDigits rest = false := by
      cases had : allDigits rest
      · rfl
      · exact False.elim (hnd ((allDigits_iff rest).mp had c hc))
    by_cases hsign : (b == MINUS_BYTE || b == PLUS_BYTE) = true
    · simp only [isDecimalIntegerModel, hsign, ite_true]
      cases rest with
      | nil => simp at hc
      | cons _ _ => exact hnot
    · have hfalse : (b == MINUS_BYTE || b == PLUS_BYTE) = false :=
        Bool.eq_false_iff.mpr hsign
      simp only [isDecimalIntegerModel, hfalse, Bool.false_eq_true, ite_false, allDigits, hnot,
        Bool.and_false]

theorem isDecimalInteger_rejects_bad_lead (b : UInt8) (rest : List UInt8)
    (hp : b ≠ PLUS_BYTE) (hm : b ≠ MINUS_BYTE) (hnd : ¬ isDigitSpec b) :
    isDecimalIntegerModel (b :: rest) = false := by
  have hcond : (b == MINUS_BYTE || b == PLUS_BYTE) = false := by
    simp [beq_false_of_ne hm, beq_false_of_ne hp]
  have hdig : isDigit b = false := (isDigit_false_iff b).mpr hnd
  simp [isDecimalIntegerModel, hcond, allDigits, hdig]

theorem isDecimalInteger_canonical_injective (a b : List UInt8)
    (ha : isCanonicalDecimal a) (hb : isCanonicalDecimal b)
    (heq : evalDecimalSigned a = evalDecimalSigned b) : a = b := by
  rcases ha with ⟨hsa, hpa, hza⟩
  rcases hb with ⟨hsb, hpb, hzb⟩
  have h_pos_neg : ∀ (d1 d2 : UInt8) (r1 r2 : List UInt8),
      isDigitSpec d1 → d1 ≠ ZERO_BYTE → isDigitSpec d2 → d2 ≠ ZERO_BYTE →
      evalDecimalSigned (d1 :: r1) = evalDecimalSigned (MINUS_BYTE :: d2 :: r2) → False := by
    intro d1 d2 r1 r2 hd1 hne1 hd2 hne2 heval
    have h1n : d1 ≠ MINUS_BYTE := fun h => by subst h; exact not_isDigitSpec_minus hd1
    have h1p : d1 ≠ PLUS_BYTE := fun h => by subst h; exact not_isDigitSpec_plus hd1
    simp only [evalDecimalSigned, beq_false_of_ne h1n, beq_false_of_ne h1p,
      beq_self_eq_true, Bool.false_eq_true, ite_true, ite_false] at heval
    have hp1 : 1 ≤ evalDigits (d1 :: r1) :=
      Nat.le_trans (Nat.one_le_pow _ _ (by omega)) (evalDigits_pos_of_nonzero_head hd1 hne1)
    have hp2 : 1 ≤ evalDigits (d2 :: r2) :=
      Nat.le_trans (Nat.one_le_pow _ _ (by omega)) (evalDigits_pos_of_nonzero_head hd2 hne2)
    omega
  rcases hza with rfl | ⟨da, ra, rfl, hda, hnea⟩ | ⟨da, ra, rfl, hda, hnea⟩
  · rcases hzb with rfl | ⟨db, rb, rfl, hdb, hneb⟩ | ⟨db, rb, rfl, hdb, hneb⟩
    · rfl
    · have hbn : db ≠ MINUS_BYTE := fun h => by subst h; exact not_isDigitSpec_minus hdb
      have hbp : db ≠ PLUS_BYTE := fun h => by subst h; exact not_isDigitSpec_plus hdb
      have h0 : evalDecimalSigned [ZERO_BYTE] = 0 := by decide
      rw [h0] at heq
      simp only [evalDecimalSigned, beq_false_of_ne hbn, beq_false_of_ne hbp,
        Bool.false_eq_true, ite_false] at heq
      have hp : 1 ≤ evalDigits (db :: rb) :=
        Nat.le_trans (Nat.one_le_pow _ _ (by omega)) (evalDigits_pos_of_nonzero_head hdb hneb)
      omega
    · have h0 : evalDecimalSigned [ZERO_BYTE] = 0 := by decide
      rw [h0] at heq
      simp only [evalDecimalSigned, beq_self_eq_true, ite_true] at heq
      have hp : 1 ≤ evalDigits (db :: rb) :=
        Nat.le_trans (Nat.one_le_pow _ _ (by omega)) (evalDigits_pos_of_nonzero_head hdb hneb)
      omega
  · have han : da ≠ MINUS_BYTE := fun h => by subst h; exact not_isDigitSpec_minus hda
    have hap : da ≠ PLUS_BYTE := fun h => by subst h; exact not_isDigitSpec_plus hda
    have hadigs : ∀ x ∈ da :: ra, isDigitSpec x := by
      rcases hsa with hv | ⟨ds, _, hcases⟩
      · exact hv.2
      · rcases hcases with he | he <;>
        · injection he with hh _
          rw [hh] at han hap
          first | exact absurd rfl hap | exact absurd rfl han
    rcases hzb with rfl | ⟨db, rb, rfl, hdb, hneb⟩ | ⟨db, rb, rfl, hdb, hneb⟩
    · have h0 : evalDecimalSigned [ZERO_BYTE] = 0 := by decide
      rw [h0] at heq
      simp only [evalDecimalSigned, beq_false_of_ne han, beq_false_of_ne hap,
        Bool.false_eq_true, ite_false] at heq
      have hp : 1 ≤ evalDigits (da :: ra) :=
        Nat.le_trans (Nat.one_le_pow _ _ (by omega)) (evalDigits_pos_of_nonzero_head hda hnea)
      omega
    · have hbn : db ≠ MINUS_BYTE := fun h => by subst h; exact not_isDigitSpec_minus hdb
      have hbp : db ≠ PLUS_BYTE := fun h => by subst h; exact not_isDigitSpec_plus hdb
      have hbdigs : ∀ x ∈ db :: rb, isDigitSpec x := by
        rcases hsb with hv | ⟨ds, _, hcases⟩
        · exact hv.2
        · rcases hcases with he | he <;>
          · injection he with hh _
            rw [hh] at hbn hbp
            first | exact absurd rfl hbp | exact absurd rfl hbn
      simp only [evalDecimalSigned, beq_false_of_ne han, beq_false_of_ne hap,
        beq_false_of_ne hbn, beq_false_of_ne hbp, Bool.false_eq_true, ite_false] at heq
      have hnat : evalDigits (da :: ra) = evalDigits (db :: rb) := by omega
      exact evalDigits_injective_no_leading_zero _ _ hadigs hbdigs
        (Or.inr ⟨da, ra, rfl, hnea⟩) (Or.inr ⟨db, rb, rfl, hneb⟩) hnat
    · exact False.elim (h_pos_neg da db ra rb hda hnea hdb hneb heq)
  · have hadigs : ∀ x ∈ da :: ra, isDigitSpec x := by
      rcases hsa with hv | ⟨ds, hds, hcases⟩
      · exact False.elim (not_isDigitSpec_minus (hv.2 MINUS_BYTE (by simp)))
      · rcases hcases with he | he
        · injection he with hh _
          have : MINUS_BYTE ≠ PLUS_BYTE := by decide
          exact absurd hh this
        · injection he with _ ht
          intro x hx
          rw [ht] at hx
          exact hds.2 x hx
    rcases hzb with rfl | ⟨db, rb, rfl, hdb, hneb⟩ | ⟨db, rb, rfl, hdb, hneb⟩
    · have h0 : evalDecimalSigned [ZERO_BYTE] = 0 := by decide
      rw [h0] at heq
      simp only [evalDecimalSigned, beq_self_eq_true, ite_true] at heq
      have hp : 1 ≤ evalDigits (da :: ra) :=
        Nat.le_trans (Nat.one_le_pow _ _ (by omega)) (evalDigits_pos_of_nonzero_head hda hnea)
      omega
    · exact False.elim (h_pos_neg db da rb ra hdb hneb hda hnea heq.symm)
    · have hbdigs : ∀ x ∈ db :: rb, isDigitSpec x := by
        rcases hsb with hv | ⟨ds, hds, hcases⟩
        · exact False.elim (not_isDigitSpec_minus (hv.2 MINUS_BYTE (by simp)))
        · rcases hcases with he | he
          · injection he with hh _
            have : MINUS_BYTE ≠ PLUS_BYTE := by decide
            exact absurd hh this
          · injection he with _ ht
            intro x hx
            rw [ht] at hx
            exact hds.2 x hx
      simp only [evalDecimalSigned, beq_self_eq_true, ite_true] at heq
      have hnat : evalDigits (da :: ra) = evalDigits (db :: rb) := by omega
      have hrest := evalDigits_injective_no_leading_zero _ _ hadigs hbdigs
        (Or.inr ⟨da, ra, rfl, hnea⟩) (Or.inr ⟨db, rb, rfl, hneb⟩) hnat
      rw [hrest]

-- ============================================================================
-- 6. Theorems for `read_int`
-- ============================================================================

theorem countLeadingDigits_le (tail : List UInt8) (lim : Nat) :
    countLeadingDigits tail lim ≤ min tail.length lim := by
  induction tail generalizing lim with
  | nil => simp [countLeadingDigits]
  | cons b bs ih =>
    cases lim with
    | zero => simp [countLeadingDigits]
    | succ k =>
      simp only [countLeadingDigits, List.length_cons]
      by_cases hd : isDigit b = true
      · simp only [hd, ite_true]
        have h := ih k
        omega
      · have hdf : isDigit b = false := Bool.eq_false_iff.mpr hd
        simp [hdf]

theorem countLeadingDigits_min_eq (tail : List UInt8) (k : Nat) :
    countLeadingDigits tail (min tail.length k) = countLeadingDigits tail k := by
  induction tail generalizing k with
  | nil => simp [countLeadingDigits]
  | cons b bs ih =>
    cases k with
    | zero => simp [countLeadingDigits]
    | succ m =>
      have hmin : min (bs.length + 1) (m + 1) = min bs.length m + 1 := by omega
      simp only [List.length_cons, hmin, countLeadingDigits]
      by_cases hd : isDigit b = true
      · simp [hd, ih m]
      · have hdf : isDigit b = false := Bool.eq_false_iff.mpr hd
        simp [hdf]

theorem countLeadingDigits_take_digits (tail : List UInt8) (lim : Nat) :
    ∀ b ∈ tail.take (countLeadingDigits tail lim), isDigitSpec b := by
  induction tail generalizing lim with
  | nil => simp [countLeadingDigits]
  | cons x xs ih =>
    cases lim with
    | zero => simp [countLeadingDigits]
    | succ k =>
      simp only [countLeadingDigits]
      by_cases hd : isDigit x = true
      · simp only [hd, ite_true]
        intro b hb
        rw [List.take_succ_cons] at hb
        rcases List.mem_cons.mp hb with rfl | hmem
        · exact (isDigit_iff b).mp hd
        · exact ih k b hmem
      · have hdf : isDigit x = false := Bool.eq_false_iff.mpr hd
        simp [hdf]

theorem countLeadingDigits_stop_cond (tail : List UInt8) (lim : Nat) :
    countLeadingDigits tail lim = lim ∨
    countLeadingDigits tail lim = tail.length ∨
    ∃ b, tail[countLeadingDigits tail lim]? = some b ∧ ¬ isDigitSpec b := by
  induction tail generalizing lim with
  | nil =>
    right; left
    simp [countLeadingDigits]
  | cons x xs ih =>
    cases lim with
    | zero =>
      left
      simp [countLeadingDigits]
    | succ k =>
      simp only [countLeadingDigits]
      by_cases hd : isDigit x = true
      · simp only [hd, ite_true]
        rcases ih k with hcap | hlen | ⟨b, hget, hnd⟩
        · left; omega
        · right; left; simp [hlen]
        · right; right; exact ⟨b, by simp [hget], hnd⟩
      · right; right
        have hdf : isDigit x = false := Bool.eq_false_iff.mpr hd
        refine ⟨x, ?_, (isDigit_false_iff x).mp hdf⟩
        simp [hdf]

theorem countLeadingDigits_maximal (tail : List UInt8) (maxDigits : Int) :
    isMaximalBoundedDigitRun tail maxDigits (countLeadingDigits tail (digitCap maxDigits)) := by
  refine ⟨?_, ?_, countLeadingDigits_take_digits tail (digitCap maxDigits),
    countLeadingDigits_stop_cond tail (digitCap maxDigits)⟩
  · have h := countLeadingDigits_le tail (digitCap maxDigits); omega
  · have h := countLeadingDigits_le tail (digitCap maxDigits); omega

theorem isMaximalBoundedDigitRun_unique (tail : List UInt8) (maxDigits : Int) {k1 k2 : Nat}
    (h1 : isMaximalBoundedDigitRun tail maxDigits k1)
    (h2 : isMaximalBoundedDigitRun tail maxDigits k2) : k1 = k2 := by
  have hle : ∀ a b, isMaximalBoundedDigitRun tail maxDigits a →
      isMaximalBoundedDigitRun tail maxDigits b → a ≤ b → a = b := by
    intro a b ha hb hab
    rcases Nat.eq_or_lt_of_le hab with heq | hlt
    · exact heq
    · exfalso
      rcases ha.2.2.2 with hcap | hlen | ⟨c, hget, hnd⟩
      · have := hb.1; omega
      · have := hb.2.1; omega
      · have hc_mem : c ∈ tail.take b := by
          have htake : (tail.take b)[a]? = some c := by
            rw [List.getElem?_take]
            simp [hlt, hget]
          exact List.mem_of_getElem? htake
        exact hnd (hb.2.2.1 c hc_mem)
  rcases Nat.le_total k1 k2 with h12 | h21
  · exact hle k1 k2 h1 h2 h12
  · exact (hle k2 k1 h2 h1 h21).symm

theorem parseNatWithCap_eq (ds : List UInt8) (cap acc : Nat)
    (hdig : ∀ b ∈ ds, isDigitSpec b) (hacc : acc ≤ cap) :
    (acc * 10 ^ ds.length + evalDigits ds ≤ cap →
      parseNatWithCap ds cap acc = some (acc * 10 ^ ds.length + evalDigits ds)) ∧
    (acc * 10 ^ ds.length + evalDigits ds > cap →
      parseNatWithCap ds cap acc = none) := by
  induction ds generalizing acc with
  | nil =>
    exact ⟨fun _ => by simp [evalDigits, parseNatWithCap], fun hgt => by simp [evalDigits] at hgt; omega⟩
  | cons b bs ih =>
    have hb : isDigitSpec b := hdig b (by simp)
    have hbs : ∀ x ∈ bs, isDigitSpec x := fun x hx => hdig x (by simp [hx])
    have hbd : isDigit b = true := (isDigit_iff b).mpr hb
    have harith : acc * 10 ^ (bs.length + 1) + (digitNat b * 10 ^ bs.length + evalDigits bs) =
        (acc * 10 + digitNat b) * 10 ^ bs.length + evalDigits bs := by
      rw [Nat.pow_succ, Nat.mul_comm (10 ^ bs.length) 10, ← Nat.mul_assoc, Nat.add_mul]
      omega
    have hpow : 1 ≤ 10 ^ bs.length := Nat.one_le_pow _ _ (by omega)
    constructor
    · intro hle
      simp only [List.length_cons, evalDigits] at hle ⊢
      rw [harith] at hle ⊢
      have hm : acc * 10 + digitNat b ≤ (acc * 10 + digitNat b) * 10 ^ bs.length :=
        Nat.le_mul_of_pos_right _ hpow
      have hnext_le : acc * 10 + digitNat b ≤ cap :=
        Nat.le_trans hm (Nat.le_trans (Nat.le_add_right _ (evalDigits bs)) hle)
      simp only [parseNatWithCap, hbd, ite_true, hnext_le]
      exact (ih (acc * 10 + digitNat b) hbs hnext_le).1 hle
    · intro hgt
      simp only [List.length_cons, evalDigits] at hgt
      rw [harith] at hgt
      simp only [parseNatWithCap, hbd, ite_true]
      by_cases hnext_le : acc * 10 + digitNat b ≤ cap
      · simp only [hnext_le, ite_true]
        exact (ih (acc * 10 + digitNat b) hbs hnext_le).2 hgt
      · simp [hnext_le]

theorem readInt_count_eq_spec_count (s : List UInt8) (start : Nat) (maxDigits : Int) :
    (if (decide (start < s.length) && decide (maxDigits > 0)) = true then
       countLeadingDigits (s.drop start) (min (s.length - start) maxDigits.toNat)
     else 0) = countLeadingDigits (s.drop start) (digitCap maxDigits) := by
  by_cases hs : start < s.length
  · by_cases hm : maxDigits > 0
    · simp only [hs, hm, decide_true, Bool.and_self, ite_true, digitCap]
      have hlen : (s.drop start).length = s.length - start := List.length_drop
      rw [← hlen]
      exact countLeadingDigits_min_eq (s.drop start) maxDigits.toNat
    · simp only [hm, decide_false, Bool.and_false, Bool.false_eq_true, ite_false, digitCap]
      cases s.drop start <;> simp [countLeadingDigits]
  · have hdrop : s.drop start = [] := List.drop_eq_nil_of_le (Nat.le_of_not_lt hs)
    simp [hs, hdrop, countLeadingDigits]

theorem readInt_sound_complete (s : List UInt8) (start : Nat) (minDigits maxDigits : Int)
    (res : Option (Int × Nat)) :
    readIntModel s start minDigits maxDigits = res ↔
    readIntSpec s start minDigits maxDigits res := by
  generalize hkdef : countLeadingDigits (s.drop start) (digitCap maxDigits) = k
  have hk_eq : (if start < s.length && maxDigits > 0 then
      countLeadingDigits (s.drop start) (min (s.length - start) maxDigits.toNat) else 0) = k := by
    rw [← hkdef]
    exact readInt_count_eq_spec_count s start maxDigits
  have hk_max : isMaximalBoundedDigitRun (s.drop start) maxDigits k := by
    rw [← hkdef]
    exact countLeadingDigits_maximal (s.drop start) maxDigits
  have hdigs : ∀ b ∈ (s.drop start).take k, isDigitSpec b := hk_max.2.2.1
  have hmax_val : (INT_MAX.toNat : Int) = INT_MAX := by decide
  cases res with
  | none =>
    simp only [readIntModel, hk_eq, readIntSpec]
    constructor
    · intro hmodel k' hk'
      have hkk' : k' = k := isMaximalBoundedDigitRun_unique (s.drop start) maxDigits hk' hk_max
      subst k'
      by_cases hmin : (k : Int) < minDigits
      · left; exact hmin
      · right
        have hk_nz : k ≠ 0 := by
          intro hz
          subst hz
          have hnot : ¬ ((0 : Int) < minDigits) := by omega
          simp [hnot] at hmodel
        have hbeq : (k == 0) = false := beq_false_of_ne hk_nz
        simp only [hmin, ite_false, hbeq] at hmodel
        have hp := parseNatWithCap_eq ((s.drop start).take k) INT_MAX.toNat 0 hdigs (Nat.zero_le _)
        simp only [Nat.zero_mul, Nat.zero_add] at hp
        by_cases hle : evalDigits ((s.drop start).take k) ≤ INT_MAX.toNat
        · rw [hp.1 hle] at hmodel
          simp at hmodel
        · have hgt : evalDigits ((s.drop start).take k) > INT_MAX.toNat := Nat.lt_of_not_le hle
          omega
    · intro hspec
      have hspec_k := hspec k hk_max
      by_cases hmin : (k : Int) < minDigits
      · simp [hmin]
      · simp only [hmin, ite_false]
        rcases hspec_k with hlt | hgt
        · exact absurd hlt hmin
        · have hk_nz : k ≠ 0 := by
            intro hz
            subst hz
            simp [evalDigits, INT_MAX] at hgt
          have hbeq : (k == 0) = false := beq_false_of_ne hk_nz
          simp only [hbeq, Bool.false_eq_true, ite_false]
          have hp := parseNatWithCap_eq ((s.drop start).take k) INT_MAX.toNat 0 hdigs (Nat.zero_le _)
          simp only [Nat.zero_mul, Nat.zero_add] at hp
          have hgt_nat : evalDigits ((s.drop start).take k) > INT_MAX.toNat := by omega
          rw [hp.2 hgt_nat]
  | some p =>
    rcases p with ⟨v, nextIdx⟩
    simp only [readIntModel, hk_eq, readIntSpec]
    constructor
    · intro hmodel
      by_cases hmin : (k : Int) < minDigits
      · simp [hmin] at hmodel
      · simp only [hmin, ite_false] at hmodel
        by_cases hzero : k = 0
        · subst hzero
          simp only [beq_self_eq_true, ite_true, Option.some.injEq, Prod.mk.injEq] at hmodel
          rcases hmodel with ⟨hv, hnx⟩
          refine ⟨0, hk_max, by omega, hnx.symm, ?_, ?_, ?_⟩
          · simp [evalDigits, hv]
          · omega
          · simp [← hv, INT_MAX]
        · have hbeq : (k == 0) = false := beq_false_of_ne hzero
          simp only [hbeq, Bool.false_eq_true, ite_false] at hmodel
          have hp := parseNatWithCap_eq ((s.drop start).take k) INT_MAX.toNat 0 hdigs (Nat.zero_le _)
          simp only [Nat.zero_mul, Nat.zero_add] at hp
          by_cases hle : evalDigits ((s.drop start).take k) ≤ INT_MAX.toNat
          · rw [hp.1 hle] at hmodel
            simp only [Option.some.injEq, Prod.mk.injEq] at hmodel
            rcases hmodel with ⟨hv, hnx⟩
            refine ⟨k, hk_max, by omega, hnx.symm, hv.symm, by omega, by omega⟩
          · have hgt : evalDigits ((s.drop start).take k) > INT_MAX.toNat := Nat.lt_of_not_le hle
            rw [hp.2 hgt] at hmodel
            simp at hmodel
    · rintro ⟨k', hk', hkmin, hnx, hv, _, hvmax⟩
      have hkk' : k' = k := isMaximalBoundedDigitRun_unique (s.drop start) maxDigits hk' hk_max
      subst k'
      have hnotmin : ¬ (k : Int) < minDigits := by omega
      simp only [hnotmin, ite_false]
      by_cases hzero : k = 0
      · subst hzero
        simp only [List.take_zero, evalDigits, Int.ofNat_zero, Nat.add_zero] at hv hnx
        simp [hv, hnx]
      · have hbeq : (k == 0) = false := beq_false_of_ne hzero
        simp only [hbeq, Bool.false_eq_true, ite_false]
        have hp := parseNatWithCap_eq ((s.drop start).take k) INT_MAX.toNat 0 hdigs (Nat.zero_le _)
        simp only [Nat.zero_mul, Nat.zero_add] at hp
        have hle : evalDigits ((s.drop start).take k) ≤ INT_MAX.toNat := by omega
        rw [hp.1 hle]
        simp [hv, hnx]

theorem readInt_bounds (s : List UInt8) (start : Nat) (minDigits maxDigits : Int)
    {v : Int} {nextIdx : Nat}
    (h : readIntModel s start minDigits maxDigits = some (v, nextIdx)) :
    0 ≤ v ∧ v ≤ INT_MAX ∧
    start ≤ nextIdx ∧
    nextIdx - start ≤ digitCap maxDigits ∧
    (nextIdx - start : Int) ≥ minDigits ∧
    (start ≤ s.length → nextIdx ≤ s.length) := by
  have hspec := (readInt_sound_complete s start minDigits maxDigits (some (v, nextIdx))).mp h
  rcases hspec with ⟨k, hk_max, hk_min, hnx, _, hv0, hvmax⟩
  have hk_len : k ≤ (s.drop start).length := hk_max.2.1
  rw [List.length_drop] at hk_len
  refine ⟨hv0, hvmax, by omega, ?_, ?_, ?_⟩
  · have := hk_max.1; omega
  · have : nextIdx - start = k := by omega
    omega
  · intro hs; omega

theorem readInt_overflow_rejected (s : List UInt8) (start : Nat) (minDigits maxDigits : Int)
    (k : Nat) (hk : isMaximalBoundedDigitRun (s.drop start) maxDigits k)
    (hovf : (evalDigits ((s.drop start).take k) : Int) > INT_MAX) :
    readIntModel s start minDigits maxDigits = none := by
  rw [readInt_sound_complete]
  intro k' hk'
  have hkk' : k' = k := isMaximalBoundedDigitRun_unique (s.drop start) maxDigits hk' hk
  subst hkk'
  right
  exact hovf

theorem readInt_rejects_non_digit_start (s : List UInt8) (start : Nat)
    (minDigits maxDigits : Int) (hmin : minDigits > 0)
    (hbad : maxDigits ≤ 0 ∨ start ≥ s.length ∨ ∃ b, (s.drop start).head? = some b ∧ ¬ isDigitSpec b) :
    readIntModel s start minDigits maxDigits = none := by
  rw [readInt_sound_complete]
  intro k hk
  left
  have hk0 : k = 0 := by
    rcases hbad with hm | hlen | ⟨b, hhead, hnd⟩
    · have hcap : digitCap maxDigits = 0 := by simp [digitCap]; omega
      have := hk.1
      omega
    · have hdrop : s.drop start = [] := List.drop_eq_nil_of_le hlen
      have := hk.2.1
      rw [hdrop] at this
      simp at this
      omega
    · cases k with
      | zero => rfl
      | succ m =>
        exfalso
        cases htail : s.drop start with
        | nil =>
          rw [htail] at hhead
          simp at hhead
        | cons x xs =>
          rw [htail] at hhead
          simp only [List.head?_cons, Option.some.injEq] at hhead
          subst hhead
          have hx_mem : x ∈ (s.drop start).take (m + 1) := by
            rw [htail]
            simp
          exact hnd (hk.2.2.1 x hx_mem)
  omega

theorem readInt_zero_when_min_zero (s : List UInt8) (start : Nat)
    (minDigits maxDigits : Int) (hmin : minDigits ≤ 0)
    (hbad : maxDigits ≤ 0 ∨ start ≥ s.length ∨ ∃ b, (s.drop start).head? = some b ∧ ¬ isDigitSpec b) :
    readIntModel s start minDigits maxDigits = some (0, start) := by
  rw [readInt_sound_complete]
  have hk0 : isMaximalBoundedDigitRun (s.drop start) maxDigits 0 := by
    refine ⟨Nat.zero_le _, Nat.zero_le _, by simp, ?_⟩
    rcases hbad with hm | hlen | ⟨b, hhead, hnd⟩
    · left; simp [digitCap]; omega
    · right; left; simp [List.drop_eq_nil_of_le hlen]
    · right; right
      cases htail : s.drop start with
      | nil => rw [htail] at hhead; simp at hhead
      | cons x xs =>
        rw [htail] at hhead
        simp only [List.head?_cons, Option.some.injEq] at hhead
        subst hhead
        exact ⟨x, by simp, hnd⟩
  refine ⟨0, hk0, by omega, by omega, by simp [evalDigits], by omega, by simp [INT_MAX]⟩

theorem readInt_prefix_independent (p1 p2 tail : List UInt8) (minDigits maxDigits : Int) :
    (readIntModel (p1 ++ tail) p1.length minDigits maxDigits).map (fun r => (r.1, r.2 - p1.length)) =
    (readIntModel (p2 ++ tail) p2.length minDigits maxDigits).map (fun r => (r.1, r.2 - p2.length)) := by
  have h1 : (p1 ++ tail).drop p1.length = tail := List.drop_left
  have h2 : (p2 ++ tail).drop p2.length = tail := List.drop_left
  simp only [readIntModel]
  rw [readInt_count_eq_spec_count (p1 ++ tail) p1.length maxDigits,
      readInt_count_eq_spec_count (p2 ++ tail) p2.length maxDigits, h1, h2]
  generalize countLeadingDigits tail (digitCap maxDigits) = c
  by_cases hmin : (c : Int) < minDigits
  · simp [hmin]
  · simp only [hmin, ite_false]
    by_cases hc0 : c = 0
    · subst hc0; simp
    · have hcb : (c == 0) = false := beq_false_of_ne hc0
      simp only [hcb, Bool.false_eq_true, ite_false]
      cases parseNatWithCap (tail.take c) INT_MAX.toNat 0 <;> simp

theorem readInt_rejects_bad_lead (b : UInt8) (rest : List UInt8)
    (minDigits maxDigits : Int) (hmin : minDigits > 0) (hnd : ¬ isDigitSpec b) :
    readIntModel (b :: rest) 0 minDigits maxDigits = none := by
  exact readInt_rejects_non_digit_start (b :: rest) 0 minDigits maxDigits hmin
    (Or.inr (Or.inr ⟨b, rfl, hnd⟩))

theorem readInt_rejects_leading_whitespace (s : List UInt8) (start : Nat)
    (minDigits maxDigits : Int) (hmin : minDigits > 0) (w : UInt8)
    (hw : w = 32 ∨ w = 9 ∨ w = 10 ∨ w = 11 ∨ w = 12 ∨ w = 13)
    (hhead : (s.drop start).head? = some w) :
    readIntModel s start minDigits maxDigits = none := by
  have hnd : ¬ isDigitSpec w := by
    rcases hw with rfl | rfl | rfl | rfl | rfl | rfl <;> simp [isDigitSpec]
  exact readInt_rejects_non_digit_start s start minDigits maxDigits hmin
    (Or.inr (Or.inr ⟨w, hhead, hnd⟩))

theorem readInt_rejects_sign_start (s : List UInt8) (start : Nat)
    (minDigits maxDigits : Int) (hmin : minDigits > 0) (b : UInt8)
    (hb : b = PLUS_BYTE ∨ b = MINUS_BYTE)
    (hhead : (s.drop start).head? = some b) :
    readIntModel s start minDigits maxDigits = none := by
  have hnd : ¬ isDigitSpec b := by
    rcases hb with rfl | rfl
    · exact not_isDigitSpec_plus
    · exact not_isDigitSpec_minus
  exact readInt_rejects_non_digit_start s start minDigits maxDigits hmin
    (Or.inr (Or.inr ⟨b, hhead, hnd⟩))

theorem readInt_stops_at_radix_prefix (s rest : List UInt8) (start : Nat)
    (minDigits maxDigits : Int) (pfx : UInt8)
    (hpfx : pfx = 120 ∨ pfx = 88 ∨ pfx = 98 ∨ pfx = 66 ∨ pfx = 111 ∨ pfx = 79)
    (hdrop : s.drop start = ZERO_BYTE :: pfx :: rest)
    (hmax : maxDigits ≥ 1) :
    (minDigits ≤ 1 → readIntModel s start minDigits maxDigits = some (0, start + 1)) ∧
    (minDigits ≥ 2 → readIntModel s start minDigits maxDigits = none) := by
  have hnd : ¬ isDigitSpec pfx := by
    rcases hpfx with rfl | rfl | rfl | rfl | rfl | rfl <;> simp [isDigitSpec]
  have hmax_run : isMaximalBoundedDigitRun (s.drop start) maxDigits 1 := by
    rw [hdrop]
    refine ⟨?_, by simp, ?_, ?_⟩
    · have hpos : maxDigits > 0 := by omega
      simp only [digitCap, hpos, ite_true]
      omega
    · intro b hb
      simp only [List.take_succ_cons, List.take_zero, List.mem_singleton] at hb
      subst hb
      simp [isDigitSpec, ZERO_BYTE]
    · right; right
      exact ⟨pfx, rfl, hnd⟩
  constructor
  · intro hle
    rw [readInt_sound_complete]
    refine ⟨1, hmax_run, hle, rfl, ?_, by omega, by simp [INT_MAX]⟩
    rw [hdrop]
    simp [evalDigits, digitNat, ZERO_BYTE]
  · intro hge
    rw [readInt_sound_complete]
    intro k hk
    have hk1 : k = 1 := isMaximalBoundedDigitRun_unique (s.drop start) maxDigits hk hmax_run
    subst hk1
    left; omega

theorem readIntSigned_rejects_negative_start (s : List UInt8) (start minDigits maxDigits : Int)
    (hneg : start < 0) :
    readIntSigned s start minDigits maxDigits = none := by
  simp [readIntSigned, hneg]

theorem readIntExec_cursor_unchanged_on_error (s : List UInt8) (start minDigits maxDigits : Int)
    (hfail : (readIntExec s start minDigits maxDigits).1 = false) :
    (readIntExec s start minDigits maxDigits).2.2 = start := by
  unfold readIntExec at hfail ⊢
  cases h : readIntSigned s start minDigits maxDigits with
  | none => rfl
  | some r => simp [h] at hfail

-- ============================================================================
-- 7. Theorems for `to_long_saturating`
-- ============================================================================

theorem countLeadingDigits_full_stop (bs : List UInt8) :
    ∀ c, (bs.drop (countLeadingDigits bs bs.length)).head? = some c → ¬ isDigitSpec c := by
  suffices ∀ l m, ∀ c, (l.drop (countLeadingDigits l m)).head? = some c →
      (countLeadingDigits l m = m ∨ ¬ isDigitSpec c) by
    intro c hc
    rcases this bs bs.length c hc with heq | hnd
    · rw [heq, List.drop_length] at hc
      simp at hc
    · exact hnd
  intro l
  induction l with
  | nil =>
    intro m c hc
    simp at hc
  | cons a as ihl =>
    intro m c hc
    cases m with
    | zero => left; simp [countLeadingDigits]
    | succ n =>
      simp only [countLeadingDigits] at hc ⊢
      by_cases hda : isDigit a = true
      · simp only [hda, ite_true, List.drop_succ_cons] at hc
        rcases ihl n c hc with heq | hnd
        · left; simp only [hda, ite_true]; omega
        · right; exact hnd
      · have hdaf : isDigit a = false := Bool.eq_false_iff.mpr hda
        simp only [hdaf, Bool.false_eq_true, ite_false, List.drop_zero, List.head?_cons,
          Option.some.injEq] at hc
        subst hc
        right
        exact (isDigit_false_iff a).mp hdaf

theorem countLeadingDigits_full_maximal (bs : List UInt8)
    (hpos : countLeadingDigits bs bs.length ≠ 0) :
    isMaximalDigitPrefix bs (bs.take (countLeadingDigits bs bs.length))
      (bs.drop (countLeadingDigits bs bs.length)) := by
  refine ⟨?_, countLeadingDigits_take_digits bs bs.length,
    (List.take_append_drop (countLeadingDigits bs bs.length) bs).symm,
    countLeadingDigits_full_stop bs⟩
  intro hemp
  have hk : countLeadingDigits bs bs.length ≤ bs.length := by
    have := countLeadingDigits_le bs bs.length
    omega
  have hlen : (bs.take (countLeadingDigits bs bs.length)).length =
      countLeadingDigits bs bs.length := List.length_take_of_le hk
  rw [hemp] at hlen
  exact hpos hlen.symm

theorem isMaximalDigitPrefix_unique {bs ds1 rest1 ds2 rest2 : List UInt8}
    (h1 : isMaximalDigitPrefix bs ds1 rest1)
    (h2 : isMaximalDigitPrefix bs ds2 rest2) :
    ds1 = ds2 ∧ rest1 = rest2 := by
  have h1_run : isMaximalBoundedDigitRun bs bs.length ds1.length := by
    refine ⟨?_, ?_, ?_, ?_⟩
    · simp only [digitCap]
      have heq := h1.2.2.1
      have hlen : ds1.length ≤ bs.length := by rw [heq, List.length_append]; omega
      split <;> omega
    · rw [h1.2.2.1, List.length_append]; omega
    · rw [h1.2.2.1, List.take_left]; exact h1.2.1
    · cases hr1 : rest1 with
      | nil =>
        right; left
        rw [h1.2.2.1, hr1, List.append_nil]
      | cons c cs =>
        right; right
        refine ⟨c, ?_, h1.2.2.2 c (by rw [hr1]; rfl)⟩
        rw [h1.2.2.1, hr1]
        simp
  have h2_run : isMaximalBoundedDigitRun bs bs.length ds2.length := by
    refine ⟨?_, ?_, ?_, ?_⟩
    · simp only [digitCap]
      have heq := h2.2.2.1
      have hlen : ds2.length ≤ bs.length := by rw [heq, List.length_append]; omega
      split <;> omega
    · rw [h2.2.2.1, List.length_append]; omega
    · rw [h2.2.2.1, List.take_left]; exact h2.2.1
    · cases hr2 : rest2 with
      | nil =>
        right; left
        rw [h2.2.2.1, hr2, List.append_nil]
      | cons c cs =>
        right; right
        refine ⟨c, ?_, h2.2.2.2 c (by rw [hr2]; rfl)⟩
        rw [h2.2.2.1, hr2]
        simp
  have hlen : ds1.length = ds2.length :=
    isMaximalBoundedDigitRun_unique bs bs.length h1_run h2_run
  have happ : ds1 ++ rest1 = ds2 ++ rest2 := h1.2.2.1.symm.trans h2.2.2.1
  have hds : ds1 = ds2 := by
    have := congrArg (List.take ds1.length) happ
    rw [List.take_left, hlen, List.take_left] at this
    exact this
  subst hds
  exact ⟨rfl, List.append_cancel_left happ⟩

theorem isScannedLongPrefix_unique {bs : List UInt8} {s1 s2 : Int} {ds1 ds2 : List UInt8}
    (h1 : isScannedLongPrefix bs s1 ds1) (h2 : isScannedLongPrefix bs s2 ds2) :
    s1 = s2 ∧ ds1 = ds2 := by
  rcases h1 with ⟨r1, ⟨hs1, hm1⟩ | ⟨hs1, t1, hb1, hm1⟩ | ⟨hs1, t1, hb1, hm1⟩⟩ <;>
  rcases h2 with ⟨r2, ⟨hs2, hm2⟩ | ⟨hs2, t2, hb2, hm2⟩ | ⟨hs2, t2, hb2, hm2⟩⟩
  · exact ⟨hs1.trans hs2.symm, (isMaximalDigitPrefix_unique hm1 hm2).1⟩
  · rw [hb2] at hm1
    cases ds1 with
    | nil => exact absurd rfl hm1.1
    | cons d _ =>
      have heq := hm1.2.2.1
      injection heq with hh _
      have hd := hm1.2.1 d (by simp)
      rw [← hh] at hd
      exact absurd hd not_isDigitSpec_plus
  · rw [hb2] at hm1
    cases ds1 with
    | nil => exact absurd rfl hm1.1
    | cons d _ =>
      have heq := hm1.2.2.1
      injection heq with hh _
      have hd := hm1.2.1 d (by simp)
      rw [← hh] at hd
      exact absurd hd not_isDigitSpec_minus
  · rw [hb1] at hm2
    cases ds2 with
    | nil => exact absurd rfl hm2.1
    | cons d _ =>
      have heq := hm2.2.2.1
      injection heq with hh _
      have hd := hm2.2.1 d (by simp)
      rw [← hh] at hd
      exact absurd hd not_isDigitSpec_plus
  · rw [hb1] at hb2
    injection hb2 with _ ht
    subst ht
    exact ⟨hs1.trans hs2.symm, (isMaximalDigitPrefix_unique hm1 hm2).1⟩
  · rw [hb1] at hb2
    injection hb2 with hh _
    have : PLUS_BYTE ≠ MINUS_BYTE := by decide
    exact absurd hh this
  · rw [hb1] at hm2
    cases ds2 with
    | nil => exact absurd rfl hm2.1
    | cons d _ =>
      have heq := hm2.2.2.1
      injection heq with hh _
      have hd := hm2.2.1 d (by simp)
      rw [← hh] at hd
      exact absurd hd not_isDigitSpec_minus
  · rw [hb1] at hb2
    injection hb2 with hh _
    have : MINUS_BYTE ≠ PLUS_BYTE := by decide
    exact absurd hh this
  · rw [hb1] at hb2
    injection hb2 with _ ht
    subst ht
    exact ⟨hs1.trans hs2.symm, (isMaximalDigitPrefix_unique hm1 hm2).1⟩

theorem parseLongPrefix_pos_eq (ds : List UInt8) (acc : Int)
    (hdig : ∀ b ∈ ds, isDigitSpec b) (hacc0 : 0 ≤ acc) (hacc_max : acc ≤ LONG_MAX) :
    (acc * (10 : Int) ^ ds.length + (evalDigits ds : Int) ≤ LONG_MAX →
      parseLongPrefix ds false acc = some (acc * (10 : Int) ^ ds.length + (evalDigits ds : Int))) ∧
    (acc * (10 : Int) ^ ds.length + (evalDigits ds : Int) > LONG_MAX →
      parseLongPrefix ds false acc = none) := by
  induction ds generalizing acc with
  | nil =>
    constructor
    · intro _; simp [evalDigits, parseLongPrefix]
    · intro hgt; simp [evalDigits] at hgt; omega
  | cons b bs ih =>
    have hb : isDigitSpec b := hdig b (by simp)
    have hbs : ∀ x ∈ bs, isDigitSpec x := fun x hx => hdig x (by simp [hx])
    have hbd : isDigit b = true := (isDigit_iff b).mpr hb
    have hpow_nat : 1 ≤ 10 ^ bs.length := Nat.one_le_pow _ _ (by omega)
    have hpow_int : (1 : Int) ≤ (10 : Int) ^ bs.length := by
      have : ((10 ^ bs.length : Nat) : Int) = (10 : Int) ^ bs.length := by
        simp [Int.natCast_pow]
      rw [← this]
      exact Int.ofNat_le.mpr hpow_nat
    have harith : acc * (10 : Int) ^ (bs.length + 1) +
          ((digitNat b * 10 ^ bs.length + evalDigits bs : Nat) : Int) =
        (acc * 10 + (digitNat b : Int)) * (10 : Int) ^ bs.length + (evalDigits bs : Int) := by
      simp only [Int.pow_succ, Int.natCast_add, Int.natCast_mul, Int.natCast_pow]
      have hten : ((10 : Nat) : Int) = (10 : Int) := rfl
      rw [hten]
      have h1 : acc * ((10 : Int) ^ bs.length * 10) = (acc * 10) * (10 : Int) ^ bs.length := by
        rw [Int.mul_comm ((10 : Int) ^ bs.length) 10, ← Int.mul_assoc]
      rw [h1, Int.add_mul]
      omega
    have hnext_ge_long_min : LONG_MIN ≤ acc * 10 + (digitNat b : Int) := by
      have : LONG_MIN ≤ 0 := by decide
      omega
    constructor
    · intro hle
      simp only [List.length_cons, evalDigits] at hle ⊢
      rw [harith] at hle ⊢
      have hnext0 : 0 ≤ acc * 10 + (digitNat b : Int) := by omega
      have hnext_le_full : acc * 10 + (digitNat b : Int) ≤
          (acc * 10 + (digitNat b : Int)) * (10 : Int) ^ bs.length + (evalDigits bs : Int) := by
        have hmul : (acc * 10 + (digitNat b : Int)) * 1 ≤
            (acc * 10 + (digitNat b : Int)) * (10 : Int) ^ bs.length :=
          Int.mul_le_mul_of_nonneg_left hpow_int hnext0
        have hev : (0 : Int) ≤ (evalDigits bs : Int) := Int.natCast_nonneg _
        omega
      have hnext_max : acc * 10 + (digitNat b : Int) ≤ LONG_MAX := by omega
      simp only [parseLongPrefix, hbd, ite_true, Bool.false_eq_true, ite_false]
      simp only [hnext_ge_long_min, hnext_max, decide_true, Bool.and_self, ite_true]
      exact (ih (acc * 10 + (digitNat b : Int)) hbs hnext0 hnext_max).1 hle
    · intro hgt
      simp only [List.length_cons, evalDigits] at hgt
      rw [harith] at hgt
      have hnext0 : 0 ≤ acc * 10 + (digitNat b : Int) := by omega
      simp only [parseLongPrefix, hbd, ite_true, Bool.false_eq_true, ite_false]
      by_cases hnext_max : acc * 10 + (digitNat b : Int) ≤ LONG_MAX
      · simp only [hnext_ge_long_min, hnext_max, decide_true, Bool.and_self, ite_true]
        exact (ih (acc * 10 + (digitNat b : Int)) hbs hnext0 hnext_max).2 hgt
      · simp [hnext_max]

theorem parseLongPrefix_neg_eq (ds : List UInt8) (acc : Int)
    (hdig : ∀ b ∈ ds, isDigitSpec b) (hacc0 : acc ≤ 0) (hacc_min : LONG_MIN ≤ acc) :
    (LONG_MIN ≤ acc * (10 : Int) ^ ds.length - (evalDigits ds : Int) →
      parseLongPrefix ds true acc = some (acc * (10 : Int) ^ ds.length - (evalDigits ds : Int))) ∧
    (acc * (10 : Int) ^ ds.length - (evalDigits ds : Int) < LONG_MIN →
      parseLongPrefix ds true acc = none) := by
  induction ds generalizing acc with
  | nil =>
    constructor
    · intro _; simp [evalDigits, parseLongPrefix]
    · intro hlt; simp [evalDigits] at hlt; omega
  | cons b bs ih =>
    have hb : isDigitSpec b := hdig b (by simp)
    have hbs : ∀ x ∈ bs, isDigitSpec x := fun x hx => hdig x (by simp [hx])
    have hbd : isDigit b = true := (isDigit_iff b).mpr hb
    have hpow_nat : 1 ≤ 10 ^ bs.length := Nat.one_le_pow _ _ (by omega)
    have hpow_int : (1 : Int) ≤ (10 : Int) ^ bs.length := by
      have : ((10 ^ bs.length : Nat) : Int) = (10 : Int) ^ bs.length := by
        simp [Int.natCast_pow]
      rw [← this]
      exact Int.ofNat_le.mpr hpow_nat
    have harith : acc * (10 : Int) ^ (bs.length + 1) -
          ((digitNat b * 10 ^ bs.length + evalDigits bs : Nat) : Int) =
        (acc * 10 - (digitNat b : Int)) * (10 : Int) ^ bs.length - (evalDigits bs : Int) := by
      simp only [Int.pow_succ, Int.natCast_add, Int.natCast_mul, Int.natCast_pow]
      have hten : ((10 : Nat) : Int) = (10 : Int) := rfl
      rw [hten]
      have h1 : acc * ((10 : Int) ^ bs.length * 10) = (acc * 10) * (10 : Int) ^ bs.length := by
        rw [Int.mul_comm ((10 : Int) ^ bs.length) 10, ← Int.mul_assoc]
      rw [h1, Int.sub_mul]
      omega
    have hnext_le_long_max : acc * 10 - (digitNat b : Int) ≤ LONG_MAX := by
      have : (0 : Int) ≤ LONG_MAX := by decide
      omega
    constructor
    · intro hge
      simp only [List.length_cons, evalDigits] at hge ⊢
      rw [harith] at hge ⊢
      have hnext0 : acc * 10 - (digitNat b : Int) ≤ 0 := by omega
      have hfull_le_next :
          (acc * 10 - (digitNat b : Int)) * (10 : Int) ^ bs.length - (evalDigits bs : Int) ≤
          acc * 10 - (digitNat b : Int) := by
        have hneg_ge : 0 ≤ -(acc * 10 - (digitNat b : Int)) := by omega
        have hmul : -(acc * 10 - (digitNat b : Int)) * 1 ≤
            -(acc * 10 - (digitNat b : Int)) * (10 : Int) ^ bs.length :=
          Int.mul_le_mul_of_nonneg_left hpow_int hneg_ge
        rw [Int.neg_mul, Int.neg_mul] at hmul
        have hev : (0 : Int) ≤ (evalDigits bs : Int) := Int.natCast_nonneg _
        omega
      have hnext_min : LONG_MIN ≤ acc * 10 - (digitNat b : Int) := by omega
      simp only [parseLongPrefix, hbd, ite_true]
      simp only [hnext_min, hnext_le_long_max, decide_true, Bool.and_self, ite_true]
      exact (ih (acc * 10 - (digitNat b : Int)) hbs hnext0 hnext_min).1 hge
    · intro hlt
      simp only [List.length_cons, evalDigits] at hlt
      rw [harith] at hlt
      have hnext0 : acc * 10 - (digitNat b : Int) ≤ 0 := by omega
      simp only [parseLongPrefix, hbd, ite_true]
      by_cases hnext_min : LONG_MIN ≤ acc * 10 - (digitNat b : Int)
      · simp only [hnext_min, hnext_le_long_max, decide_true, Bool.and_self, ite_true]
        exact (ih (acc * 10 - (digitNat b : Int)) hbs hnext0 hnext_min).2 hlt
      · simp [hnext_min]

theorem toLongSaturating_sound_complete (bs : List UInt8) (res : Option Int) :
    toLongSaturatingModel bs = res ↔ toLongSaturatingSpec bs res := by
  have hlong_bounds : LONG_MIN ≤ 0 ∧ (0 : Int) ≤ LONG_MAX := by decide
  have helper_digits_none : ∀ (digits : List UInt8),
      countLeadingDigits digits digits.length = 0 →
      ¬ ∃ ds rest, isMaximalDigitPrefix digits ds rest := by
    intro digits hcount ⟨ds, rest, hne, hdig, happ, _⟩
    cases digits with
    | nil =>
      cases ds with
      | nil => exact hne rfl
      | cons _ _ => simp at happ
    | cons d ds_tail =>
      cases ds with
      | nil => exact hne rfl
      | cons x xs =>
        injection happ with hx _
        subst hx
        have hxspec := hdig d (by simp)
        have hxd := (isDigit_iff d).mpr hxspec
        simp only [List.length_cons, countLeadingDigits, hxd, ite_true] at hcount
        omega
  cases bs with
  | nil =>
    cases res with
    | none =>
      simp only [toLongSaturatingModel, toLongSaturatingSpec]
      refine ⟨fun _ ⟨sign, ds, rest, hcases⟩ => ?_, fun _ => trivial⟩
      rcases hcases with ⟨_, hm⟩ | ⟨_, r, h, _⟩ | ⟨_, r, h, _⟩
      · cases ds with
        | nil => exact hm.1 rfl
        | cons _ _ => have happ := hm.2.2.1; simp at happ
      · simp at h
      · simp at h
    | some v =>
      simp only [toLongSaturatingModel, toLongSaturatingSpec, reduceCtorEq, false_iff]
      intro ⟨sign, ds, ⟨rest, hcases⟩, _⟩
      rcases hcases with ⟨_, hm⟩ | ⟨_, r, h, _⟩ | ⟨_, r, h, _⟩
      · cases ds with
        | nil => exact hm.1 rfl
        | cons _ _ => have happ := hm.2.2.1; simp at happ
      · simp at h
      · simp at h
  | cons b rest =>
    by_cases hsign : b = MINUS_BYTE ∨ b = PLUS_BYTE
    · have hhas : (b == MINUS_BYTE || b == PLUS_BYTE) = true := by
        rcases hsign with rfl | rfl <;> decide
      cases rest with
      | nil =>
        cases res with
        | none =>
          simp only [toLongSaturatingModel, hhas, List.isEmpty_nil, Bool.and_true, ite_true,
            toLongSaturatingSpec]
          refine ⟨fun _ ⟨sign, ds, r, hcases⟩ => ?_, fun _ => trivial⟩
          rcases hcases with ⟨_, hm⟩ | ⟨_, t, h, hm⟩ | ⟨_, t, h, hm⟩
          · cases ds with
            | nil => exact hm.1 rfl
            | cons d _ =>
              have happ := hm.2.2.1
              injection happ with hh _
              have hd := hm.2.1 d (by simp)
              rw [← hh] at hd
              rcases hsign with rfl | rfl
              · exact absurd hd not_isDigitSpec_minus
              · exact absurd hd not_isDigitSpec_plus
          · injection h with _ ht
            subst ht
            cases ds with
            | nil => exact hm.1 rfl
            | cons _ _ => have happ := hm.2.2.1; simp at happ
          · injection h with _ ht
            subst ht
            cases ds with
            | nil => exact hm.1 rfl
            | cons _ _ => have happ := hm.2.2.1; simp at happ
        | some v =>
          simp only [toLongSaturatingModel, hhas, List.isEmpty_nil, Bool.and_true, ite_true,
            reduceCtorEq, false_iff, toLongSaturatingSpec]
          intro ⟨sign, ds, ⟨r, hcases⟩, _⟩
          rcases hcases with ⟨_, hm⟩ | ⟨_, t, h, hm⟩ | ⟨_, t, h, hm⟩
          · cases ds with
            | nil => exact hm.1 rfl
            | cons d _ =>
              have happ := hm.2.2.1
              injection happ with hh _
              have hd := hm.2.1 d (by simp)
              rw [← hh] at hd
              rcases hsign with rfl | rfl
              · exact absurd hd not_isDigitSpec_minus
              · exact absurd hd not_isDigitSpec_plus
          · injection h with _ ht
            subst ht
            cases ds with
            | nil => exact hm.1 rfl
            | cons _ _ => have happ := hm.2.2.1; simp at happ
          · injection h with _ ht
            subst ht
            cases ds with
            | nil => exact hm.1 rfl
            | cons _ _ => have happ := hm.2.2.1; simp at happ
      | cons c cs =>
        generalize hkdef : countLeadingDigits (c :: cs) (c :: cs).length = k
        by_cases hk0 : k = 0
        · have hno := helper_digits_none (c :: cs) (hkdef.trans hk0)
          have hnone_spec : ¬ ∃ sign ds, isScannedLongPrefix (b :: c :: cs) sign ds := by
            intro ⟨sign, ds, r, hcases⟩
            rcases hcases with ⟨_, hm⟩ | ⟨_, t, h, hm⟩ | ⟨_, t, h, hm⟩
            · cases ds with
              | nil => exact hm.1 rfl
              | cons d _ =>
                have happ := hm.2.2.1
                injection happ with hh _
                have hd := hm.2.1 d (by simp)
                rw [← hh] at hd
                rcases hsign with rfl | rfl
                · exact absurd hd not_isDigitSpec_minus
                · exact absurd hd not_isDigitSpec_plus
            · injection h with _ ht; subst ht; exact hno ⟨ds, r, hm⟩
            · injection h with _ ht; subst ht; exact hno ⟨ds, r, hm⟩
          cases res with
          | none =>
            dsimp only [toLongSaturatingModel]
            simp only [hhas, List.isEmpty_cons, Bool.and_false, ite_true, Bool.false_eq_true, ite_false]
            rw [hkdef, hk0]
            simp only [beq_self_eq_true, ite_true, toLongSaturatingSpec]
            exact ⟨fun _ => hnone_spec, fun _ => trivial⟩
          | some v =>
            dsimp only [toLongSaturatingModel]
            simp only [hhas, List.isEmpty_cons, Bool.and_false, ite_true, Bool.false_eq_true, ite_false]
            rw [hkdef, hk0]
            simp only [beq_self_eq_true, ite_true, reduceCtorEq, false_iff, toLongSaturatingSpec]
            intro ⟨sign, ds, hsc, _⟩
            exact hnone_spec ⟨sign, ds, hsc⟩
        · have hm : isMaximalDigitPrefix (c :: cs) ((c :: cs).take k) ((c :: cs).drop k) := by
            rw [← hkdef]
            exact countLeadingDigits_full_maximal (c :: cs) (by rw [hkdef]; exact hk0)
          have hk_beq : (k == 0) = false := beq_false_of_ne hk0
          have hdigs : ∀ x ∈ (c :: cs).take k, isDigitSpec x := hm.2.1
          rcases hsign with rfl | rfl
          · have hscan : isScannedLongPrefix (MINUS_BYTE :: c :: cs) (-1) ((c :: cs).take k) :=
              ⟨(c :: cs).drop k, Or.inr (Or.inr ⟨rfl, c :: cs, rfl, hm⟩)⟩
            have hneg : parseLongPrefix ((c :: cs).take k) true 0 =
                if LONG_MIN ≤ -(evalDigits ((c :: cs).take k) : Int) then
                  some (-(evalDigits ((c :: cs).take k) : Int))
                else none := by
              have hp := parseLongPrefix_neg_eq ((c :: cs).take k) 0 hdigs (Int.le_refl 0) hlong_bounds.1
              simp only [Int.zero_mul, Int.zero_sub] at hp
              split
              · next h => exact hp.1 h
              · next h => exact hp.2 (Int.not_le.mp h)
            have hmodel_val : toLongSaturatingModel (MINUS_BYTE :: c :: cs) =
                some (clampLong (-(evalDigits ((c :: cs).take k) : Int))) := by
              dsimp only [toLongSaturatingModel]
              have hmb : (MINUS_BYTE == MINUS_BYTE || MINUS_BYTE == PLUS_BYTE) = true := by decide
              simp only [hmb, List.isEmpty_cons, Bool.and_false, ite_true, Bool.false_eq_true, ite_false]
              rw [hkdef, hk_beq]
              simp only [Bool.false_eq_true, ite_false, hneg, beq_self_eq_true, ite_true]
              by_cases hle : LONG_MIN ≤ -(evalDigits ((c :: cs).take k) : Int)
              · have hle_max : -(evalDigits ((c :: cs).take k) : Int) ≤ LONG_MAX := by
                  have : (0 : Int) ≤ (evalDigits ((c :: cs).take k) : Int) := Int.natCast_nonneg _
                  have : (0 : Int) ≤ LONG_MAX := hlong_bounds.2
                  omega
                simp [hle, clampLong, Int.not_lt.mpr hle, Int.not_lt.mpr hle_max]
              · have hlt : -(evalDigits ((c :: cs).take k) : Int) < LONG_MIN := Int.not_le.mp hle
                simp [hle, clampLong, hlt]
            rw [hmodel_val]
            cases res with
            | none =>
              simp only [reduceCtorEq, false_iff, toLongSaturatingSpec]
              intro hnot; exact hnot ⟨-1, (c :: cs).take k, hscan⟩
            | some v =>
              simp only [Option.some.injEq, toLongSaturatingSpec]
              constructor
              · intro hv
                refine ⟨-1, (c :: cs).take k, hscan, ?_⟩
                simpa using hv.symm
              · rintro ⟨sign, ds, hsc, hv⟩
                have huniq := isScannedLongPrefix_unique hsc hscan
                rcases huniq with ⟨hs, hds⟩
                rw [hs, hds] at hv
                simpa using hv.symm
          · have hscan : isScannedLongPrefix (PLUS_BYTE :: c :: cs) 1 ((c :: cs).take k) :=
              ⟨(c :: cs).drop k, Or.inr (Or.inl ⟨rfl, c :: cs, rfl, hm⟩)⟩
            have hpos : parseLongPrefix ((c :: cs).take k) false 0 =
                if (evalDigits ((c :: cs).take k) : Int) ≤ LONG_MAX then
                  some (evalDigits ((c :: cs).take k) : Int)
                else none := by
              have hp := parseLongPrefix_pos_eq ((c :: cs).take k) 0 hdigs (Int.le_refl 0) hlong_bounds.2
              simp only [Int.zero_mul, Int.zero_add] at hp
              split
              · next h => exact hp.1 h
              · next h => exact hp.2 (Int.not_le.mp h)
            have hneq_pm : (PLUS_BYTE == MINUS_BYTE) = false := by decide
            have hmodel_val : toLongSaturatingModel (PLUS_BYTE :: c :: cs) =
                some (clampLong (evalDigits ((c :: cs).take k) : Int)) := by
              dsimp only [toLongSaturatingModel]
              have hpb : (PLUS_BYTE == MINUS_BYTE || PLUS_BYTE == PLUS_BYTE) = true := by decide
              simp only [hpb, List.isEmpty_cons, Bool.and_false, ite_true, Bool.false_eq_true, ite_false]
              rw [hkdef, hk_beq]
              simp only [Bool.false_eq_true, ite_false, hpos, hneq_pm]
              by_cases hle : (evalDigits ((c :: cs).take k) : Int) ≤ LONG_MAX
              · have hge_min : LONG_MIN ≤ (evalDigits ((c :: cs).take k) : Int) := by
                  have : (0 : Int) ≤ (evalDigits ((c :: cs).take k) : Int) := Int.natCast_nonneg _
                  have : LONG_MIN ≤ 0 := hlong_bounds.1
                  omega
                simp [hle, clampLong, Int.not_lt.mpr hle, Int.not_lt.mpr hge_min]
              · have hgt : (evalDigits ((c :: cs).take k) : Int) > LONG_MAX := Int.not_le.mp hle
                have hge_min : LONG_MIN ≤ (evalDigits ((c :: cs).take k) : Int) := by
                  have : (0 : Int) ≤ (evalDigits ((c :: cs).take k) : Int) := Int.natCast_nonneg _
                  have : LONG_MIN ≤ 0 := hlong_bounds.1
                  omega
                simp [hle, clampLong, hgt, Int.not_lt.mpr hge_min]
            rw [hmodel_val]
            cases res with
            | none =>
              simp only [reduceCtorEq, false_iff, toLongSaturatingSpec]
              intro hnot; exact hnot ⟨1, (c :: cs).take k, hscan⟩
            | some v =>
              simp only [Option.some.injEq, toLongSaturatingSpec]
              constructor
              · intro hv
                refine ⟨1, (c :: cs).take k, hscan, ?_⟩
                simpa using hv.symm
              · rintro ⟨sign, ds, hsc, hv⟩
                have huniq := isScannedLongPrefix_unique hsc hscan
                rcases huniq with ⟨hs, hds⟩
                rw [hs, hds] at hv
                simpa using hv.symm
    · have hnb1 : b ≠ MINUS_BYTE := fun h => hsign (Or.inl h)
      have hnb2 : b ≠ PLUS_BYTE := fun h => hsign (Or.inr h)
      have hhas : (b == MINUS_BYTE || b == PLUS_BYTE) = false := by
        simp [beq_false_of_ne hnb1, beq_false_of_ne hnb2]
      have hneg_b : (b == MINUS_BYTE) = false := beq_false_of_ne hnb1
      generalize hkdef : countLeadingDigits (b :: rest) (b :: rest).length = k
      by_cases hk0 : k = 0
      · have hno := helper_digits_none (b :: rest) (hkdef.trans hk0)
        have hnone_spec : ¬ ∃ sign ds, isScannedLongPrefix (b :: rest) sign ds := by
          intro ⟨sign, ds, r, hcases⟩
          rcases hcases with ⟨_, hm⟩ | ⟨_, t, h, _⟩ | ⟨_, t, h, _⟩
          · exact hno ⟨ds, r, hm⟩
          · injection h with hh _; rw [hh] at hnb2; exact hnb2 rfl
          · injection h with hh _; rw [hh] at hnb1; exact hnb1 rfl
        cases res with
        | none =>
          dsimp only [toLongSaturatingModel]
          simp only [hhas, Bool.false_and, Bool.false_eq_true, ite_false]
          rw [hkdef, hk0]
          simp only [beq_self_eq_true, ite_true, toLongSaturatingSpec]
          exact ⟨fun _ => hnone_spec, fun _ => trivial⟩
        | some v =>
          dsimp only [toLongSaturatingModel]
          simp only [hhas, Bool.false_and, Bool.false_eq_true, ite_false]
          rw [hkdef, hk0]
          simp only [beq_self_eq_true, ite_true, reduceCtorEq, false_iff, toLongSaturatingSpec]
          intro ⟨sign, ds, hsc, _⟩
          exact hnone_spec ⟨sign, ds, hsc⟩
      · have hm : isMaximalDigitPrefix (b :: rest) ((b :: rest).take k) ((b :: rest).drop k) := by
          rw [← hkdef]
          exact countLeadingDigits_full_maximal (b :: rest) (by rw [hkdef]; exact hk0)
        have hk_beq : (k == 0) = false := beq_false_of_ne hk0
        have hscan : isScannedLongPrefix (b :: rest) 1 ((b :: rest).take k) :=
          ⟨(b :: rest).drop k, Or.inl ⟨rfl, hm⟩⟩
        have hdigs : ∀ x ∈ (b :: rest).take k, isDigitSpec x := hm.2.1
        have hpos : parseLongPrefix ((b :: rest).take k) false 0 =
            if (evalDigits ((b :: rest).take k) : Int) ≤ LONG_MAX then
              some (evalDigits ((b :: rest).take k) : Int)
            else none := by
          have hp := parseLongPrefix_pos_eq ((b :: rest).take k) 0 hdigs (Int.le_refl 0) hlong_bounds.2
          simp only [Int.zero_mul, Int.zero_add] at hp
          split
          · next h => exact hp.1 h
          · next h => exact hp.2 (Int.not_le.mp h)
        have hmodel_val : toLongSaturatingModel (b :: rest) =
            some (clampLong (evalDigits ((b :: rest).take k) : Int)) := by
          dsimp only [toLongSaturatingModel]
          simp only [hhas, Bool.false_and, Bool.false_eq_true, ite_false]
          rw [hkdef, hk_beq]
          simp only [Bool.false_eq_true, ite_false, hpos, hneg_b]
          by_cases hle : (evalDigits ((b :: rest).take k) : Int) ≤ LONG_MAX
          · have hge_min : LONG_MIN ≤ (evalDigits ((b :: rest).take k) : Int) := by
              have : (0 : Int) ≤ (evalDigits ((b :: rest).take k) : Int) := Int.natCast_nonneg _
              have : LONG_MIN ≤ 0 := hlong_bounds.1
              omega
            simp [hle, clampLong, Int.not_lt.mpr hle, Int.not_lt.mpr hge_min]
          · have hgt : (evalDigits ((b :: rest).take k) : Int) > LONG_MAX := Int.not_le.mp hle
            have hge_min : LONG_MIN ≤ (evalDigits ((b :: rest).take k) : Int) := by
              have : (0 : Int) ≤ (evalDigits ((b :: rest).take k) : Int) := Int.natCast_nonneg _
              have : LONG_MIN ≤ 0 := hlong_bounds.1
              omega
            simp [hle, clampLong, hgt, Int.not_lt.mpr hge_min]
        rw [hmodel_val]
        cases res with
        | none =>
          simp only [reduceCtorEq, false_iff, toLongSaturatingSpec]
          intro hnot; exact hnot ⟨1, (b :: rest).take k, hscan⟩
        | some v =>
          simp only [Option.some.injEq, toLongSaturatingSpec]
          constructor
          · intro hv
            refine ⟨1, (b :: rest).take k, hscan, ?_⟩
            simpa using hv.symm
          · rintro ⟨sign, ds, hsc, hv⟩
            have huniq := isScannedLongPrefix_unique hsc hscan
            rcases huniq with ⟨hs, hds⟩
            rw [hs, hds] at hv
            simpa using hv.symm

theorem toLongSaturating_exact_and_bounded (bs : List UInt8) {v : Int}
    (h : toLongSaturatingModel bs = some v) :
    (∃ sign ds, isScannedLongPrefix bs sign ds ∧ v = clampLong (sign * (evalDigits ds : Int))) ∧
    LONG_MIN ≤ v ∧ v ≤ LONG_MAX := by
  have hspec := (toLongSaturating_sound_complete bs (some v)).mp h
  rcases hspec with ⟨sign, ds, hsc, hv⟩
  refine ⟨⟨sign, ds, hsc, hv⟩, ?_⟩
  rw [hv]
  simp only [clampLong]
  have horder : LONG_MIN ≤ LONG_MAX := by decide
  split
  · exact ⟨Int.le_refl _, horder⟩
  · next hnotlt =>
    split
    · exact ⟨horder, Int.le_refl _⟩
    · next hnotgt => omega

theorem toLongSaturating_sign_negation (ds : List UInt8)
    (hne : ds ≠ []) (hdig : ∀ b ∈ ds, isDigitSpec b) :
    toLongSaturatingModel (PLUS_BYTE :: ds) = toLongSaturatingModel ds ∧
    toLongSaturatingModel (MINUS_BYTE :: ds) = some (clampLong (-(evalDigits ds : Int))) := by
  have hmax : isMaximalDigitPrefix ds ds [] :=
    ⟨hne, hdig, (List.append_nil ds).symm, fun _ h => by simp at h⟩
  constructor
  · have hplus : toLongSaturatingModel (PLUS_BYTE :: ds) = some (clampLong (1 * (evalDigits ds : Int))) := by
      rw [toLongSaturating_sound_complete]
      exact ⟨1, ds, ⟨[], Or.inr (Or.inl ⟨rfl, ds, rfl, hmax⟩)⟩, rfl⟩
    have hplain : toLongSaturatingModel ds = some (clampLong (1 * (evalDigits ds : Int))) := by
      rw [toLongSaturating_sound_complete]
      exact ⟨1, ds, ⟨[], Or.inl ⟨rfl, hmax⟩⟩, rfl⟩
    rw [hplus, hplain]
  · rw [toLongSaturating_sound_complete]
    refine ⟨-1, ds, ⟨[], Or.inr (Or.inr ⟨rfl, ds, rfl, hmax⟩)⟩, ?_⟩
    simp only [Int.neg_mul, Int.one_mul]

theorem toLongSaturating_exact_when_in_range (bs : List UInt8) (sign : Int) (ds : List UInt8)
    (hscan : isScannedLongPrefix bs sign ds)
    (hmin : LONG_MIN ≤ sign * (evalDigits ds : Int))
    (hmax : sign * (evalDigits ds : Int) ≤ LONG_MAX) :
    toLongSaturatingModel bs = some (sign * (evalDigits ds : Int)) := by
  rw [toLongSaturating_sound_complete]
  refine ⟨sign, ds, hscan, ?_⟩
  simp [clampLong, Int.not_lt.mpr hmin, Int.not_lt.mpr hmax]

theorem toLongSaturating_saturates_above (bs : List UInt8) (sign : Int) (ds : List UInt8)
    (hscan : isScannedLongPrefix bs sign ds)
    (hgt : sign * (evalDigits ds : Int) > LONG_MAX) :
    toLongSaturatingModel bs = some LONG_MAX := by
  rw [toLongSaturating_sound_complete]
  refine ⟨sign, ds, hscan, ?_⟩
  have horder : LONG_MIN ≤ LONG_MAX := by decide
  simp [clampLong, hgt, show ¬ sign * (evalDigits ds : Int) < LONG_MIN by omega]

theorem toLongSaturating_saturates_below (bs : List UInt8) (sign : Int) (ds : List UInt8)
    (hscan : isScannedLongPrefix bs sign ds)
    (hlt : sign * (evalDigits ds : Int) < LONG_MIN) :
    toLongSaturatingModel bs = some LONG_MIN := by
  rw [toLongSaturating_sound_complete]
  refine ⟨sign, ds, hscan, ?_⟩
  simp [clampLong, hlt]

theorem toLongSaturating_rejects_bad_prefix (bs : List UInt8)
    (hbad : bs = [] ∨ bs = [PLUS_BYTE] ∨ bs = [MINUS_BYTE] ∨
      (∃ b rest, bs = b :: rest ∧ b ≠ PLUS_BYTE ∧ b ≠ MINUS_BYTE ∧ ¬ isDigitSpec b) ∨
      (∃ b c rest, bs = b :: c :: rest ∧ (b = PLUS_BYTE ∨ b = MINUS_BYTE) ∧ ¬ isDigitSpec c)) :
    toLongSaturatingModel bs = none := by
  rw [toLongSaturating_sound_complete]
  intro ⟨sign, ds, rest, hcases⟩
  rcases hbad with rfl | rfl | rfl | ⟨b, tl, rfl, hp, hm, hnd⟩ | ⟨b, c, tl, rfl, hbs, hnd⟩
  · rcases hcases with ⟨_, h⟩ | ⟨_, _, h, _⟩ | ⟨_, _, h, _⟩
    · cases ds with | nil => exact h.1 rfl | cons _ _ => have happ := h.2.2.1; simp at happ
    · simp at h
    · simp at h
  · rcases hcases with ⟨_, hm⟩ | ⟨_, r, h, hm⟩ | ⟨_, r, h, hm⟩
    · cases ds with
      | nil => exact hm.1 rfl
      | cons d _ =>
        have happ := hm.2.2.1
        injection happ with hh _
        have hd := hm.2.1 d (by simp)
        rw [← hh] at hd
        exact absurd hd not_isDigitSpec_plus
    · injection h with _ ht; subst ht
      cases ds with | nil => exact hm.1 rfl | cons _ _ => have happ := hm.2.2.1; simp at happ
    · injection h with hh _
      have : PLUS_BYTE ≠ MINUS_BYTE := by decide
      exact absurd hh this
  · rcases hcases with ⟨_, hm⟩ | ⟨_, r, h, hm⟩ | ⟨_, r, h, hm⟩
    · cases ds with
      | nil => exact hm.1 rfl
      | cons d _ =>
        have happ := hm.2.2.1
        injection happ with hh _
        have hd := hm.2.1 d (by simp)
        rw [← hh] at hd
        exact absurd hd not_isDigitSpec_minus
    · injection h with hh _
      have : MINUS_BYTE ≠ PLUS_BYTE := by decide
      exact absurd hh this
    · injection h with _ ht; subst ht
      cases ds with | nil => exact hm.1 rfl | cons _ _ => have happ := hm.2.2.1; simp at happ
  · rcases hcases with ⟨_, hm⟩ | ⟨_, r, h, _⟩ | ⟨_, r, h, _⟩
    · cases ds with
      | nil => exact hm.1 rfl
      | cons d _ =>
        have happ := hm.2.2.1
        injection happ with hh _
        have hd := hm.2.1 d (by simp)
        rw [← hh] at hd
        exact hnd hd
    · injection h with hh _; exact absurd hh hp
    · injection h with hh _; exact absurd hh hm
  · rcases hcases with ⟨_, hm⟩ | ⟨_, r, h, hm⟩ | ⟨_, r, h, hm⟩
    · cases ds with
      | nil => exact hm.1 rfl
      | cons d _ =>
        injection hm.2.2.1 with hh _
        have hd := hm.2.1 d (by simp)
        rw [← hh] at hd
        rcases hbs with rfl | rfl
        · exact absurd hd not_isDigitSpec_plus
        · exact absurd hd not_isDigitSpec_minus
    · injection h with _ ht; subst ht
      cases ds with
      | nil => exact hm.1 rfl
      | cons d _ =>
        injection hm.2.2.1 with hh _
        have hd := hm.2.1 d (by simp)
        rw [← hh] at hd
        exact hnd hd
    · injection h with _ ht; subst ht
      cases ds with
      | nil => exact hm.1 rfl
      | cons d _ =>
        injection hm.2.2.1 with hh _
        have hd := hm.2.1 d (by simp)
        rw [← hh] at hd
        exact hnd hd

theorem toLongSaturating_trailing_ignored (pfx : List UInt8) (c : UInt8) (tail : List UInt8)
    (hnd : ¬ isDigitSpec c) (v : Int) (hv : toLongSaturatingModel pfx = some v) :
    toLongSaturatingModel (pfx ++ c :: tail) = some v := by
  have hspec := (toLongSaturating_sound_complete pfx (some v)).mp hv
  rcases hspec with ⟨sign, ds, ⟨rest, hcases⟩, hval⟩
  rw [toLongSaturating_sound_complete]
  refine ⟨sign, ds, ⟨rest ++ c :: tail, ?_⟩, hval⟩
  rcases hcases with ⟨hs, hm⟩ | ⟨hs, r, hb, hm⟩ | ⟨hs, r, hb, hm⟩
  · left
    refine ⟨hs, hm.1, hm.2.1, ?_, ?_⟩
    · rw [hm.2.2.1, List.append_assoc]
    · intro x hx
      cases rest with
      | nil =>
        simp only [List.nil_append, List.head?_cons, Option.some.injEq] at hx
        subst hx; exact hnd
      | cons y ys =>
        simp only [List.cons_append, List.head?_cons, Option.some.injEq] at hx
        subst hx; exact hm.2.2.2 y rfl
  · right; left
    refine ⟨hs, r ++ c :: tail, by rw [hb]; rfl, hm.1, hm.2.1, ?_, ?_⟩
    · rw [hm.2.2.1, List.append_assoc]
    · intro x hx
      cases rest with
      | nil =>
        simp only [List.nil_append, List.head?_cons, Option.some.injEq] at hx
        subst hx; exact hnd
      | cons y ys =>
        simp only [List.cons_append, List.head?_cons, Option.some.injEq] at hx
        subst hx; exact hm.2.2.2 y rfl
  · right; right
    refine ⟨hs, r ++ c :: tail, by rw [hb]; rfl, hm.1, hm.2.1, ?_, ?_⟩
    · rw [hm.2.2.1, List.append_assoc]
    · intro x hx
      cases rest with
      | nil =>
        simp only [List.nil_append, List.head?_cons, Option.some.injEq] at hx
        subst hx; exact hnd
      | cons y ys =>
        simp only [List.cons_append, List.head?_cons, Option.some.injEq] at hx
        subst hx; exact hm.2.2.2 y rfl

theorem isDecimalInteger_implies_toLongSaturating_some (bs : List UInt8)
    (h : isDecimalIntegerModel bs = true) :
    ∃ v, toLongSaturatingModel bs = some v := by
  have hspec := (isDecimalInteger_sound_complete bs).mp h
  rcases hspec with ⟨hne, hdig⟩ | ⟨ds, ⟨hne, hdig⟩, hcases⟩
  · refine ⟨clampLong (1 * (evalDigits bs : Int)), ?_⟩
    rw [toLongSaturating_sound_complete]
    refine ⟨1, bs, ⟨[], Or.inl ⟨rfl, hne, hdig, (List.append_nil bs).symm, by simp⟩⟩, rfl⟩
  · rcases hcases with rfl | rfl
    · refine ⟨clampLong (1 * (evalDigits ds : Int)), ?_⟩
      rw [toLongSaturating_sound_complete]
      refine ⟨1, ds, ⟨[], Or.inr (Or.inl ⟨rfl, ds, rfl, hne, hdig, (List.append_nil ds).symm, by simp⟩)⟩, rfl⟩
    · refine ⟨clampLong ((-1) * (evalDigits ds : Int)), ?_⟩
      rw [toLongSaturating_sound_complete]
      refine ⟨-1, ds, ⟨[], Or.inr (Or.inr ⟨rfl, ds, rfl, hne, hdig, (List.append_nil ds).symm, by simp⟩)⟩, rfl⟩

-- ============================================================================
-- 8. Conformance Vectors (Curated Adversarial + Bounded Exhaustive)
-- ============================================================================

structure ReadIntVec where
  input : List UInt8
  start : Int
  minDigits : Int
  maxDigits : Int
  expectedOk : Bool
  expectedValue : Int
  expectedNext : Int

structure IsDecimalVec where
  input : List UInt8
  expected : Bool

structure ToLongVec where
  input : List UInt8
  expectedOk : Bool
  expectedValue : Int

def mkReadIntVec (bs : List UInt8) (start minDigits maxDigits : Int) : ReadIntVec :=
  let (ok, v, nxt) := readIntExec bs start minDigits maxDigits
  { input := bs, start := start, minDigits := minDigits, maxDigits := maxDigits,
    expectedOk := ok, expectedValue := v, expectedNext := nxt }

def mkIsDecimalVec (bs : List UInt8) : IsDecimalVec :=
  { input := bs, expected := isDecimalIntegerModel bs }

def mkToLongVec (bs : List UInt8) : ToLongVec :=
  match toLongSaturatingModel bs with
  | some v => { input := bs, expectedOk := true, expectedValue := v }
  | none => { input := bs, expectedOk := false, expectedValue := 0 }

def enumWordsExact (alpha : List UInt8) : Nat → List (List UInt8)
  | 0 => [[]]
  | n + 1 =>
    let shorter := enumWordsExact alpha n
    shorter.flatMap (fun w => alpha.map (fun b => b :: w))

def enumWordsUpTo (alpha : List UInt8) (maxLen : Nat) : List (List UInt8) :=
  (List.range (maxLen + 1)).flatMap (enumWordsExact alpha)

def curatedReadIntCases : List (List UInt8 × Int × Int × Int) :=
  [ (bytesOf "", 0, 1, 2)
  , (bytesOf "", -1, 1, 2)
  , (bytesOf "", -1, 0, 2)
  , (bytesOf "123", -1, 0, 2)
  , (bytesOf "123", -5, 1, 2)
  , (bytesOf "", 0, 0, 2)
  , (bytesOf "", 0, 0, 0)
  , (bytesOf "", 0, 1, 0)
  , (bytesOf "", 0, 1, -1)
  , (bytesOf "", 1, 0, 2)
  , (bytesOf "", 1, 1, 2)
  , (bytesOf "2026-11-28", 0, 1, 6)
  , (bytesOf "2026-11-28", 0, 4, 4)
  , (bytesOf "2026-11-28", 0, 5, 6)
  , (bytesOf "2026-11-28", 4, 1, 2)
  , (bytesOf "2026-11-28", 4, 0, 2)
  , (bytesOf "2026-11-28", 5, 1, 2)
  , (bytesOf "2026-11-28", 8, 1, 2)
  , (bytesOf "2026-11-28", 10, 1, 2)
  , (bytesOf "2026-11-28", 10, 0, 2)
  , (bytesOf "2026-11-28", 12, 0, 2)
  , (bytesOf "1234", 0, 3, 2)
  , (bytesOf "1234", 0, 1, 0)
  , (bytesOf "1234", 0, 0, 0)
  , (bytesOf "1234", 0, 0, -5)
  , (bytesOf "1234", 0, -1, 2)
  , (bytesOf "1234", 0, -2147483648, 2147483647)
  , (bytesOf "", 0, -2147483648, 2147483647)
  , (bytesOf "1234", 0, 1, -2147483648)
  , (bytesOf "-5", 0, 1, 2)
  , (bytesOf "-5", 0, 0, 2)
  , (bytesOf "+5", 0, 1, 2)
  , (bytesOf " 5", 0, 1, 2)
  , (bytesOf "\t5", 0, 1, 2)
  , ([0, 53], 0, 1, 2)
  , ([0, 53], 1, 1, 2)
  , ([127, 53], 0, 1, 2)
  , ([128, 53], 0, 1, 2)
  , ([255, 53], 0, 1, 2)
  , (bytesOf "0x10", 0, 1, 4)
  , (bytesOf "0X10", 0, 1, 4)
  , (bytesOf "0b10", 0, 1, 4)
  , (bytesOf "0B10", 0, 1, 4)
  , (bytesOf "0o10", 0, 1, 4)
  , (bytesOf "0O10", 0, 1, 4)
  , (bytesOf "0x10", 0, 2, 4)
  , (bytesOf "0", 0, 1, 1)
  , (bytesOf "00", 0, 1, 2)
  , (bytesOf "007", 0, 1, 3)
  , (bytesOf "00000000000000000005", 0, 1, 20)
  , (bytesOf "2147483647", 0, 1, 10)
  , (bytesOf "2147483647", 0, 1, 9)
  , (bytesOf "2147483648", 0, 1, 10)
  , (bytesOf "2147483650", 0, 1, 10)
  , (bytesOf "2147483648", 0, 1, 9)
  , (bytesOf "9999999999", 0, 1, 10)
  , (bytesOf "02147483647", 0, 1, 11)
  , (bytesOf "02147483648", 0, 1, 11)
  , (bytesOf "4294967295", 0, 1, 10)
  , (bytesOf "4294967296", 0, 1, 10)
  , (bytesOf "12345678901", 0, 1, 10)
  , (bytesOf "/0:", 1, 1, 2)
  , (bytesOf "/0:", 0, 1, 2)
  , (bytesOf "/0:", 2, 1, 2)
  ]

def readIntExhaustiveAlpha : List UInt8 := [48, 57, 120, 45, 43, 32, 9, 0]

def readIntVectors : List ReadIntVec :=
  let curated := curatedReadIntCases.map (fun (bs, s, mn, mx) => mkReadIntVec bs s mn mx)
  let words := enumWordsUpTo readIntExhaustiveAlpha 3
  let exh0 := words.map (fun w => mkReadIntVec w 0 1 2)
  let exh1 := words.map (fun w => mkReadIntVec w 1 1 2)
  curated ++ exh0 ++ exh1

def curatedIsDecimalCases : List (List UInt8) :=
  [ bytesOf ""
  , bytesOf "-"
  , bytesOf "+"
  , bytesOf "--"
  , bytesOf "++"
  , bytesOf "+-"
  , bytesOf "-+"
  , bytesOf "0"
  , bytesOf "+0"
  , bytesOf "-0"
  , bytesOf "00"
  , bytesOf "-00"
  , bytesOf "+007"
  , bytesOf "1234567890"
  , bytesOf "-9223372036854775808"
  , bytesOf "9223372036854775807"
  , bytesOf "+9223372036854775807"
  , bytesOf "-9223372036854775809"
  , bytesOf "99999999999999999999999999999"
  , bytesOf " 1"
  , bytesOf "1 "
  , bytesOf "\t1"
  , bytesOf "1\t"
  , bytesOf "\n1"
  , bytesOf "1\n"
  , bytesOf "\r1"
  , bytesOf "1\r"
  , [11, 49]
  , [12, 49]
  , bytesOf "+ 1"
  , bytesOf "- 1"
  , bytesOf " "
  , bytesOf "0x10"
  , bytesOf "0X10"
  , bytesOf "+0x1"
  , bytesOf "-0x1"
  , bytesOf "0b10"
  , bytesOf "0B10"
  , bytesOf "+0b1"
  , bytesOf "0o10"
  , bytesOf "0O10"
  , bytesOf "-0o7"
  , bytesOf "1_000"
  , bytesOf "1.0"
  , bytesOf ".5"
  , bytesOf "1e5"
  , bytesOf "1."
  , [0]
  , [0, 49]
  , [49, 0]
  , [49, 0, 50]
  , [49, 128, 50]
  , [45, 49, 0]
  , [127]
  , [128]
  , [255]
  , [47]
  , [58]
  ]

def isDecimalExhaustiveAlpha : List UInt8 := [48, 53, 43, 45, 32, 120, 0]

def isDecimalVectors : List IsDecimalVec :=
  let curated := curatedIsDecimalCases.map mkIsDecimalVec
  let exh := (enumWordsUpTo isDecimalExhaustiveAlpha 3).map mkIsDecimalVec
  curated ++ exh

def curatedToLongCases : List (List UInt8) :=
  [ bytesOf ""
  , bytesOf "-"
  , bytesOf "+"
  , bytesOf "--"
  , bytesOf "++"
  , bytesOf "+-"
  , bytesOf "-+"
  , bytesOf "x"
  , bytesOf "-x"
  , bytesOf "+x"
  , bytesOf " 1"
  , bytesOf " 42"
  , bytesOf "\t42"
  , bytesOf "\n42"
  , bytesOf "\r42"
  , bytesOf "+ 1"
  , bytesOf "- 1"
  , [0, 49]
  , [255, 49]
  , bytesOf "/1"
  , bytesOf ":1"
  , bytesOf "0"
  , bytesOf "+0"
  , bytesOf "-0"
  , bytesOf "000"
  , bytesOf "-000"
  , bytesOf "+007"
  , bytesOf "42"
  , bytesOf "42 "
  , bytesOf "-42\t"
  , bytesOf "123\n"
  , bytesOf "+42"
  , bytesOf "-42"
  , bytesOf "12abc"
  , bytesOf "-12abc"
  , bytesOf "+12abc"
  , bytesOf "0x10"
  , bytesOf "-0x10"
  , bytesOf "0b11"
  , bytesOf "0o77"
  , bytesOf "123 456"
  , [57, 57, 0, 49]
  , bytesOf "42.9"
  , bytesOf "1_000"
  , bytesOf "7-8"
  , bytesOf "9223372036854775806"
  , bytesOf "9223372036854775807"
  , bytesOf "+9223372036854775807"
  , bytesOf "0009223372036854775807"
  , bytesOf "+0009223372036854775807"
  , bytesOf "9223372036854775808"
  , bytesOf "+9223372036854775808"
  , bytesOf "+0009223372036854775808"
  , bytesOf "9223372036854775810"
  , bytesOf "92233720368547758079"
  , bytesOf "99999999999999999999"
  , bytesOf "999999999999999999999999999999abc"
  , bytesOf "18446744073709551615"
  , bytesOf "18446744073709551616"
  , bytesOf "-9223372036854775807"
  , bytesOf "-9223372036854775808"
  , bytesOf "-0009223372036854775808"
  , bytesOf "-9223372036854775809"
  , bytesOf "-0009223372036854775809"
  , bytesOf "-92233720368547758080"
  , bytesOf "-99999999999999999999"
  , bytesOf "-99999999999999999999xyz"
  , bytesOf "9223372036854775808xyz"
  , bytesOf "-9223372036854775809xyz"
  , bytesOf "9223372036854775807xyz"
  , bytesOf "-9223372036854775808xyz"
  , bytesOf "922337203685477580"
  , bytesOf "-922337203685477580"
  ]

def toLongExhaustiveAlpha : List UInt8 := [48, 57, 43, 45, 32, 120, 0]

def toLongVectors : List ToLongVec :=
  let curated := curatedToLongCases.map mkToLongVec
  let exh := (enumWordsUpTo toLongExhaustiveAlpha 3).map mkToLongVec
  curated ++ exh

-- ============================================================================
-- 9. C3 Conformance Test Code Generator
-- ============================================================================

def c3Int (i : Int) : String :=
  if i == -2147483648 then "(-2147483647 - 1)" else toString i

def emitReadIntEntry (v : ReadIntVec) : String :=
  "\t{ .input = " ++ c3Bytes v.input ++
  ", .start = " ++ toString v.start ++
  ", .min_digits = " ++ c3Int v.minDigits ++
  ", .max_digits = " ++ c3Int v.maxDigits ++
  ", .expected_ok = " ++ c3Bool v.expectedOk ++
  ", .expected_value = " ++ toString v.expectedValue ++
  ", .expected_next = " ++ toString v.expectedNext ++ " },"

def emitIsDecimalEntry (v : IsDecimalVec) : String :=
  "\t{ .input = " ++ c3Bytes v.input ++
  ", .expected = " ++ c3Bool v.expected ++ " },"

def emitToLongEntry (v : ToLongVec) : String :=
  "\t{ .input = " ++ c3Bytes v.input ++
  ", .expected_ok = " ++ c3Bool v.expectedOk ++
  ", .expected_value = " ++ c3Long v.expectedValue ++ " },"

def c3ConformanceSource : String :=
  String.intercalate "\n"
    [ "module sql;"
    , ""
    , "struct LeanIntegersReadIntVector"
    , "{"
    , "\tString input;"
    , "\tsz start;"
    , "\tint min_digits;"
    , "\tint max_digits;"
    , "\tbool expected_ok;"
    , "\tint expected_value;"
    , "\tsz expected_next;"
    , "}"
    , ""
    , "struct LeanIntegersIsDecimalVector"
    , "{"
    , "\tString input;"
    , "\tbool expected;"
    , "}"
    , ""
    , "struct LeanIntegersToLongVector"
    , "{"
    , "\tString input;"
    , "\tbool expected_ok;"
    , "\tlong expected_value;"
    , "}"
    , ""
    , "const LeanIntegersReadIntVector[] LEAN_INTEGERS_READ_INT_VECTORS = {"
    , String.intercalate "\n" (readIntVectors.map emitReadIntEntry)
    , "};"
    , ""
    , "const LeanIntegersIsDecimalVector[] LEAN_INTEGERS_IS_DECIMAL_VECTORS = {"
    , String.intercalate "\n" (isDecimalVectors.map emitIsDecimalEntry)
    , "};"
    , ""
    , "const LeanIntegersToLongVector[] LEAN_INTEGERS_TO_LONG_VECTORS = {"
    , String.intercalate "\n" (toLongVectors.map emitToLongEntry)
    , "};"
    , ""
    , "fn void test_lean_integers_read_int_conformance() @test"
    , "{"
    , "\tforeach (idx, vec : LEAN_INTEGERS_READ_INT_VECTORS)"
    , "\t{"
    , "\t\tsz pos = vec.start;"
    , "\t\tint? res = read_int(vec.input, &pos, vec.min_digits, vec.max_digits);"
    , "\t\tif (vec.expected_ok)"
    , "\t\t{"
    , "\t\t\tif (try val = res)"
    , "\t\t\t{"
    , "\t\t\t\tassert(val == vec.expected_value, \"read_int vector %d value mismatch: got %d, expected %d\", idx, val, vec.expected_value);"
    , "\t\t\t\tassert(pos == vec.expected_next, \"read_int vector %d cursor mismatch: got %d, expected %d\", idx, pos, vec.expected_next);"
    , "\t\t\t}"
    , "\t\t\telse"
    , "\t\t\t{"
    , "\t\t\t\tassert(false, \"read_int vector %d expected ok\", idx);"
    , "\t\t\t}"
    , "\t\t}"
    , "\t\telse"
    , "\t\t{"
    , "\t\t\tif (catch err = res)"
    , "\t\t\t{"
    , "\t\t\t\tassert(err == PARSE_ERROR, \"read_int vector %d unexpected fault: %s\", idx, err);"
    , "\t\t\t\tassert(pos == vec.start, \"read_int vector %d mutated cursor on failure\", idx);"
    , "\t\t\t}"
    , "\t\t\telse"
    , "\t\t\t{"
    , "\t\t\t\tassert(false, \"read_int vector %d expected PARSE_ERROR\", idx);"
    , "\t\t\t}"
    , "\t\t}"
    , "\t}"
    , "}"
    , ""
    , "fn void test_lean_integers_is_decimal_integer_conformance() @test"
    , "{"
    , "\tforeach (idx, vec : LEAN_INTEGERS_IS_DECIMAL_VECTORS)"
    , "\t{"
    , "\t\tbool res = is_decimal_integer(vec.input);"
    , "\t\tassert(res == vec.expected, \"is_decimal_integer vector %d mismatch\", idx);"
    , "\t}"
    , "}"
    , ""
    , "fn void test_lean_integers_to_long_saturating_conformance() @test"
    , "{"
    , "\tforeach (idx, vec : LEAN_INTEGERS_TO_LONG_VECTORS)"
    , "\t{"
    , "\t\tlong? res = to_long_saturating(vec.input);"
    , "\t\tif (vec.expected_ok)"
    , "\t\t{"
    , "\t\t\tif (try val = res)"
    , "\t\t\t{"
    , "\t\t\t\tassert(val == vec.expected_value, \"to_long_saturating vector %d value mismatch: got %d, expected %d\", idx, val, vec.expected_value);"
    , "\t\t\t}"
    , "\t\t\telse"
    , "\t\t\t{"
    , "\t\t\t\tassert(false, \"to_long_saturating vector %d expected ok\", idx);"
    , "\t\t\t}"
    , "\t\t}"
    , "\t\telse"
    , "\t\t{"
    , "\t\t\tif (catch err = res)"
    , "\t\t\t{"
    , "\t\t\t\tassert(err == PARSE_ERROR, \"to_long_saturating vector %d unexpected fault: %s\", idx, err);"
    , "\t\t\t}"
    , "\t\t\telse"
    , "\t\t\t{"
    , "\t\t\t\tassert(false, \"to_long_saturating vector %d expected PARSE_ERROR\", idx);"
    , "\t\t\t}"
    , "\t\t}"
    , "\t}"
    , "}"
    , ""
    ]

def generated : List (String × String) :=
  [("lean_integers_conformance_test.c3", c3ConformanceSource)]

end SqlSpec.Integers
