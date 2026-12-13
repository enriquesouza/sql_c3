import SqlSpec.Emit

namespace SqlSpec.Timestamps

open SqlSpec.Emit

/-!
  Section 1: Executable Model (mirrors src/sql/text.c3 `days_in_month` and `parse_timestamp`)
-/

def isDigitByte (b : UInt8) : Bool :=
  48 ≤ b.toNat && b.toNat ≤ 57

def takeDigits : List UInt8 → Nat → List UInt8
  | _, 0 => []
  | [], _ + 1 => []
  | b :: bs, n + 1 =>
    if isDigitByte b then b :: takeDigits bs n else []

def takeAllDigits : List UInt8 → List UInt8 × List UInt8
  | [] => ([], [])
  | b :: bs =>
    if isDigitByte b then
      let (ds, rest) := takeAllDigits bs
      (b :: ds, rest)
    else
      ([], b :: bs)

def digitsToNat (ds : List UInt8) : Nat :=
  ds.foldl (fun acc b => acc * 10 + (b.toNat - 48)) 0

def readInt (bs : List UInt8) (minDigits maxDigits : Nat) : Option (Int × List UInt8) :=
  let ds := takeDigits bs maxDigits
  if ds.length < minDigits then
    none
  else if ds.length == 0 then
    some (0, bs)
  else
    some ((digitsToNat ds : Int), bs.drop ds.length)

def isLeapYear (year : Int) : Bool :=
  (year % 4 == 0 && year % 100 != 0) || year % 400 == 0

def monthBaseDays (month : Int) : Int :=
  if month == 1 then 31
  else if month == 2 then 28
  else if month == 3 then 31
  else if month == 4 then 30
  else if month == 5 then 31
  else if month == 6 then 30
  else if month == 7 then 31
  else if month == 8 then 31
  else if month == 9 then 30
  else if month == 10 then 31
  else if month == 11 then 30
  else if month == 12 then 31
  else 0

def daysInMonth (year month : Int) : Int :=
  if month == 2 && isLeapYear year then 29 else monthBaseDays month

structure ParsedTimestamp where
  year : Int
  month : Int
  day : Int
  hour : Int
  minute : Int
  sec : Int
  usec : Int
  tzSeconds : Option Int
  deriving DecidableEq, Repr

def pow10 : Nat → Nat
  | 0 => 1
  | n + 1 => 10 * pow10 n

def parseFraction (bs : List UInt8) : Option (Int × List UInt8) :=
  match bs with
  | b :: rest =>
    if b == 46 then
      let (ds, after) := takeAllDigits rest
      if ds.length == 0 then
        none
      else
        let used := ds.take 6
        let val := digitsToNat used
        let scaled := val * pow10 (6 - used.length)
        some ((scaled : Int), after)
    else
      some (0, b :: rest)
  | [] => some (0, [])

def parseTimePart (bs : List UInt8) : Option (Bool × Int × Int × Int × Int × List UInt8) :=
  match bs with
  | [] => some (false, 0, 0, 0, 0, [])
  | sep :: rest1 =>
    if sep != 32 && sep != 84 then
      none
    else do
      let (hour, rest2) ← readInt rest1 1 2
      match rest2 with
      | c1 :: rest3 =>
        if c1 != 58 then
          none
        else do
          let (minute, rest4) ← readInt rest3 1 2
          match rest4 with
          | c2 :: rest5 =>
            if c2 != 58 then
              none
            else do
              let (sec, rest6) ← readInt rest5 1 2
              let (usec, rest7) ← parseFraction rest6
              some (true, hour, minute, sec, usec, rest7)
          | [] => none
      | [] => none

def parseTzSuffix (hasTime : Bool) (bs : List UInt8) : Option (Option Int × List UInt8) :=
  match bs with
  | [] => some (none, [])
  | b :: rest1 =>
    if hasTime && (b == 90 || b == 122) then
      some (some 0, rest1)
    else if b != 43 && b != 45 then
      none
    else do
      let sign : Int := if b == 45 then -1 else 1
      let (tzH, rest2) ← readInt rest1 1 2
      let (tzM, tzS, restFinal) ←
        match rest2 with
        | c1 :: rest3 =>
          if c1 == 58 then do
            let (m, rest4) ← readInt rest3 2 2
            match rest4 with
            | c2 :: rest5 =>
              if c2 == 58 then do
                let (s, rest6) ← readInt rest5 2 2
                pure (m, s, rest6)
              else
                pure (m, 0, c2 :: rest5)
            | [] => pure (m, 0, [])
          else
            pure (0, 0, c1 :: rest3)
        | [] => pure (0, 0, [])
      if tzM > 59 || tzS > 59 then
        none
      else
        let offset := sign * (tzH * 3600 + tzM * 60 + tzS)
        if offset < -43200 || offset > 50400 then
          none
        else
          some (some offset, restFinal)

def splitYearSign (bs : List UInt8) : Bool × List UInt8 :=
  match bs with
  | b :: r =>
    if b == 45 then (true, r)
    else if b == 43 then (false, r)
    else (false, b :: r)
  | [] => (false, [])

def parseTimestamp (bs : List UInt8) : Option ParsedTimestamp := do
  let (negYear, rest1) := splitYearSign bs
  let (rawYear, rest2) ← readInt rest1 1 6
  let rest3 ←
    match rest2 with
    | b :: r => if b == 45 then some r else none
    | [] => none
  let (month, rest4) ← readInt rest3 1 2
  let rest5 ←
    match rest4 with
    | b :: r => if b == 45 then some r else none
    | [] => none
  let (day, rest6) ← readInt rest5 1 2
  let year := if negYear then -rawYear else rawYear
  if year < -9999 || year > 9999 then
    none
  else do
    let (hasTime, hour, minute, sec, usec, rest7) ← parseTimePart rest6
    let (tzSeconds, rest8) ← parseTzSuffix hasTime rest7
    if !rest8.isEmpty then
      none
    else if month < 1 || month > 12 || day < 1 || day > daysInMonth year month then
      none
    else if hour > 23 || minute > 59 || sec > 59 then
      none
    else
      some {
        year := year
        month := month
        day := day
        hour := hour
        minute := minute
        sec := sec
        usec := usec
        tzSeconds := tzSeconds
      }

structure DateTimeVal where
  year : Int
  month : Int
  day : Int
  hour : Int
  minute : Int
  sec : Int
  usec : Int
  weekday : Int
  yearDay : Int
  time : Int
  deriving DecidableEq, Repr

structure TzDateTimeVal where
  wall : DateTimeVal
  gmtOffset : Int
  utcTime : Int
  deriving DecidableEq, Repr

def daysFromCivil (year month day : Int) : Int :=
  let y := if month ≤ 2 then year - 1 else year
  let era := y / 400
  let yoe := y - era * 400
  let mAdj := if month > 2 then month - 3 else month + 9
  let doy := (153 * mAdj + 2) / 5 + day - 1
  let doe := yoe * 365 + yoe / 4 - yoe / 100 + doy
  era * 146097 + doe - 719468

def yearDayOf (year month day : Int) : Int :=
  let leapAdj : Int := if month > 2 && isLeapYear year then 1 else 0
  let base : Int :=
    if month == 1 then 0
    else if month == 2 then 31
    else if month == 3 then 59
    else if month == 4 then 90
    else if month == 5 then 120
    else if month == 6 then 151
    else if month == 7 then 181
    else if month == 8 then 212
    else if month == 9 then 243
    else if month == 10 then 273
    else if month == 11 then 304
    else if month == 12 then 334
    else 0
  base + leapAdj + (day - 1)

def buildDateTime (pt : ParsedTimestamp) : DateTimeVal :=
  let days := daysFromCivil pt.year pt.month pt.day
  let secs := days * 86400 + pt.hour * 3600 + pt.minute * 60 + pt.sec
  let t := secs * 1000000 + pt.usec
  let wday := (days + 3) % 7
  {
    year := pt.year
    month := pt.month
    day := pt.day
    hour := pt.hour
    minute := pt.minute
    sec := pt.sec
    usec := pt.usec
    weekday := wday
    yearDay := yearDayOf pt.year pt.month pt.day
    time := t
  }

def setTimeFloor (t : Int) : Int × Int :=
  (t / 1000000, t % 1000000)

def withGmtOffset (dt : DateTimeVal) (off : Int) : TzDateTimeVal :=
  { wall := dt, gmtOffset := off, utcTime := dt.time - off * 1000000 }

/-!
  Section 2: Declarative Specifications (independent of imperative loops)
-/

def IsGregorianLeapYear (year : Int) : Prop :=
  (4 ∣ year ∧ ¬ (100 ∣ year)) ∨ (400 ∣ year)

def SpecDaysInMonth (year month d : Int) : Prop :=
  (1 ≤ month ∧ month ≤ 12) ∧
  ((month = 1 ∨ month = 3 ∨ month = 5 ∨ month = 7 ∨ month = 8 ∨ month = 10 ∨ month = 12) → d = 31) ∧
  ((month = 4 ∨ month = 6 ∨ month = 9 ∨ month = 11) → d = 30) ∧
  (month = 2 → (IsGregorianLeapYear year → d = 29) ∧ (¬ IsGregorianLeapYear year → d = 28))

def IsAllowedTimestampByte (b : UInt8) : Prop :=
  (48 ≤ b.toNat ∧ b.toNat ≤ 57) ∨
  b = 43 ∨ b = 45 ∨ b = 32 ∨ b = 84 ∨ b = 58 ∨ b = 46 ∨ b = 90 ∨ b = 122

def AllDigits (ds : List UInt8) : Prop :=
  ∀ b ∈ ds, 48 ≤ b.toNat ∧ b.toNat ≤ 57

def DigitField (ds : List UInt8) (minLen maxLen : Nat) (n : Int) : Prop :=
  minLen ≤ ds.length ∧ ds.length ≤ maxLen ∧ AllDigits ds ∧ n = (digitsToNat ds : Int)

def TimestampInvariant (pt : ParsedTimestamp) : Prop :=
  -9999 ≤ pt.year ∧ pt.year ≤ 9999 ∧
  1 ≤ pt.month ∧ pt.month ≤ 12 ∧
  1 ≤ pt.day ∧ pt.day ≤ daysInMonth pt.year pt.month ∧ pt.day ≤ 31 ∧
  0 ≤ pt.hour ∧ pt.hour ≤ 23 ∧
  0 ≤ pt.minute ∧ pt.minute ≤ 59 ∧
  0 ≤ pt.sec ∧ pt.sec ≤ 59 ∧
  0 ≤ pt.usec ∧ pt.usec ≤ 999999 ∧
  (∀ off, pt.tzSeconds = some off → -43200 ≤ off ∧ off ≤ 50400)

inductive SpecYearSign : List UInt8 → Bool → Prop
  | none : SpecYearSign [] false
  | plus : SpecYearSign [43] false
  | minus : SpecYearSign [45] true

inductive SpecFraction : List UInt8 → Int → Prop
  | empty : SpecFraction [] 0
  | frac (ds : List UInt8) :
      1 ≤ ds.length → AllDigits ds →
      SpecFraction (46 :: ds) ((digitsToNat (ds.take 6) : Int) * (pow10 (6 - min ds.length 6) : Int))

inductive SpecOffsetMinSec : List UInt8 → Int → Int → Prop
  | none : SpecOffsetMinSec [] 0 0
  | mins (mBytes : List UInt8) (m : Int) :
      DigitField mBytes 2 2 m → m ≤ 59 →
      SpecOffsetMinSec (58 :: mBytes) m 0
  | minsSecs (mBytes sBytes : List UInt8) (m s : Int) :
      DigitField mBytes 2 2 m → DigitField sBytes 2 2 s → m ≤ 59 → s ≤ 59 →
      SpecOffsetMinSec (58 :: (mBytes ++ 58 :: sBytes)) m s

inductive SpecOffset : List UInt8 → Option Int → Prop
  | none : SpecOffset [] none
  | some (signB : UInt8) (hBytes msBytes : List UInt8) (sign h m s off : Int) :
      (signB = 43 ∨ signB = 45) →
      sign = (if signB = 45 then -1 else 1) →
      DigitField hBytes 1 2 h →
      SpecOffsetMinSec msBytes m s →
      off = sign * (h * 3600 + m * 60 + s) →
      -43200 ≤ off → off ≤ 50400 →
      SpecOffset (signB :: (hBytes ++ msBytes)) (some off)

inductive SpecTz : Bool → List UInt8 → Option Int → Prop
  | none (hasTime : Bool) : SpecTz hasTime [] none
  | upperZ : SpecTz true [90] (some 0)
  | lowerZ : SpecTz true [122] (some 0)
  | offset (offBytes : List UInt8) (off : Int) :
      SpecOffset offBytes (some off) →
      SpecTz true offBytes (some off)

inductive SpecTimeAndTz : List UInt8 → Int → Int → Int → Int → Option Int → Prop
  | dateOnly : SpecTimeAndTz [] 0 0 0 0 none
  | withTime (sep : UInt8) (hBytes mBytes sBytes fracBytes tzBytes : List UInt8)
      (h m s u : Int) (tz : Option Int) :
      (sep = 32 ∨ sep = 84) →
      DigitField hBytes 1 2 h →
      DigitField mBytes 1 2 m →
      DigitField sBytes 1 2 s →
      SpecFraction fracBytes u →
      SpecTz true tzBytes tz →
      SpecTimeAndTz
        (sep :: (hBytes ++ [58] ++ mBytes ++ [58] ++ sBytes ++ fracBytes ++ tzBytes))
        h m s u tz

def MatchesTimestampGrammar (bs : List UInt8) (pt : ParsedTimestamp) : Prop :=
  ∃ signBytes yBytes mBytes dBytes tailBytes neg rawY,
    bs = signBytes ++ yBytes ++ [45] ++ mBytes ++ [45] ++ dBytes ++ tailBytes ∧
    SpecYearSign signBytes neg ∧
    DigitField yBytes 1 6 rawY ∧
    pt.year = (if neg then -rawY else rawY) ∧
    DigitField mBytes 1 2 pt.month ∧
    DigitField dBytes 1 2 pt.day ∧
    SpecTimeAndTz tailBytes pt.hour pt.minute pt.sec pt.usec pt.tzSeconds ∧
    TimestampInvariant pt

/-!
  Section 3: Helper Lemmas & Theorems
-/

theorem isDigitByte_iff (b : UInt8) :
    isDigitByte b = true ↔ 48 ≤ b.toNat ∧ b.toNat ≤ 57 := by
  simp [isDigitByte]

theorem allDigits_allowed {ds : List UInt8} (h : AllDigits ds) :
    ∀ b ∈ ds, IsAllowedTimestampByte b :=
  fun b hb => Or.inl (h b hb)

theorem takeDigits_all_digits :
    ∀ (bs : List UInt8) (n : Nat), AllDigits (takeDigits bs n)
  | _, 0 => fun _ h => by simp [takeDigits] at h
  | [], _ + 1 => fun _ h => by simp [takeDigits] at h
  | b :: bs, n + 1 => by
    intro x hx
    unfold takeDigits at hx
    split at hx
    · rename_i hdig
      simp only [List.mem_cons] at hx
      rcases hx with rfl | hx
      · exact (isDigitByte_iff x).mp hdig
      · exact takeDigits_all_digits bs n x hx
    · simp at hx

theorem takeDigits_length_le :
    ∀ (bs : List UInt8) (n : Nat),
      (takeDigits bs n).length ≤ n ∧ (takeDigits bs n).length ≤ bs.length
  | _, 0 => by simp [takeDigits]
  | [], _ + 1 => by simp [takeDigits]
  | b :: bs, n + 1 => by
    unfold takeDigits
    split
    · have ih := takeDigits_length_le bs n
      simp only [List.length_cons]
      omega
    · simp

theorem takeDigits_eq_take :
    ∀ (bs : List UInt8) (n : Nat),
      takeDigits bs n = bs.take (takeDigits bs n).length
  | _, 0 => by simp [takeDigits]
  | [], _ + 1 => by simp [takeDigits]
  | b :: bs, n + 1 => by
    unfold takeDigits
    split
    · simp only [List.length_cons, List.take_succ_cons]
      exact congrArg (b :: ·) (takeDigits_eq_take bs n)
    · simp

theorem takeDigits_append_stop :
    ∀ (ds rest : List UInt8) (n : Nat),
      ds.length ≤ n →
      AllDigits ds →
      (∀ b r, rest = b :: r → isDigitByte b = false) →
      takeDigits (ds ++ rest) n = ds
  | [], rest, 0, _, _, _ => by simp [takeDigits]
  | [], [], n + 1, _, _, _ => by simp [takeDigits]
  | [], b :: r, n + 1, _, _, hstop => by
    have hb := hstop b r rfl
    simp [takeDigits, hb]
  | d :: ds, rest, n + 1, hlen, hdig, hstop => by
    have hd : isDigitByte d = true := (isDigitByte_iff d).mpr (hdig d (by simp))
    have hds : AllDigits ds := fun x hx => hdig x (by simp [hx])
    simp only [List.length_cons] at hlen
    simp only [List.cons_append, takeDigits, hd, ite_true]
    exact congrArg (d :: ·) (takeDigits_append_stop ds rest n (by omega) hds hstop)

theorem takeAllDigits_spec :
    ∀ (bs ds rest : List UInt8),
      takeAllDigits bs = (ds, rest) →
      AllDigits ds ∧ bs = ds ++ rest ∧ (∀ b r, rest = b :: r → isDigitByte b = false)
  | [], ds, rest, h => by
    simp only [takeAllDigits, Prod.mk.injEq] at h
    rcases h with ⟨rfl, rfl⟩
    exact ⟨fun _ hx => by simp at hx, rfl, fun _ _ hx => by simp at hx⟩
  | b :: bs, ds, rest, h => by
    unfold takeAllDigits at h
    split at h
    · rename_i hdig
      cases hrec : takeAllDigits bs with
      | mk ds' rest' =>
        rw [hrec] at h
        simp only [Prod.mk.injEq] at h
        rcases h with ⟨rfl, rfl⟩
        have ih := takeAllDigits_spec bs ds' rest' hrec
        refine ⟨?_, ?_, ih.2.2⟩
        · intro x hx
          simp only [List.mem_cons] at hx
          rcases hx with rfl | hx
          · exact (isDigitByte_iff x).mp hdig
          · exact ih.1 x hx
        · simp [ih.2.1]
    · rename_i hndig
      simp only [Prod.mk.injEq] at h
      rcases h with ⟨rfl, rfl⟩
      refine ⟨fun _ hx => by simp at hx, rfl, ?_⟩
      intro b' r' hEq
      cases hEq
      simpa using hndig

theorem takeAllDigits_append_stop :
    ∀ (ds rest : List UInt8),
      AllDigits ds →
      (∀ b r, rest = b :: r → isDigitByte b = false) →
      takeAllDigits (ds ++ rest) = (ds, rest)
  | [], [], _, _ => by simp [takeAllDigits]
  | [], b :: r, _, hstop => by
    have hb := hstop b r rfl
    simp [takeAllDigits, hb]
  | d :: ds, rest, hdig, hstop => by
    have hd : isDigitByte d = true := (isDigitByte_iff d).mpr (hdig d (by simp))
    have hds : AllDigits ds := fun x hx => hdig x (by simp [hx])
    simp only [List.cons_append, takeAllDigits, hd, ite_true]
    rw [takeAllDigits_append_stop ds rest hds hstop]

theorem pow10_pos (n : Nat) : 1 ≤ pow10 n := by
  induction n with
  | zero => simp [pow10]
  | succ k ih => simp [pow10]; omega

theorem pow10_add (a b : Nat) : pow10 a * pow10 b = pow10 (a + b) := by
  induction a with
  | zero => simp [pow10]
  | succ k ih =>
    simp only [pow10, Nat.succ_add]
    rw [Nat.mul_assoc, ih]

theorem digitsToNat_foldl_bound (ds : List UInt8) (hdig : AllDigits ds) (acc : Nat) :
    ds.foldl (fun a b => a * 10 + (b.toNat - 48)) acc < (acc + 1) * pow10 ds.length := by
  induction ds generalizing acc with
  | nil => simp [pow10]
  | cons b bs ih =>
    have hb : 48 ≤ b.toNat ∧ b.toNat ≤ 57 := hdig b (by simp)
    have hbs : AllDigits bs := fun x hx => hdig x (by simp [hx])
    have ih' := ih hbs (acc * 10 + (b.toNat - 48))
    simp only [List.foldl_cons, List.length_cons, pow10]
    have h1 : (acc * 10 + (b.toNat - 48) + 1) ≤ (acc + 1) * 10 := by omega
    have h2 : (acc * 10 + (b.toNat - 48) + 1) * pow10 bs.length ≤ (acc + 1) * 10 * pow10 bs.length :=
      Nat.mul_le_mul_right (pow10 bs.length) h1
    have hassoc : (acc + 1) * 10 * pow10 bs.length = (acc + 1) * (10 * pow10 bs.length) :=
      Nat.mul_assoc (acc + 1) 10 (pow10 bs.length)
    omega

theorem digitsToNat_lt_pow10 (ds : List UInt8) (hdig : AllDigits ds) :
    digitsToNat ds < pow10 ds.length := by
  have h := digitsToNat_foldl_bound ds hdig 0
  simpa [digitsToNat] using h

theorem pow10_mono {a b : Nat} (hab : a ≤ b) : pow10 a ≤ pow10 b := by
  induction hab with
  | refl => exact Nat.le_refl _
  | step _ ih => simp [pow10]; omega

theorem readInt_some_spec (bs rest : List UInt8) (minD maxD : Nat) (v : Int)
    (h : readInt bs minD maxD = some (v, rest)) :
    ∃ ds,
      bs = ds ++ rest ∧
      minD ≤ ds.length ∧
      ds.length ≤ maxD ∧
      AllDigits ds ∧
      v = (digitsToNat ds : Int) := by
  unfold readInt at h
  simp only at h
  split at h
  · contradiction
  · rename_i hmin
    split at h
    · rename_i hzero
      simp only [beq_iff_eq] at hzero
      simp only [Option.some.injEq, Prod.mk.injEq] at h
      rcases h with ⟨rfl, rfl⟩
      have hmin0 : minD = 0 := by omega
      subst hmin0
      refine ⟨[], by simp, Nat.zero_le 0, Nat.zero_le maxD, fun _ hx => by simp at hx, by simp [digitsToNat]⟩
    · simp only [Option.some.injEq, Prod.mk.injEq] at h
      rcases h with ⟨rfl, rfl⟩
      let ds := takeDigits bs maxD
      have htake : ds = bs.take ds.length := takeDigits_eq_take bs maxD
      have hsplit : ds ++ bs.drop ds.length = bs := by
        calc
          ds ++ bs.drop ds.length = bs.take ds.length ++ bs.drop ds.length := by rw [← htake]
          _ = bs := List.take_append_drop ds.length bs
      have hle := takeDigits_length_le bs maxD
      have hminLe : minD ≤ ds.length := by
        dsimp only [ds]
        omega
      exact ⟨ds, hsplit.symm, hminLe, hle.1, takeDigits_all_digits bs maxD, rfl⟩

theorem readInt_append_stop (ds rest : List UInt8) (minD maxD : Nat)
    (hmin : minD ≤ ds.length) (hmax : ds.length ≤ maxD) (hdig : AllDigits ds)
    (hstop : ∀ b r, rest = b :: r → isDigitByte b = false) :
    readInt (ds ++ rest) minD maxD = some ((digitsToNat ds : Int), rest) := by
  unfold readInt
  have htd : takeDigits (ds ++ rest) maxD = ds := takeDigits_append_stop ds rest maxD hmax hdig hstop
  simp only [htd]
  have hmin' : ¬ (ds.length < minD) := by omega
  simp only [hmin', ite_false]
  split
  · rename_i hzero
    simp only [beq_iff_eq] at hzero
    cases ds with
    | nil => simp [digitsToNat]
    | cons _ _ => simp at hzero
  · have hdrop : (ds ++ rest).drop ds.length = rest := by simp
    rw [hdrop]

/-!
  Theorems for `daysInMonth`
-/

theorem isLeapYear_iff_IsGregorianLeapYear (year : Int) :
    isLeapYear year = true ↔ IsGregorianLeapYear year := by
  simp only [isLeapYear, IsGregorianLeapYear, Bool.or_eq_true, Bool.and_eq_true,
    beq_iff_eq, bne_iff_ne, ne_eq, Int.dvd_iff_emod_eq_zero]

theorem daysInMonth_meets_spec (year month : Int) (hm1 : 1 ≤ month) (hm2 : month ≤ 12) :
    SpecDaysInMonth year month (daysInMonth year month) := by
  have hcases : month = 1 ∨ month = 2 ∨ month = 3 ∨ month = 4 ∨ month = 5 ∨ month = 6 ∨
      month = 7 ∨ month = 8 ∨ month = 9 ∨ month = 10 ∨ month = 11 ∨ month = 12 := by omega
  refine ⟨⟨hm1, hm2⟩, ?_, ?_, ?_⟩
  · intro h31
    rcases h31 with rfl | rfl | rfl | rfl | rfl | rfl | rfl <;>
      simp [daysInMonth, monthBaseDays]
  · intro h30
    rcases h30 with rfl | rfl | rfl | rfl <;>
      simp [daysInMonth, monthBaseDays]
  · intro hfeb
    subst hfeb
    by_cases hleap : isLeapYear year = true
    · have hl := (isLeapYear_iff_IsGregorianLeapYear year).mp hleap
      refine ⟨fun _ => by simp [daysInMonth, hleap], fun hn => False.elim (hn hl)⟩
    · have hnl : ¬ IsGregorianLeapYear year := by
        intro hl
        exact hleap ((isLeapYear_iff_IsGregorianLeapYear year).mpr hl)
      refine ⟨fun hl => False.elim (hnl hl), fun _ => by simp [daysInMonth, monthBaseDays, hleap]⟩

theorem daysInMonth_spec_unique (year month d : Int) (hspec : SpecDaysInMonth year month d) :
    d = daysInMonth year month := by
  rcases hspec with ⟨⟨hm1, hm2⟩, h31, h30, h2⟩
  have hmeet := daysInMonth_meets_spec year month hm1 hm2
  have hcases : month = 1 ∨ month = 2 ∨ month = 3 ∨ month = 4 ∨ month = 5 ∨ month = 6 ∨
      month = 7 ∨ month = 8 ∨ month = 9 ∨ month = 10 ∨ month = 11 ∨ month = 12 := by omega
  rcases hcases with rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl
  · rw [h31 (Or.inl rfl), hmeet.2.1 (Or.inl rfl)]
  · by_cases hl : IsGregorianLeapYear year
    · rw [(h2 rfl).1 hl, (hmeet.2.2.2 rfl).1 hl]
    · rw [(h2 rfl).2 hl, (hmeet.2.2.2 rfl).2 hl]
  · rw [h31 (Or.inr (Or.inl rfl)), hmeet.2.1 (Or.inr (Or.inl rfl))]
  · rw [h30 (Or.inl rfl), hmeet.2.2.1 (Or.inl rfl)]
  · rw [h31 (Or.inr (Or.inr (Or.inl rfl))), hmeet.2.1 (Or.inr (Or.inr (Or.inl rfl)))]
  · rw [h30 (Or.inr (Or.inl rfl)), hmeet.2.2.1 (Or.inr (Or.inl rfl))]
  · rw [h31 (Or.inr (Or.inr (Or.inr (Or.inl rfl)))), hmeet.2.1 (Or.inr (Or.inr (Or.inr (Or.inl rfl))))]
  · rw [h31 (Or.inr (Or.inr (Or.inr (Or.inr (Or.inl rfl))))), hmeet.2.1 (Or.inr (Or.inr (Or.inr (Or.inr (Or.inl rfl)))))]
  · rw [h30 (Or.inr (Or.inr (Or.inl rfl))), hmeet.2.2.1 (Or.inr (Or.inr (Or.inl rfl)))]
  · rw [h31 (Or.inr (Or.inr (Or.inr (Or.inr (Or.inr (Or.inl rfl)))))), hmeet.2.1 (Or.inr (Or.inr (Or.inr (Or.inr (Or.inr (Or.inl rfl))))))]
  · rw [h30 (Or.inr (Or.inr (Or.inr rfl))), hmeet.2.2.1 (Or.inr (Or.inr (Or.inr rfl)))]
  · rw [h31 (Or.inr (Or.inr (Or.inr (Or.inr (Or.inr (Or.inr rfl)))))), hmeet.2.1 (Or.inr (Or.inr (Or.inr (Or.inr (Or.inr (Or.inr rfl))))))]

theorem daysInMonth_bounds (year month : Int) (hm1 : 1 ≤ month) (hm2 : month ≤ 12) :
    28 ≤ daysInMonth year month ∧ daysInMonth year month ≤ 31 := by
  have hcases : month = 1 ∨ month = 2 ∨ month = 3 ∨ month = 4 ∨ month = 5 ∨ month = 6 ∨
      month = 7 ∨ month = 8 ∨ month = 9 ∨ month = 10 ∨ month = 11 ∨ month = 12 := by omega
  rcases hcases with rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl <;>
    simp [daysInMonth, monthBaseDays] <;> split <;> omega

theorem daysInMonth_400_periodic (year month : Int) :
    daysInMonth (year + 400) month = daysInMonth year month := by
  have h4 : (year + 400) % 4 = year % 4 := by omega
  have h100 : (year + 400) % 100 = year % 100 := by omega
  have h400 : (year + 400) % 400 = year % 400 := by omega
  simp [daysInMonth, isLeapYear, h4, h100, h400]

theorem daysInMonth_century_non_leap (k : Int) (hk : ¬ (4 ∣ k)) :
    daysInMonth (100 * k) 2 = 28 := by
  have h100 : (100 * k) % 100 = 0 := by omega
  have h400 : (100 * k) % 400 ≠ 0 := by
    intro h
    have hdvd : 400 ∣ 100 * k := Int.dvd_iff_emod_eq_zero.mpr h
    rcases hdvd with ⟨m, hm⟩
    exact hk ⟨m, by omega⟩
  have hleap : isLeapYear (100 * k) = false := by
    simp [isLeapYear, h100, h400]
  simp [daysInMonth, monthBaseDays, hleap]

theorem daysInMonth_400_leap (k : Int) :
    daysInMonth (400 * k) 2 = 29 := by
  have h400 : (400 * k) % 400 = 0 := by omega
  have hleap : isLeapYear (400 * k) = true := by
    simp [isLeapYear, h400]
  simp [daysInMonth, hleap]

theorem daysInMonth_non_feb_invariant (y1 y2 month : Int) (hne : month ≠ 2) :
    daysInMonth y1 month = daysInMonth y2 month := by
  have hne' : (month == 2) = false := beq_false_of_ne hne
  simp [daysInMonth, hne']

theorem daysInMonth_total_and_bounded (year month : Int) :
    ((1 ≤ month ∧ month ≤ 12) → 28 ≤ daysInMonth year month ∧ daysInMonth year month ≤ 31) ∧
    ((month < 1 ∨ month > 12) → daysInMonth year month = 0) := by
  constructor
  · intro ⟨hm1, hm2⟩
    exact daysInMonth_bounds year month hm1 hm2
  · intro hout
    have hm2 : (month == 2) = false := by
      have : month ≠ 2 := by omega
      exact beq_false_of_ne this
    have hbase : monthBaseDays month = 0 := by
      have h1 : (month == 1) = false := beq_false_of_ne (by omega)
      have h3 : (month == 3) = false := beq_false_of_ne (by omega)
      have h4 : (month == 4) = false := beq_false_of_ne (by omega)
      have h5 : (month == 5) = false := beq_false_of_ne (by omega)
      have h6 : (month == 6) = false := beq_false_of_ne (by omega)
      have h7 : (month == 7) = false := beq_false_of_ne (by omega)
      have h8 : (month == 8) = false := beq_false_of_ne (by omega)
      have h9 : (month == 9) = false := beq_false_of_ne (by omega)
      have h10 : (month == 10) = false := beq_false_of_ne (by omega)
      have h11 : (month == 11) = false := beq_false_of_ne (by omega)
      have h12 : (month == 12) = false := beq_false_of_ne (by omega)
      simp [monthBaseDays, h1, hm2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12]
    simp [daysInMonth, hm2, hbase]

/-!
  Theorems for `DateTime` epoch-microsecond conversions (`buildDateTime`, `withGmtOffset`)
-/

theorem daysFromCivil_epoch : daysFromCivil 1970 1 1 = 0 := by
  decide

theorem daysFromCivil_bounds (year month day : Int)
    (hy1 : -9999 ≤ year) (hy2 : year ≤ 9999)
    (hm1 : 1 ≤ month) (hm2 : month ≤ 12)
    (hd1 : 1 ≤ day) (hd2 : day ≤ 31) :
    -4371688 ≤ daysFromCivil year month day ∧ daysFromCivil year month day ≤ 2932896 := by
  unfold daysFromCivil
  dsimp only
  have hy_lo : -10000 ≤ (if month ≤ 2 then year - 1 else year) := by split <;> omega
  have hy_hi : (if month ≤ 2 then year - 1 else year) ≤ 9999 := by split <;> omega
  have hera_lo : -25 ≤ (if month ≤ 2 then year - 1 else year) / 400 := by omega
  have hera_hi : (if month ≤ 2 then year - 1 else year) / 400 ≤ 24 := by omega
  have hmAdj_lo : 0 ≤ (if month > 2 then month - 3 else month + 9) := by split <;> omega
  have hmAdj_hi : (if month > 2 then month - 3 else month + 9) ≤ 11 := by split <;> omega
  omega

theorem buildDateTime_preserves_fields_and_bounds (pt : ParsedTimestamp)
    (hinv : TimestampInvariant pt) :
    let dt := buildDateTime pt
    dt.year = pt.year ∧
    dt.month = pt.month ∧
    dt.day = pt.day ∧
    dt.hour = pt.hour ∧
    dt.minute = pt.minute ∧
    dt.sec = pt.sec ∧
    dt.usec = pt.usec ∧
    0 ≤ dt.usec ∧ dt.usec ≤ 999999 ∧
    0 ≤ dt.weekday ∧ dt.weekday ≤ 6 ∧
    0 ≤ dt.yearDay ∧ dt.yearDay ≤ 365 ∧
    (-400000000000000000 : Int) ≤ dt.time ∧ dt.time ≤ 300000000000000000 := by
  rcases hinv with ⟨hy1, hy2, hm1, hm2, hd1, hdm, hd31, hh0, hh23, hmin0, hmin59, hs0, hs59, hu0, hu9, _⟩
  have hdays := daysFromCivil_bounds pt.year pt.month pt.day hy1 hy2 hm1 hm2 hd1 hd31
  have hyd : 0 ≤ yearDayOf pt.year pt.month pt.day ∧ yearDayOf pt.year pt.month pt.day ≤ 365 := by
    have hmCases : pt.month = 1 ∨ pt.month = 2 ∨ pt.month = 3 ∨ pt.month = 4 ∨ pt.month = 5 ∨
        pt.month = 6 ∨ pt.month = 7 ∨ pt.month = 8 ∨ pt.month = 9 ∨ pt.month = 10 ∨
        pt.month = 11 ∨ pt.month = 12 := by omega
    rcases hmCases with h | h | h | h | h | h | h | h | h | h | h | h <;>
      · unfold yearDayOf
        simp [h]
        try split
        all_goals omega
  refine ⟨rfl, rfl, rfl, rfl, rfl, rfl, rfl, hu0, hu9, ?_, ?_, hyd.1, hyd.2, ?_, ?_⟩
  · simp [buildDateTime]; omega
  · simp [buildDateTime]; omega
  · simp [buildDateTime]; omega
  · simp [buildDateTime]; omega

theorem setTimeFloor_roundtrip (secs usec : Int) (hu0 : 0 ≤ usec) (hu1 : usec < 1000000) :
    setTimeFloor (secs * 1000000 + usec) = (secs, usec) := by
  unfold setTimeFloor
  have hdiv : (secs * 1000000 + usec) / 1000000 = secs := by omega
  have hmod : (secs * 1000000 + usec) % 1000000 = usec := by omega
  simp [hdiv, hmod]

theorem withGmtOffset_preserves_wall_and_bounds (pt : ParsedTimestamp) (off : Int)
    (hinv : TimestampInvariant pt) (hoff1 : -43200 ≤ off) (hoff2 : off ≤ 50400) :
    let dt := buildDateTime pt
    let tzdt := withGmtOffset dt off
    tzdt.wall = dt ∧
    tzdt.gmtOffset = off ∧
    (-9223372036854775808 : Int) ≤ tzdt.utcTime ∧ tzdt.utcTime ≤ 9223372036854775807 := by
  have hdt := buildDateTime_preserves_fields_and_bounds pt hinv
  dsimp only
  refine ⟨rfl, rfl, ?_, ?_⟩
  · simp only [withGmtOffset]; omega
  · simp only [withGmtOffset]; omega

/-!
  Theorems for `parseTimestamp`: Soundness, Completeness, Bounds, Rejection
-/

theorem parseFraction_spec (bs rest : List UInt8) (u : Int)
    (h : parseFraction bs = some (u, rest)) :
    0 ≤ u ∧ u ≤ 999999 ∧
    ∃ fracBytes, bs = fracBytes ++ rest ∧ SpecFraction fracBytes u := by
  unfold parseFraction at h
  cases bs with
  | nil =>
    simp only [Option.some.injEq, Prod.mk.injEq] at h
    rcases h with ⟨rfl, rfl⟩
    exact ⟨by omega, by omega, [], rfl, SpecFraction.empty⟩
  | cons b r =>
    simp only at h
    by_cases hb : b == 46
    · simp only [hb, ite_true] at h
      have hbEq : b = 46 := eq_of_beq hb
      subst hbEq
      cases htake : takeAllDigits r with
      | mk ds after =>
        rw [htake] at h
        simp only at h
        split at h
        · contradiction
        · rename_i hne0
          simp only [beq_iff_eq] at hne0
          simp only [Option.some.injEq, Prod.mk.injEq] at h
          rcases h with ⟨husec, rfl⟩
          have hspec := takeAllDigits_spec r ds after htake
          have hdig6 : AllDigits (ds.take 6) := fun x hx =>
            hspec.1 x (List.mem_of_mem_take hx)
          have hbound := digitsToNat_lt_pow10 (ds.take 6) hdig6
          have hlen6 : (ds.take 6).length = min 6 ds.length := List.length_take
          have hpowmul : pow10 (min 6 ds.length) * pow10 (6 - min 6 ds.length) = 1000000 := by
            have hadd : min 6 ds.length + (6 - min 6 ds.length) = 6 := by omega
            rw [pow10_add, hadd]
            decide
          have hlt1m : digitsToNat (ds.take 6) * pow10 (6 - min 6 ds.length) < 1000000 := by
            have hpos := pow10_pos (6 - min 6 ds.length)
            have h1 : digitsToNat (ds.take 6) < pow10 (min 6 ds.length) := by
              rw [← hlen6]; exact hbound
            have hmul : digitsToNat (ds.take 6) * pow10 (6 - min 6 ds.length) <
                pow10 (min 6 ds.length) * pow10 (6 - min 6 ds.length) :=
              Nat.mul_lt_mul_of_pos_right h1 hpos
            omega
          have hminComm : min ds.length 6 = min 6 ds.length := Nat.min_comm _ _
          have hu_eq : u = (digitsToNat (ds.take 6) : Int) * (pow10 (6 - min ds.length 6) : Int) := by
            rw [← husec, hlen6, hminComm]
            rfl
          have hu_lt : u < 1000000 := by
            rw [hu_eq, hminComm]
            exact Int.ofNat_lt.mpr hlt1m
          have hu_ge : 0 ≤ u := by
            rw [hu_eq]
            exact Int.natCast_nonneg _
          have hu_le : u ≤ 999999 := by omega
          refine ⟨hu_ge, hu_le, 46 :: ds, ?_, ?_⟩
          · rw [hspec.2.1, List.cons_append]
          · rw [hu_eq]
            exact SpecFraction.frac ds (by omega) hspec.1
    · simp only [hb, Bool.false_eq_true, ite_false, Option.some.injEq, Prod.mk.injEq] at h
      rcases h with ⟨rfl, rfl⟩
      exact ⟨by omega, by omega, [], rfl, SpecFraction.empty⟩

theorem parseFraction_from_spec (fracBytes rest : List UInt8) (u : Int)
    (hspec : SpecFraction fracBytes u)
    (hstop : ∀ b r, rest = b :: r → isDigitByte b = false ∧ b ≠ 46) :
    parseFraction (fracBytes ++ rest) = some (u, rest) := by
  cases hspec with
  | empty =>
    cases rest with
    | nil => simp [parseFraction]
    | cons b r =>
      have hne46 : b ≠ 46 := (hstop b r rfl).2
      have hbeq : (b == 46) = false := beq_false_of_ne hne46
      simp [parseFraction, hbeq]
  | frac ds hlen hdig =>
    have hstopDig : ∀ b r, rest = b :: r → isDigitByte b = false := fun b r hr => (hstop b r hr).1
    have htake := takeAllDigits_append_stop ds rest hdig hstopDig
    have hlenne : (ds.length == 0) = false := beq_false_of_ne (by omega)
    have hlen6 : (ds.take 6).length = min 6 ds.length := List.length_take
    have hminComm : min ds.length 6 = min 6 ds.length := Nat.min_comm _ _
    simp only [List.cons_append, parseFraction, beq_self_eq_true, ite_true, htake, hlenne,
      Bool.false_eq_true, ite_false, Option.some.injEq, Prod.mk.injEq, hlen6, hminComm]
    exact ⟨Int.natCast_mul _ _, trivial⟩

theorem parseTimePart_spec (bs rest : List UInt8) (hasT : Bool) (h m s u : Int)
    (hp : parseTimePart bs = some (hasT, h, m, s, u, rest)) :
    (hasT = false ∧ bs = [] ∧ rest = [] ∧ h = 0 ∧ m = 0 ∧ s = 0 ∧ u = 0) ∨
    (hasT = true ∧
      ∃ sep hBytes mBytes sBytes fracBytes,
        (sep = 32 ∨ sep = 84) ∧
        bs = sep :: (hBytes ++ [58] ++ mBytes ++ [58] ++ sBytes ++ fracBytes ++ rest) ∧
        DigitField hBytes 1 2 h ∧
        DigitField mBytes 1 2 m ∧
        DigitField sBytes 1 2 s ∧
        SpecFraction fracBytes u ∧
        0 ≤ u ∧ u ≤ 999999) := by
  unfold parseTimePart at hp
  cases bs with
  | nil =>
    simp only [Option.some.injEq, Prod.mk.injEq] at hp
    rcases hp with ⟨rfl, rfl, rfl, rfl, rfl, rfl⟩
    exact Or.inl ⟨rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩
  | cons sep rest1 =>
    simp only at hp
    split at hp
    · contradiction
    · rename_i hsep
      have hsep' : sep = 32 ∨ sep = 84 := by
        by_cases h32 : sep = 32
        · exact Or.inl h32
        · by_cases h84 : sep = 84
          · exact Or.inr h84
          · have hsepT : (sep != 32 && sep != 84) = true := by
              simp [bne_iff_ne, h32, h84]
            rw [hsepT] at hsep
            contradiction
      cases hh : readInt rest1 1 2 with
      | none => rw [hh] at hp; simp at hp
      | some hr =>
        rcases hr with ⟨h', rest2⟩
        rw [hh] at hp
        simp only [Bind.bind, Option.bind] at hp
        cases rest2 with
        | nil => simp at hp
        | cons c1 rest3 =>
          by_cases hc1 : c1 = 58
          · subst hc1
            simp only [bne_self_eq_false, Bool.false_eq_true, ite_false] at hp
            cases hm : readInt rest3 1 2 with
            | none => rw [hm] at hp; simp at hp
            | some mr =>
              rcases mr with ⟨m', rest4⟩
              rw [hm] at hp
              dsimp only at hp
              cases rest4 with
              | nil => simp at hp
              | cons c2 rest5 =>
                by_cases hc2 : c2 = 58
                · subst hc2
                  simp only [bne_self_eq_false, Bool.false_eq_true, ite_false] at hp
                  cases hs : readInt rest5 1 2 with
                  | none => rw [hs] at hp; simp at hp
                  | some sr =>
                    rcases sr with ⟨s', rest6⟩
                    rw [hs] at hp
                    dsimp only at hp
                    cases hf : parseFraction rest6 with
                    | none => rw [hf] at hp; simp at hp
                    | some fr =>
                      rcases fr with ⟨u', rest7⟩
                      rw [hf] at hp
                      simp only [Option.some.injEq, Prod.mk.injEq] at hp
                      rcases hp with ⟨rfl, rfl, rfl, rfl, rfl, rfl⟩
                      obtain ⟨hBytes, rh, hh1, hh2, hhdig, hhv⟩ := readInt_some_spec _ _ _ _ _ hh
                      obtain ⟨mBytes, rm, hm1, hm2, hmdig, hmv⟩ := readInt_some_spec _ _ _ _ _ hm
                      obtain ⟨sBytes, rs, hs1, hs2, hsdig, hsv⟩ := readInt_some_spec _ _ _ _ _ hs
                      obtain ⟨hu0, hu1, fracBytes, rf, hfrac⟩ := parseFraction_spec _ _ _ hf
                      refine Or.inr ⟨rfl, sep, hBytes, mBytes, sBytes, fracBytes, hsep', ?_,
                        ⟨hh1, hh2, hhdig, hhv⟩, ⟨hm1, hm2, hmdig, hmv⟩, ⟨hs1, hs2, hsdig, hsv⟩,
                        hfrac, hu0, hu1⟩
                      rw [rh, rm, rs, rf]
                      simp only [List.append_assoc, List.cons_append, List.nil_append]
                · have hne : (c2 != 58) = true := by simp [hc2]
                  simp [hne] at hp
          · have hne : (c1 != 58) = true := by simp [hc1]
            simp [hne] at hp

theorem parseTzSuffix_spec (hasTime : Bool) (bs rest : List UInt8) (tz : Option Int)
    (ht : hasTime = true ∨ bs = [])
    (h : parseTzSuffix hasTime bs = some (tz, rest)) :
    (∃ tzBytes,
      bs = tzBytes ++ rest ∧
      SpecTz hasTime tzBytes tz ∧
      (∀ o, tz = some o → -43200 ≤ o ∧ o ≤ 50400)) := by
  unfold parseTzSuffix at h
  cases bs with
  | nil =>
    simp only [Option.some.injEq, Prod.mk.injEq] at h
    rcases h with ⟨rfl, rfl⟩
    exact ⟨[], rfl, SpecTz.none hasTime, fun _ hx => by simp at hx⟩
  | cons b rest1 =>
    have htrue : hasTime = true := by
      rcases ht with rfl | hnil
      · rfl
      · cases hnil
    subst htrue
    simp only at h
    by_cases hz : (true && (b == 90 || b == 122)) = true
    · simp only [hz, ite_true, Option.some.injEq, Prod.mk.injEq] at h
      rcases h with ⟨rfl, rfl⟩
      have hzt : b = 90 ∨ b = 122 := by
        simp only [Bool.true_and, Bool.or_eq_true, beq_iff_eq] at hz
        exact hz
      rcases hzt with rfl | rfl
      · exact ⟨[90], rfl, SpecTz.upperZ, fun _ hx => by cases hx; omega⟩
      · exact ⟨[122], rfl, SpecTz.lowerZ, fun _ hx => by cases hx; omega⟩
    · have hzf : (true && (b == 90 || b == 122)) = false := Bool.eq_false_iff.mpr hz
      simp only [hzf, Bool.false_eq_true, ite_false] at h
      by_cases hbsignBad : (b != 43 && b != 45) = true
      · simp only [hbsignBad, ite_true] at h
        contradiction
      · have hbsignF : (b != 43 && b != 45) = false := Bool.eq_false_iff.mpr hbsignBad
        simp only [hbsignF, Bool.false_eq_true, ite_false] at h
        have hbsign' : b = 43 ∨ b = 45 := by
          simp only [Bool.and_eq_false_iff, bne_eq_false_iff_eq] at hbsignF
          exact hbsignF
        cases hh : readInt rest1 1 2 with
        | none => rw [hh] at h; simp [Bind.bind, Option.bind] at h
        | some hr =>
          rcases hr with ⟨tzH, rest2⟩
          rw [hh] at h
          simp only [Bind.bind, Option.bind] at h
          obtain ⟨hBytes, rh, hh1, hh2, hhdig, hhv⟩ := readInt_some_spec _ _ _ _ _ hh
          have hms : ∃ msBytes tzM tzS restFinal,
              rest2 = msBytes ++ restFinal ∧
              SpecOffsetMinSec msBytes tzM tzS ∧
              (if tzM > 59 || tzS > 59 then none
               else
                 let offset := (if b == 45 then (-1 : Int) else 1) * (tzH * 3600 + tzM * 60 + tzS)
                 if offset < -43200 || offset > 50400 then none else some (some offset, restFinal)) = some (tz, rest) := by
            cases rest2 with
            | nil => exact ⟨[], 0, 0, [], rfl, SpecOffsetMinSec.none, h⟩
            | cons c1 rest3 =>
              by_cases hc1 : c1 = 58
              · subst hc1
                simp only [beq_self_eq_true, ite_true] at h
                cases hm : readInt rest3 2 2 with
                | none => rw [hm] at h; simp at h
                | some mr =>
                  rcases mr with ⟨tzM, rest4⟩
                  rw [hm] at h
                  simp only at h
                  obtain ⟨mBytes, rm, hm1, hm2, hmdig, hmv⟩ := readInt_some_spec _ _ _ _ _ hm
                  cases rest4 with
                  | nil =>
                    simp only [Pure.pure] at h
                    by_cases hm59 : tzM > 59
                    · have hbad : (tzM > 59 || (0 : Int) > 59) = true := by simp [hm59]
                      rw [hbad] at h; simp at h
                    · have hmLe : tzM ≤ 59 := Int.not_lt.mp hm59
                      refine ⟨58 :: mBytes, tzM, 0, [], ?_,
                        SpecOffsetMinSec.mins mBytes tzM ⟨hm1, hm2, hmdig, hmv⟩ hmLe, h⟩
                      simp [rm]
                  | cons c2 rest5 =>
                    by_cases hc2 : c2 = 58
                    · subst hc2
                      simp only [beq_self_eq_true, ite_true] at h
                      cases hs : readInt rest5 2 2 with
                      | none => rw [hs] at h; simp at h
                      | some sr =>
                        rcases sr with ⟨tzS, rest6⟩
                        rw [hs] at h
                        simp only [Pure.pure] at h
                        obtain ⟨sBytes, rs, hs1, hs2, hsdig, hsv⟩ := readInt_some_spec _ _ _ _ _ hs
                        by_cases hms59 : tzM > 59 ∨ tzS > 59
                        · have hbad : (tzM > 59 || tzS > 59) = true := by
                            rcases hms59 with hm59 | hs59
                            · simp [hm59]
                            · simp [hs59]
                          rw [hbad] at h; simp at h
                        · have hmLe : tzM ≤ 59 := Int.not_lt.mp (fun x => hms59 (Or.inl x))
                          have hsLe : tzS ≤ 59 := Int.not_lt.mp (fun x => hms59 (Or.inr x))
                          refine ⟨58 :: (mBytes ++ 58 :: sBytes), tzM, tzS, rest6, ?_,
                            SpecOffsetMinSec.minsSecs mBytes sBytes tzM tzS ⟨hm1, hm2, hmdig, hmv⟩
                              ⟨hs1, hs2, hsdig, hsv⟩ hmLe hsLe,
                            h⟩
                          rw [rm, rs]
                          simp [List.append_assoc]
                    · have hc2f : (c2 == 58) = false := beq_false_of_ne hc2
                      simp only [hc2f, Bool.false_eq_true, ite_false, Pure.pure] at h
                      by_cases hm59 : tzM > 59
                      · have hbad : (tzM > 59 || (0 : Int) > 59) = true := by simp [hm59]
                        rw [hbad] at h; simp at h
                      · have hmLe : tzM ≤ 59 := Int.not_lt.mp hm59
                        refine ⟨58 :: mBytes, tzM, 0, c2 :: rest5, ?_,
                          SpecOffsetMinSec.mins mBytes tzM ⟨hm1, hm2, hmdig, hmv⟩ hmLe, h⟩
                        rw [rm, List.cons_append]
              · have hc1f : (c1 == 58) = false := beq_false_of_ne hc1
                simp only [hc1f, Bool.false_eq_true, ite_false] at h
                exact ⟨[], 0, 0, c1 :: rest3, rfl, SpecOffsetMinSec.none, h⟩
          rcases hms with ⟨msBytes, tzM, tzS, restFinal, r2, hmsSpec, hfin⟩
          dsimp only at hfin
          by_cases hmsBad : (tzM > 59 || tzS > 59) = true
          · rw [hmsBad] at hfin; simp at hfin
          · have hmsF : (tzM > 59 || tzS > 59) = false := Bool.eq_false_iff.mpr hmsBad
            rw [hmsF] at hfin
            simp only [Bool.false_eq_true, ite_false] at hfin
            have hsignEq : (if b == 45 then (-1 : Int) else 1) = (if b = 45 then -1 else 1) := by
              by_cases hb45 : b = 45 <;> simp [hb45]
            let sign : Int := if b = 45 then -1 else 1
            let off : Int := sign * (tzH * 3600 + tzM * 60 + tzS)
            have hfin' : (if off < -43200 || off > 50400 then none else some (some off, restFinal)) = some (tz, rest) := by
              simpa [off, sign, hsignEq] using hfin
            by_cases hbad : (off < -43200 || off > 50400) = true
            · rw [hbad] at hfin'; simp at hfin'
            · have hbadF : (off < -43200 || off > 50400) = false := Bool.eq_false_iff.mpr hbad
              rw [hbadF] at hfin'
              simp only [Bool.false_eq_true, ite_false, Option.some.injEq, Prod.mk.injEq] at hfin'
              rcases hfin' with ⟨rfl, rfl⟩
              have hbo : -43200 ≤ off ∧ off ≤ 50400 := by
                simp only [Bool.or_eq_false_iff, decide_eq_false_iff_not, Int.not_lt] at hbadF
                exact hbadF
              have hOffSpec : SpecOffset (b :: (hBytes ++ msBytes)) (some off) :=
                SpecOffset.some b hBytes msBytes sign tzH tzM tzS off
                  hbsign' rfl ⟨hh1, hh2, hhdig, hhv⟩ hmsSpec rfl hbo.1 hbo.2
              refine ⟨b :: (hBytes ++ msBytes), ?_, SpecTz.offset _ off hOffSpec, ?_⟩
              · rw [rh, r2]
                simp only [List.append_assoc, List.cons_append]
              · intro o ho
                cases ho
                exact hbo

theorem parseTzSuffix_from_spec (hasTime : Bool) (bs : List UInt8) (tz : Option Int)
    (hspec : SpecTz hasTime bs tz) :
    parseTzSuffix hasTime bs = some (tz, []) := by
  cases hspec with
  | none _ => simp [parseTzSuffix]
  | upperZ => simp [parseTzSuffix]
  | lowerZ => simp [parseTzSuffix]
  | offset offBytes off hOff =>
    cases hOff with
    | some signB hBytes msBytes sign tzH tzM tzS _ hbs hsignEq hH hMS hoff hb1 hb2 =>
      have hnz : (signB == 90 || signB == 122) = false := by
        rcases hbs with rfl | rfl <;> decide
      have hnb : (signB != 43 && signB != 45) = false := by
        rcases hbs with rfl | rfl <;> decide
      have hsignB : (if signB == 45 then (-1 : Int) else 1) = sign := by
        rw [hsignEq]
        by_cases h45 : signB = 45 <;> simp [h45]
      have hMS_stop : ∀ b r, msBytes = b :: r → isDigitByte b = false := by
        cases hMS with
        | none => intro b r hr; cases hr
        | mins _ _ _ _ => intro b r hr; cases hr; decide
        | minsSecs _ _ _ _ _ _ _ _ => intro b r hr; cases hr; decide
      rcases hH with ⟨hh1, hh2, hhdig, hhv⟩
      have hReadH := readInt_append_stop hBytes msBytes 1 2 hh1 hh2 hhdig hMS_stop
      unfold parseTzSuffix
      simp only [Bool.true_and, hnz, hnb, Bool.false_eq_true, ite_false, Bind.bind, Option.bind]
      rw [hReadH]
      dsimp only
      cases hMS with
      | none =>
        have hms59 : ((0 : Int) > 59 || (0 : Int) > 59) = false := by decide
        have hoff0 : off = sign * (tzH * 3600) := by
          simp only [Int.zero_mul, Int.add_zero] at hoff
          exact hoff
        have hbad : (off < -43200 || off > 50400) = false := by
          simp only [Bool.or_eq_false_iff, decide_eq_false_iff_not, Int.not_lt]
          exact ⟨hb1, hb2⟩
        simp only [Pure.pure, ← hhv, hsignB, Int.zero_mul, Int.add_zero, hms59,
          Bool.false_eq_true, ite_false]
        rw [← hoff0, hbad]
        rfl
      | mins mBytes _ hm hmLe =>
        rcases hm with ⟨hm1, hm2, hmdig, hmv⟩
        have hReadM := readInt_append_stop mBytes [] 2 2 hm1 hm2 hmdig (fun _ _ hr => by cases hr)
        simp only [List.append_nil] at hReadM
        simp only [beq_self_eq_true, ite_true]
        rw [hReadM]
        have hms59 : (tzM > 59 || (0 : Int) > 59) = false := by
          simp only [Bool.or_eq_false_iff, decide_eq_false_iff_not, Int.not_lt]
          exact ⟨hmLe, by omega⟩
        have hoff0 : off = sign * (tzH * 3600 + tzM * 60) := by
          simp only [Int.add_zero] at hoff
          exact hoff
        have hbad : (off < -43200 || off > 50400) = false := by
          simp only [Bool.or_eq_false_iff, decide_eq_false_iff_not, Int.not_lt]
          exact ⟨hb1, hb2⟩
        simp only [Pure.pure, ← hhv, ← hmv, hsignB, Int.add_zero]
        rw [hms59]
        simp only [Bool.false_eq_true, ite_false]
        rw [← hoff0, hbad]
        rfl
      | minsSecs mBytes sBytes _ _ hm hs hmLe hsLe =>
        rcases hm with ⟨hm1, hm2, hmdig, hmv⟩
        rcases hs with ⟨hs1, hs2, hsdig, hsv⟩
        have hReadM := readInt_append_stop mBytes (58 :: sBytes) 2 2 hm1 hm2 hmdig
          (fun b r hr => by cases hr; decide)
        have hReadS := readInt_append_stop sBytes [] 2 2 hs1 hs2 hsdig (fun _ _ hr => by cases hr)
        simp only [List.append_nil] at hReadS
        simp only [beq_self_eq_true, ite_true]
        rw [hReadM]
        simp only [beq_self_eq_true, ite_true]
        rw [hReadS]
        have hms59 : (tzM > 59 || tzS > 59) = false := by
          simp only [Bool.or_eq_false_iff, decide_eq_false_iff_not, Int.not_lt]
          exact ⟨hmLe, hsLe⟩
        have hbad : (off < -43200 || off > 50400) = false := by
          simp only [Bool.or_eq_false_iff, decide_eq_false_iff_not, Int.not_lt]
          exact ⟨hb1, hb2⟩
        simp only [Pure.pure, ← hhv, ← hmv, ← hsv, hsignB]
        rw [hms59]
        simp only [Bool.false_eq_true, ite_false]
        rw [← hoff, hbad]
        rfl

theorem parseTimestamp_grammar_sound (bs : List UInt8) (pt : ParsedTimestamp)
    (hp : parseTimestamp bs = some pt) :
    MatchesTimestampGrammar bs pt := by
  unfold parseTimestamp at hp
  have hSignSplit : ∃ signBytes neg rest1,
      bs = signBytes ++ rest1 ∧
      SpecYearSign signBytes neg ∧
      splitYearSign bs = (neg, rest1) := by
    cases bs with
    | nil => exact ⟨[], false, [], rfl, SpecYearSign.none, rfl⟩
    | cons b r =>
      by_cases h45 : b = 45
      · subst h45; exact ⟨[45], true, r, rfl, SpecYearSign.minus, rfl⟩
      · by_cases h43 : b = 43
        · subst h43
          exact ⟨[43], false, r, rfl, SpecYearSign.plus, by simp [splitYearSign]⟩
        · have h45f : (b == 45) = false := beq_false_of_ne h45
          have h43f : (b == 43) = false := beq_false_of_ne h43
          exact ⟨[], false, b :: r, rfl, SpecYearSign.none, by simp [splitYearSign, h45f, h43f]⟩
  rcases hSignSplit with ⟨signBytes, neg, rest1, hbs, hSign, hSignEq⟩
  rw [hSignEq] at hp
  dsimp only at hp
  have hbody := hp
  cases hy : readInt rest1 1 6 with
  | none => rw [hy] at hbody; simp [Bind.bind, Option.bind] at hbody
  | some yr =>
    rcases yr with ⟨rawYear, rest2⟩
    rw [hy] at hbody
    simp only [Bind.bind, Option.bind] at hbody
    cases rest2 with
    | nil => simp at hbody
    | cons d1 rest3 =>
      by_cases hd1 : d1 = 45
      · subst hd1
        simp only [beq_self_eq_true, ite_true] at hbody
        cases hm : readInt rest3 1 2 with
        | none => rw [hm] at hbody; simp at hbody
        | some mr =>
          rcases mr with ⟨month, rest4⟩
          rw [hm] at hbody
          dsimp only at hbody
          cases rest4 with
          | nil => simp at hbody
          | cons d2 rest5 =>
            by_cases hd2 : d2 = 45
            · subst hd2
              simp only [beq_self_eq_true, ite_true] at hbody
              cases hd : readInt rest5 1 2 with
              | none => rw [hd] at hbody; simp at hbody
              | some dr =>
                rcases dr with ⟨day, rest6⟩
                rw [hd] at hbody
                by_cases hyOver : ((if neg then -rawYear else rawYear) < -9999 ||
                    (if neg then -rawYear else rawYear) > 9999) = true
                · simp only [hyOver, ite_true] at hbody
                  contradiction
                · have hyOverF : ((if neg then -rawYear else rawYear) < -9999 ||
                      (if neg then -rawYear else rawYear) > 9999) = false :=
                    Bool.eq_false_iff.mpr hyOver
                  have hyBounds : -9999 ≤ (if neg then -rawYear else rawYear) ∧
                      (if neg then -rawYear else rawYear) ≤ 9999 := by
                    simp only [Bool.or_eq_false_iff, decide_eq_false_iff_not, Int.not_lt] at hyOverF
                    exact hyOverF
                  simp only [hyOverF, Bool.false_eq_true, ite_false] at hbody
                  cases ht : parseTimePart rest6 with
                  | none => rw [ht] at hbody; simp at hbody
                  | some tr =>
                    rcases tr with ⟨hasTime, hour, minute, sec, usec, rest7⟩
                    rw [ht] at hbody
                    dsimp only at hbody
                    cases htz : parseTzSuffix hasTime rest7 with
                    | none => rw [htz] at hbody; simp at hbody
                    | some tzr =>
                      rcases tzr with ⟨tzSeconds, rest8⟩
                      rw [htz] at hbody
                      dsimp only at hbody
                      cases rest8 with
                      | cons _ _ => simp at hbody
                      | nil =>
                        simp only [List.isEmpty_nil, Bool.not_true, Bool.false_eq_true, ite_false] at hbody
                        by_cases hcal : (month < 1 || month > 12 || day < 1 ||
                            day > daysInMonth (if neg then -rawYear else rawYear) month) = true
                        · simp only [hcal, ite_true] at hbody; contradiction
                        · have hcalF : (month < 1 || month > 12 || day < 1 ||
                              day > daysInMonth (if neg then -rawYear else rawYear) month) = false :=
                            Bool.eq_false_iff.mpr hcal
                          simp only [hcalF, Bool.false_eq_true, ite_false] at hbody
                          by_cases htime : (hour > 23 || minute > 59 || sec > 59) = true
                          · simp only [htime, ite_true] at hbody; contradiction
                          · have htimeF : (hour > 23 || minute > 59 || sec > 59) = false :=
                              Bool.eq_false_iff.mpr htime
                            simp only [htimeF, Bool.false_eq_true, ite_false, Option.some.injEq] at hbody
                            subst hbody
                            obtain ⟨yBytes, r1, hy1, hy2, hydig, hyv⟩ := readInt_some_spec _ _ _ _ _ hy
                            obtain ⟨mBytes, r3, hm1, hm2, hmdig, hmv⟩ := readInt_some_spec _ _ _ _ _ hm
                            obtain ⟨dBytes, r5, hd1', hd2', hddig, hdv⟩ := readInt_some_spec _ _ _ _ _ hd
                            have hyLo : -9999 ≤ (if neg then -rawYear else rawYear) := hyBounds.1
                            have hyYear : (if neg then -rawYear else rawYear) ≤ 9999 := hyBounds.2
                            have hcal' : 1 ≤ month ∧ month ≤ 12 ∧ 1 ≤ day ∧
                                day ≤ daysInMonth (if neg then -rawYear else rawYear) month := by
                              simp only [Bool.or_eq_false_iff, decide_eq_false_iff_not, Int.not_lt] at hcalF
                              exact ⟨hcalF.1.1.1, hcalF.1.1.2, hcalF.1.2, hcalF.2⟩
                            have hday31 : day ≤ 31 := by
                              have := daysInMonth_bounds (if neg then -rawYear else rawYear) month hcal'.1 hcal'.2.1
                              omega
                            have htime' : hour ≤ 23 ∧ minute ≤ 59 ∧ sec ≤ 59 := by
                              simp only [Bool.or_eq_false_iff, decide_eq_false_iff_not, Int.not_lt] at htimeF
                              exact ⟨htimeF.1.1, htimeF.1.2, htimeF.2⟩
                            have htCases := parseTimePart_spec _ _ _ _ _ _ _ ht
                            rcases htCases with ⟨rfl, r6, r7, rfl, rfl, rfl, rfl⟩ |
                                ⟨rfl, sep, hBytes, minBytes, sBytes, fracBytes, hsep, r6,
                                 hHF, hMF, hSF, hFrac, hu0, hu1⟩
                            · obtain ⟨tzBytes, htz7, hTzSpec, htzBoundFinal⟩ :=
                                parseTzSuffix_spec false rest7 [] tzSeconds (Or.inr r7) htz
                              have hSpecTz0 : tzBytes = [] ∧ tzSeconds = none := by
                                rw [r7] at htz7
                                cases hTzSpec with
                                | none _ => exact ⟨rfl, rfl⟩
                              rcases hSpecTz0 with ⟨rfl, htzNone⟩
                              refine ⟨signBytes, yBytes, mBytes, dBytes, [], neg, rawYear, ?_,
                                hSign, ⟨hy1, hy2, hydig, hyv⟩, rfl, ⟨hm1, hm2, hmdig, hmv⟩,
                                ⟨hd1', hd2', hddig, hdv⟩, ?_, ?_⟩
                              · rw [hbs, r1, r3, r5, r6]
                                simp [List.append_assoc]
                              · rw [htzNone]
                                exact SpecTimeAndTz.dateOnly
                              · refine ⟨hyLo, hyYear, hcal'.1, hcal'.2.1,
                                  hcal'.2.2.1, hcal'.2.2.2, hday31,
                                  by simp only; decide, by simp only; decide,
                                  by simp only; decide, by simp only; decide,
                                  by simp only; decide, by simp only; decide,
                                  by simp only; decide, by simp only; decide,
                                  htzBoundFinal⟩
                            · obtain ⟨tzBytes, htz7, hTzSpec, htzBoundFinal⟩ :=
                                parseTzSuffix_spec true rest7 [] tzSeconds (Or.inl rfl) htz
                              have hTzSpec' : SpecTz true rest7 tzSeconds := by
                                simpa [htz7] using hTzSpec
                              have hSpecTime : SpecTimeAndTz rest6 hour minute sec usec tzSeconds := by
                                rw [r6]
                                simpa [List.append_assoc] using
                                  SpecTimeAndTz.withTime sep hBytes minBytes sBytes fracBytes rest7
                                    hour minute sec usec tzSeconds hsep hHF hMF hSF hFrac hTzSpec'
                              have hhNonneg : 0 ≤ hour := by
                                rcases hHF with ⟨_, _, _, rfl⟩; omega
                              have hmNonneg : 0 ≤ minute := by
                                rcases hMF with ⟨_, _, _, rfl⟩; omega
                              have hsNonneg : 0 ≤ sec := by
                                rcases hSF with ⟨_, _, _, rfl⟩; omega
                              refine ⟨signBytes, yBytes, mBytes, dBytes, rest6, neg, rawYear, ?_,
                                hSign, ⟨hy1, hy2, hydig, hyv⟩, rfl, ⟨hm1, hm2, hmdig, hmv⟩,
                                ⟨hd1', hd2', hddig, hdv⟩, hSpecTime, ?_⟩
                              · rw [hbs, r1, r3, r5]
                                simp [List.append_assoc]
                              · refine ⟨hyLo, hyYear, hcal'.1, hcal'.2.1,
                                  hcal'.2.2.1, hcal'.2.2.2, hday31, hhNonneg, htime'.1,
                                  hmNonneg, htime'.2.1, hsNonneg, htime'.2.2, hu0, hu1, htzBoundFinal⟩
            · have hd2f : (d2 == 45) = false := beq_false_of_ne hd2
              simp [hd2f] at hbody
      · have hd1f : (d1 == 45) = false := beq_false_of_ne hd1
        simp [hd1f] at hbody

theorem parseTimestamp_sound (bs : List UInt8) (pt : ParsedTimestamp)
    (hp : parseTimestamp bs = some pt) :
    TimestampInvariant pt := by
  obtain ⟨_, _, _, _, _, _, _, _, _, _, _, _, _, _, hinv⟩ :=
    parseTimestamp_grammar_sound bs pt hp
  exact hinv

theorem specTz_first_byte_non_digit_and_non_dot {hasTime : Bool} {bs : List UInt8} {tz : Option Int}
    (hspec : SpecTz hasTime bs tz) :
    ∀ b r, bs = b :: r → isDigitByte b = false ∧ b ≠ 46 := by
  intro b r hEq
  cases hspec with
  | none _ => cases hEq
  | upperZ =>
    cases hEq
    exact ⟨by decide, by decide⟩
  | lowerZ =>
    cases hEq
    exact ⟨by decide, by decide⟩
  | offset _ _ hOff =>
    cases hOff with
    | some signB _ _ _ _ _ _ _ hbs _ _ _ _ _ _ =>
      cases hEq
      rcases hbs with rfl | rfl <;> exact ⟨by decide, by decide⟩

theorem specTimeAndTz_first_byte_non_digit {bs : List UInt8} {h m s u : Int} {tz : Option Int}
    (hspec : SpecTimeAndTz bs h m s u tz) :
    ∀ b r, bs = b :: r → isDigitByte b = false := by
  cases hspec with
  | dateOnly => intro b r hr; cases hr
  | withTime sep _ _ _ _ _ _ _ _ _ _ hsep _ _ _ _ _ =>
    intro b r hr
    cases hr
    rcases hsep with rfl | rfl <;> decide

theorem parseTimePart_from_spec (tailBytes : List UInt8) (h m s u : Int) (tz : Option Int)
    (hTail : SpecTimeAndTz tailBytes h m s u tz) :
    ∃ hasT tzBytes,
      parseTimePart tailBytes = some (hasT, h, m, s, u, tzBytes) ∧
      SpecTz hasT tzBytes tz := by
  cases hTail with
  | dateOnly =>
    exact ⟨false, [], by simp [parseTimePart], SpecTz.none false⟩
  | withTime sep hBytes mBytes sBytes fracBytes tzBytes _ _ _ _ _ hsep hH hM2 hS hFrac hTz =>
    rcases hH with ⟨hh1, hh2, hhdig, hhv⟩
    rcases hM2 with ⟨hm1', hm2', hmdig', hmv'⟩
    rcases hS with ⟨hs1, hs2, hsdig, hsv⟩
    have hsepBool : (sep != 32 && sep != 84) = false := by
      rcases hsep with rfl | rfl <;> decide
    have hReadH := readInt_append_stop hBytes ([58] ++ mBytes ++ [58] ++ sBytes ++ fracBytes ++ tzBytes)
      1 2 hh1 hh2 hhdig (fun b r hr => by cases hr; decide)
    have hReadM := readInt_append_stop mBytes ([58] ++ sBytes ++ fracBytes ++ tzBytes)
      1 2 hm1' hm2' hmdig' (fun b r hr => by cases hr; decide)
    have hReadS := readInt_append_stop sBytes (fracBytes ++ tzBytes) 1 2 hs1 hs2 hsdig (by
      intro b r hr
      cases hFrac with
      | empty =>
        simp only [List.nil_append] at hr
        exact (specTz_first_byte_non_digit_and_non_dot hTz b r hr).1
      | frac _ _ _ =>
        cases hr
        decide)
    have hReadF := parseFraction_from_spec fracBytes tzBytes u hFrac
      (specTz_first_byte_non_digit_and_non_dot hTz)
    refine ⟨true, tzBytes, ?_, hTz⟩
    simp only [parseTimePart, List.append_assoc, hsepBool, Bool.false_eq_true, ite_false,
      Bind.bind, Option.bind]
    simp only [List.append_assoc, List.cons_append, List.nil_append] at hReadH hReadM hReadS ⊢
    rw [hReadH]
    dsimp only
    simp only [bne_self_eq_false, Bool.false_eq_true, ite_false]
    rw [hReadM]
    dsimp only
    simp only [bne_self_eq_false, Bool.false_eq_true, ite_false]
    rw [hReadS]
    dsimp only
    rw [hReadF]
    simp only [← hhv, ← hmv', ← hsv]

theorem parseTimestamp_grammar_complete (bs : List UInt8) (pt : ParsedTimestamp)
    (hg : MatchesTimestampGrammar bs pt) :
    parseTimestamp bs = some pt := by
  rcases hg with ⟨signBytes, yBytes, mBytes, dBytes, tailBytes, neg, rawY, rfl,
    hSign, hY, hYearEq, hM, hD, hTail, hInv⟩
  rcases hY with ⟨hy1, hy2, hydig, hyv⟩
  rcases hM with ⟨hm1, hm2, hmdig, hmv⟩
  rcases hD with ⟨hd1, hd2, hddig, hdv⟩
  rcases hInv with ⟨hyNeg, hy9999, hmLo, hmHi, hdLo, hdHi, _, _, hhHi, _, hminHi, _, hsHi, _⟩
  unfold parseTimestamp
  have hSignStep :
      splitYearSign (signBytes ++ yBytes ++ [45] ++ mBytes ++ [45] ++ dBytes ++ tailBytes) =
      (neg, yBytes ++ [45] ++ mBytes ++ [45] ++ dBytes ++ tailBytes) := by
    cases hSign with
    | none =>
      simp only [List.nil_append]
      cases yBytes with
      | nil => simp at hy1
      | cons yb yr =>
        have hybd := hydig yb (by simp)
        have h45 : (yb == 45) = false := beq_false_of_ne (by
          intro h; subst h; simp at hybd)
        have h43 : (yb == 43) = false := beq_false_of_ne (by
          intro h; subst h; simp at hybd)
        simp [splitYearSign, h45, h43]
    | plus =>
      simp [splitYearSign]
    | minus =>
      simp [splitYearSign]
  simp only [hSignStep, Bind.bind, Option.bind]
  have hReadY := readInt_append_stop yBytes ([45] ++ mBytes ++ [45] ++ dBytes ++ tailBytes) 1 6
    hy1 hy2 hydig (fun b r hr => by cases hr; decide)
  have hReadM := readInt_append_stop mBytes ([45] ++ dBytes ++ tailBytes) 1 2
    hm1 hm2 hmdig (fun b r hr => by cases hr; decide)
  have hReadD := readInt_append_stop dBytes tailBytes 1 2
    hd1 hd2 hddig (specTimeAndTz_first_byte_non_digit hTail)
  simp only [List.append_assoc, List.cons_append, List.nil_append] at hReadY hReadM hReadD ⊢
  rw [hReadY]
  dsimp only
  simp only [beq_self_eq_true, ite_true]
  rw [hReadM]
  dsimp only
  simp only [beq_self_eq_true, ite_true]
  rw [hReadD]
  dsimp only
  have hyEq : (if neg then -(digitsToNat yBytes : Int) else (digitsToNat yBytes : Int)) = pt.year := by
    rw [hyv] at hYearEq
    exact hYearEq.symm
  rw [hyEq]
  have hyNotOver : (pt.year < -9999 || pt.year > 9999) = false := by
    simp only [Bool.or_eq_false_iff, decide_eq_false_iff_not, Int.not_lt]
    exact ⟨hyNeg, hy9999⟩
  simp only [hyNotOver, Bool.false_eq_true, ite_false]
  obtain ⟨hasT, tzBytes, hTimeEq, hTzSpec⟩ :=
    parseTimePart_from_spec tailBytes pt.hour pt.minute pt.sec pt.usec pt.tzSeconds hTail
  rw [hTimeEq]
  dsimp only
  rw [parseTzSuffix_from_spec hasT tzBytes pt.tzSeconds hTzSpec]
  dsimp only
  simp only [List.isEmpty_nil]
  rw [← hmv, ← hdv]
  have hCalFalse : (pt.month < 1 || pt.month > 12 || pt.day < 1 || pt.day > daysInMonth pt.year pt.month) = false := by
    simp only [Bool.or_eq_false_iff, decide_eq_false_iff_not, Int.not_lt]
    exact ⟨⟨⟨hmLo, hmHi⟩, hdLo⟩, hdHi⟩
  have hTimeFalse : (pt.hour > 23 || pt.minute > 59 || pt.sec > 59) = false := by
    simp only [Bool.or_eq_false_iff, decide_eq_false_iff_not, Int.not_lt]
    exact ⟨⟨hhHi, hminHi⟩, hsHi⟩
  simp only [hCalFalse, hTimeFalse, Bool.false_eq_true, ite_false]
  rfl

theorem parseTimestamp_iff_grammar (bs : List UInt8) (pt : ParsedTimestamp) :
    parseTimestamp bs = some pt ↔ MatchesTimestampGrammar bs pt :=
  ⟨parseTimestamp_grammar_sound bs pt, parseTimestamp_grammar_complete bs pt⟩

theorem MatchesTimestampGrammar_unique (bs : List UInt8) (pt1 pt2 : ParsedTimestamp)
    (h1 : MatchesTimestampGrammar bs pt1) (h2 : MatchesTimestampGrammar bs pt2) :
    pt1 = pt2 := by
  have hp1 := parseTimestamp_grammar_complete bs pt1 h1
  have hp2 := parseTimestamp_grammar_complete bs pt2 h2
  rw [hp1] at hp2
  exact Option.some.inj hp2

theorem specTimeAndTz_allowed {tailBytes : List UInt8} {h m s u : Int} {tz : Option Int}
    (hTail : SpecTimeAndTz tailBytes h m s u tz) :
    ∀ b ∈ tailBytes, IsAllowedTimestampByte b := by
  cases hTail with
  | dateOnly => intro b hb; simp at hb
  | withTime sep hBytes mBytes2 sBytes fracBytes tzBytes _ _ _ _ _ hsep hH hM2 hS hFrac hTz =>
    have hFracAllowed : ∀ b ∈ fracBytes, IsAllowedTimestampByte b := by
      cases hFrac with
      | empty => intro b hb; simp at hb
      | frac ds _ hdig =>
        intro b hb
        simp only [List.mem_cons] at hb
        rcases hb with rfl | hb
        · right; right; right; right; right; right; left; rfl
        · exact allDigits_allowed hdig b hb
    have hTzAllowed : ∀ b ∈ tzBytes, IsAllowedTimestampByte b := by
      cases hTz with
      | none _ => intro b hb; simp at hb
      | upperZ => intro b hb; simp at hb; subst hb; right; right; right; right; right; right; right; left; rfl
      | lowerZ => intro b hb; simp at hb; subst hb; right; right; right; right; right; right; right; right; rfl
      | offset _ _ hOff =>
        cases hOff with
        | some signB hB msB _ _ _ _ _ hbs' _ hH' hMS _ _ _ =>
          have hMSAllowed : ∀ b ∈ msB, IsAllowedTimestampByte b := by
            cases hMS with
            | none => intro b hb; simp at hb
            | mins mB _ hmB _ =>
              intro b hb
              simp only [List.mem_cons] at hb
              rcases hb with rfl | hb
              · right; right; right; right; right; left; rfl
              · exact allDigits_allowed hmB.2.2.1 b hb
            | minsSecs mB sB _ _ hmB hsB _ _ =>
              intro b hb
              simp only [List.mem_cons, List.mem_append] at hb
              rcases hb with rfl | hb | rfl | hb
              · right; right; right; right; right; left; rfl
              · exact allDigits_allowed hmB.2.2.1 b hb
              · right; right; right; right; right; left; rfl
              · exact allDigits_allowed hsB.2.2.1 b hb
          intro b hb
          simp only [List.mem_cons, List.mem_append] at hb
          rcases hb with rfl | hb | hb
          · rcases hbs' with rfl | rfl
            · right; left; rfl
            · right; right; left; rfl
          · exact allDigits_allowed hH'.2.2.1 b hb
          · exact hMSAllowed b hb
    intro b hb
    simp only [List.mem_cons, List.mem_append, List.not_mem_nil, or_false] at hb
    rcases hb with rfl | ((((((hb | rfl) | hb) | rfl) | hb) | hb) | hb)
    · rcases hsep with rfl | rfl
      · right; right; right; left; rfl
      · right; right; right; right; left; rfl
    · exact allDigits_allowed hH.2.2.1 b hb
    · right; right; right; right; right; left; rfl
    · exact allDigits_allowed hM2.2.2.1 b hb
    · right; right; right; right; right; left; rfl
    · exact allDigits_allowed hS.2.2.1 b hb
    · exact hFracAllowed b hb
    · exact hTzAllowed b hb

theorem parseTimestamp_allowed_bytes (bs : List UInt8) (pt : ParsedTimestamp)
    (hp : parseTimestamp bs = some pt) :
    ∀ b ∈ bs, IsAllowedTimestampByte b := by
  obtain ⟨signBytes, yBytes, mBytes, dBytes, tailBytes, _, _, hbs,
    hSign, hY, _, hM, hD, hTail, _⟩ := parseTimestamp_grammar_sound bs pt hp
  have hSignAllowed : ∀ b ∈ signBytes, IsAllowedTimestampByte b := by
    cases hSign with
    | none => intro b hb; simp at hb
    | plus => intro b hb; simp at hb; subst hb; right; left; rfl
    | minus => intro b hb; simp at hb; subst hb; right; right; left; rfl
  have hTailAllowed := specTimeAndTz_allowed hTail
  intro b hb
  rw [hbs] at hb
  simp only [List.mem_append, List.mem_cons, List.not_mem_nil, or_false] at hb
  rcases hb with ((((((hb | hb) | rfl) | hb) | rfl) | hb) | hb)
  · exact hSignAllowed b hb
  · exact allDigits_allowed hY.2.2.1 b hb
  · right; right; left; rfl
  · exact allDigits_allowed hM.2.2.1 b hb
  · right; right; left; rfl
  · exact allDigits_allowed hD.2.2.1 b hb
  · exact hTailAllowed b hb

theorem parseTimestamp_rejects_disallowed_byte (bs : List UInt8) (b : UInt8)
    (hmem : b ∈ bs) (hbad : ¬ IsAllowedTimestampByte b) :
    parseTimestamp bs = none := by
  cases hp : parseTimestamp bs with
  | none => rfl
  | some pt =>
    exact False.elim (hbad (parseTimestamp_allowed_bytes bs pt hp b hmem))

theorem parseTimestamp_rejects_nul (bs : List UInt8) (hmem : (0 : UInt8) ∈ bs) :
    parseTimestamp bs = none := by
  apply parseTimestamp_rejects_disallowed_byte bs 0 hmem
  intro h
  rcases h with ⟨h1, _⟩ | h2 | h3 | h4 | h5 | h6 | h7 | h8 | h9
  · simp at h1
  · cases h2
  · cases h3
  · cases h4
  · cases h5
  · cases h6
  · cases h7
  · cases h8
  · cases h9

theorem parseTimestamp_rejects_too_short (bs : List UInt8) (hlen : bs.length < 5) :
    parseTimestamp bs = none := by
  cases hp : parseTimestamp bs with
  | none => rfl
  | some pt =>
    exfalso
    obtain ⟨signBytes, yBytes, mBytes, dBytes, tailBytes, _, _, hbs,
      _, hY, _, hM, hD, _, _⟩ := parseTimestamp_grammar_sound bs pt hp
    have hlen_ge : bs.length ≥ 5 := by
      rw [hbs]
      simp only [List.length_append, List.length_cons, List.length_nil]
      have := hY.1
      have := hM.1
      have := hD.1
      omega
    omega

theorem parseTimestamp_rejects_leading_whitespace (w : UInt8) (rest : List UInt8)
    (hw : w = 32 ∨ w = 9 ∨ w = 10 ∨ w = 11 ∨ w = 12 ∨ w = 13) :
    parseTimestamp (w :: rest) = none := by
  cases hp : parseTimestamp (w :: rest) with
  | none => rfl
  | some pt =>
    exfalso
    obtain ⟨signBytes, yBytes, mBytes, dBytes, tailBytes, _, _, hbs,
      hSign, hY, _, _, _, _, _⟩ := parseTimestamp_grammar_sound (w :: rest) pt hp
    cases hSign with
    | none =>
      simp only [List.nil_append] at hbs
      cases yBytes with
      | nil => have := hY.1; simp at this
      | cons y0 yr =>
        injection hbs with hw0 _
        have hd := hY.2.2.1 y0 (by simp)
        rw [← hw0] at hd
        rcases hw with rfl | rfl | rfl | rfl | rfl | rfl <;> simp at hd
    | plus =>
      injection hbs with hw0 _
      rcases hw with rfl | rfl | rfl | rfl | rfl | rfl <;> cases hw0
    | minus =>
      injection hbs with hw0 _
      rcases hw with rfl | rfl | rfl | rfl | rfl | rfl <;> cases hw0

private theorem getLast?_append_ne {α : Type} (xs ys : List α) (hne : ys ≠ []) :
    (xs ++ ys).getLast? = ys.getLast? := by
  induction xs with
  | nil => rfl
  | cons x xs ih =>
    cases hxy : xs ++ ys with
    | nil => exact absurd (List.append_eq_nil_iff.mp hxy).2 hne
    | cons a as => simpa [List.cons_append, List.getLast?, hxy] using ih

private theorem getLast?_exists_mem {α : Type} (ys : List α) (hne : ys ≠ []) :
    ∃ y, ys.getLast? = some y ∧ y ∈ ys := by
  induction ys with
  | nil => exact absurd rfl hne
  | cons y ys ih =>
    cases ys with
    | nil => exact ⟨y, rfl, List.mem_cons_self⟩
    | cons z zs =>
      obtain ⟨w, hw1, hw2⟩ := ih (List.cons_ne_nil _ _)
      exact ⟨w, by simpa [List.getLast?] using hw1, List.mem_cons_of_mem _ hw2⟩

theorem parseTimestamp_rejects_trailing_whitespace (pfx : List UInt8) (w : UInt8)
    (hw : w = 32 ∨ w = 9 ∨ w = 10 ∨ w = 11 ∨ w = 12 ∨ w = 13) :
    parseTimestamp (pfx ++ [w]) = none := by
  cases hp : parseTimestamp (pfx ++ [w]) with
  | none => rfl
  | some pt =>
    exfalso
    obtain ⟨signBytes, yBytes, mBytes, dBytes, tailBytes, _, _, hbs,
      _, _, _, _, hD, hTail, _⟩ := parseTimestamp_grammar_sound (pfx ++ [w]) pt hp
    rcases pt with ⟨_y, _m, _d, _hr, _mn, _sc, _us, _tz⟩
    have hlast_eq : (pfx ++ [w]).getLast? = some w := by
      rw [getLast?_append_ne pfx [w] (List.cons_ne_nil _ _)]; rfl
    have htail_last : (signBytes ++ yBytes ++ [45] ++ mBytes ++ [45] ++ dBytes ++ tailBytes).getLast? = some w := by
      rw [← hbs]; exact hlast_eq
    cases hTail with
    | dateOnly =>
      simp only [List.append_nil] at htail_last
      have hne : dBytes ≠ [] := by intro h; subst h; have := hD.1; simp at this
      have hAssoc : signBytes ++ yBytes ++ [45] ++ mBytes ++ [45] ++ dBytes =
          (signBytes ++ yBytes ++ [45] ++ mBytes ++ [45]) ++ dBytes := rfl
      rw [hAssoc, getLast?_append_ne _ dBytes hne] at htail_last
      have hd := hD.2.2.1 w (List.mem_of_getLast? htail_last)
      rcases hw with rfl | rfl | rfl | rfl | rfl | rfl <;> simp at hd
    | withTime sep hBytes m2 sBytes fracBytes tzBytes _ _ _ _ _ _ _ _ hS hFrac hTz =>
      have hne_tail :
          (sep :: (hBytes ++ [58] ++ m2 ++ [58] ++ sBytes ++ fracBytes ++ tzBytes)) ≠ [] := by
        simp
      have hAssoc1 : signBytes ++ yBytes ++ [45] ++ mBytes ++ [45] ++ dBytes ++
            (sep :: (hBytes ++ [58] ++ m2 ++ [58] ++ sBytes ++ fracBytes ++ tzBytes)) =
          (signBytes ++ yBytes ++ [45] ++ mBytes ++ [45] ++ dBytes) ++
            (sep :: (hBytes ++ [58] ++ m2 ++ [58] ++ sBytes ++ fracBytes ++ tzBytes)) := rfl
      rw [hAssoc1, getLast?_append_ne _ _ hne_tail] at htail_last
      cases hTz with
      | upperZ =>
        have hA2 : sep :: (hBytes ++ [58] ++ m2 ++ [58] ++ sBytes ++ fracBytes ++ [90]) =
            (sep :: (hBytes ++ [58] ++ m2 ++ [58] ++ sBytes ++ fracBytes)) ++ [90] := by
          simp [List.append_assoc]
        rw [hA2, getLast?_append_ne _ [90] (List.cons_ne_nil _ _)] at htail_last
        rcases hw with rfl | rfl | rfl | rfl | rfl | rfl <;> cases htail_last
      | lowerZ =>
        have hA2 : sep :: (hBytes ++ [58] ++ m2 ++ [58] ++ sBytes ++ fracBytes ++ [122]) =
            (sep :: (hBytes ++ [58] ++ m2 ++ [58] ++ sBytes ++ fracBytes)) ++ [122] := by
          simp [List.append_assoc]
        rw [hA2, getLast?_append_ne _ [122] (List.cons_ne_nil _ _)] at htail_last
        rcases hw with rfl | rfl | rfl | rfl | rfl | rfl <;> cases htail_last
      | offset offBytes _ hOff =>
        cases hOff with
        | some signB hB msB _ _ _ _ _ _ _ hH' hMS _ _ _ =>
          have hne_off : (signB :: (hB ++ msB)) ≠ [] := by simp
          have hA2 : sep :: (hBytes ++ [58] ++ m2 ++ [58] ++ sBytes ++ fracBytes ++ (signB :: (hB ++ msB))) =
              (sep :: (hBytes ++ [58] ++ m2 ++ [58] ++ sBytes ++ fracBytes)) ++ (signB :: (hB ++ msB)) := by
            simp [List.append_assoc]
          rw [hA2, getLast?_append_ne _ _ hne_off] at htail_last
          cases hMS with
          | none =>
            simp only [List.append_nil] at htail_last
            have hneH : hB ≠ [] := by intro h; subst h; have := hH'.1; simp at this
            have hA3 : signB :: hB = [signB] ++ hB := rfl
            rw [hA3, getLast?_append_ne [signB] hB hneH] at htail_last
            have hd := hH'.2.2.1 w (List.mem_of_getLast? htail_last)
            rcases hw with rfl | rfl | rfl | rfl | rfl | rfl <;> simp at hd
          | mins mB _ hmB _ =>
            have hneM : mB ≠ [] := by intro h; subst h; have := hmB.1; simp at this
            have hA3 : signB :: (hB ++ 58 :: mB) = (signB :: hB ++ [58]) ++ mB := by
              simp [List.append_assoc]
            rw [hA3, getLast?_append_ne _ mB hneM] at htail_last
            have hd := hmB.2.2.1 w (List.mem_of_getLast? htail_last)
            rcases hw with rfl | rfl | rfl | rfl | rfl | rfl <;> simp at hd
          | minsSecs mB sB _ _ _ hsB _ _ =>
            have hneS : sB ≠ [] := by intro h; subst h; have := hsB.1; simp at this
            have hA3 : signB :: (hB ++ 58 :: (mB ++ 58 :: sB)) =
                (signB :: hB ++ [58] ++ mB ++ [58]) ++ sB := by
              simp [List.append_assoc]
            rw [hA3, getLast?_append_ne _ sB hneS] at htail_last
            have hd := hsB.2.2.1 w (List.mem_of_getLast? htail_last)
            rcases hw with rfl | rfl | rfl | rfl | rfl | rfl <;> simp at hd
      | none _ =>
        cases hFrac with
        | frac ds hds hdig =>
          have hneD : ds ≠ [] := by intro h; subst h; simp at hds
          have hA2 : sep :: (hBytes ++ [58] ++ m2 ++ [58] ++ sBytes ++ (46 :: ds) ++ []) =
              (sep :: (hBytes ++ [58] ++ m2 ++ [58] ++ sBytes ++ [46])) ++ ds := by
            simp [List.append_assoc]
          rw [hA2, getLast?_append_ne _ ds hneD] at htail_last
          have hd := hdig w (List.mem_of_getLast? htail_last)
          rcases hw with rfl | rfl | rfl | rfl | rfl | rfl <;> simp at hd
        | empty =>
          have hneS : sBytes ≠ [] := by intro h; subst h; have := hS.1; simp at this
          have hA2 : sep :: (hBytes ++ [58] ++ m2 ++ [58] ++ sBytes ++ [] ++ []) =
              (sep :: (hBytes ++ [58] ++ m2 ++ [58])) ++ sBytes := by
            simp [List.append_assoc]
          rw [hA2, getLast?_append_ne _ sBytes hneS] at htail_last
          have hd := hS.2.2.1 w (List.mem_of_getLast? htail_last)
          rcases hw with rfl | rfl | rfl | rfl | rfl | rfl <;> simp at hd

theorem parseTimestamp_rejects_date_only_z
    (signBytes yBytes mBytes dBytes tail : List UInt8) (neg : Bool) (rawY month day : Int) (z : UInt8)
    (hSign : SpecYearSign signBytes neg)
    (hY : DigitField yBytes 1 6 rawY)
    (hM : DigitField mBytes 1 2 month)
    (hD : DigitField dBytes 1 2 day)
    (hz : z = 90 ∨ z = 122) :
    parseTimestamp (signBytes ++ yBytes ++ [45] ++ mBytes ++ [45] ++ dBytes ++ z :: tail) = none := by
  have hSignStep :
      splitYearSign (signBytes ++ yBytes ++ [45] ++ mBytes ++ [45] ++ dBytes ++ z :: tail) =
      (neg, yBytes ++ [45] ++ mBytes ++ [45] ++ dBytes ++ z :: tail) := by
    cases hSign with
    | none =>
      simp only [List.nil_append]
      cases yBytes with
      | nil => have := hY.1; simp at this
      | cons yb yr =>
        have hybd := hY.2.2.1 yb (by simp)
        have h45 : (yb == 45) = false := beq_false_of_ne (by intro h; subst h; simp at hybd)
        have h43 : (yb == 43) = false := beq_false_of_ne (by intro h; subst h; simp at hybd)
        simp [splitYearSign, h45, h43]
    | plus => simp [splitYearSign]
    | minus => simp [splitYearSign]
  have hnz : isDigitByte z = false ∧ (z != 32 && z != 84) = true := by
    rcases hz with rfl | rfl <;> exact ⟨by decide, by decide⟩
  have hReadY := readInt_append_stop yBytes ([45] ++ mBytes ++ [45] ++ dBytes ++ z :: tail) 1 6
    hY.1 hY.2.1 hY.2.2.1 (fun b r hr => by cases hr; decide)
  have hReadM := readInt_append_stop mBytes ([45] ++ dBytes ++ z :: tail) 1 2
    hM.1 hM.2.1 hM.2.2.1 (fun b r hr => by cases hr; decide)
  have hReadD := readInt_append_stop dBytes (z :: tail) 1 2
    hD.1 hD.2.1 hD.2.2.1 (fun b r hr => by cases hr; exact hnz.1)
  unfold parseTimestamp
  rw [hSignStep]
  simp only [Bind.bind, Option.bind, List.append_assoc, List.cons_append, List.nil_append] at *
  rw [hReadY]
  dsimp only
  simp only [beq_self_eq_true, ite_true]
  rw [hReadM]
  dsimp only
  simp only [beq_self_eq_true, ite_true]
  rw [hReadD]
  dsimp only
  by_cases hyBad : ((if neg then -(digitsToNat yBytes : Int) else (digitsToNat yBytes : Int)) < -9999 ||
      (if neg then -(digitsToNat yBytes : Int) else (digitsToNat yBytes : Int)) > 9999) = true
  · simp [hyBad]
  · simp [hyBad, parseTimePart, hnz.2]

theorem parseTimestamp_rejects_invalid_calendar
    (signBytes yBytes mBytes dBytes tail : List UInt8) (neg : Bool) (rawY month day : Int)
    (hSign : SpecYearSign signBytes neg)
    (hY : DigitField yBytes 1 6 rawY)
    (hM : DigitField mBytes 1 2 month)
    (hD : DigitField dBytes 1 2 day)
    (hstop : tail = [] ∨ ∃ b r, tail = b :: r ∧ isDigitByte b = false)
    (hcal : month < 1 ∨ month > 12 ∨ day < 1 ∨ day > daysInMonth (if neg then -rawY else rawY) month) :
    parseTimestamp (signBytes ++ yBytes ++ [45] ++ mBytes ++ [45] ++ dBytes ++ tail) = none := by
  have hSignStep :
      splitYearSign (signBytes ++ yBytes ++ [45] ++ mBytes ++ [45] ++ dBytes ++ tail) =
      (neg, yBytes ++ [45] ++ mBytes ++ [45] ++ dBytes ++ tail) := by
    cases hSign with
    | none =>
      simp only [List.nil_append]
      cases yBytes with
      | nil => have := hY.1; simp at this
      | cons yb yr =>
        have hybd := hY.2.2.1 yb (by simp)
        have h45 : (yb == 45) = false := beq_false_of_ne (by intro h; subst h; simp at hybd)
        have h43 : (yb == 43) = false := beq_false_of_ne (by intro h; subst h; simp at hybd)
        simp [splitYearSign, h45, h43]
    | plus => simp [splitYearSign]
    | minus => simp [splitYearSign]
  have hReadY := readInt_append_stop yBytes ([45] ++ mBytes ++ [45] ++ dBytes ++ tail) 1 6
    hY.1 hY.2.1 hY.2.2.1 (fun b r hr => by cases hr; decide)
  have hReadM := readInt_append_stop mBytes ([45] ++ dBytes ++ tail) 1 2
    hM.1 hM.2.1 hM.2.2.1 (fun b r hr => by cases hr; decide)
  have hReadD := readInt_append_stop dBytes tail 1 2
    hD.1 hD.2.1 hD.2.2.1 (fun b r hr => by
      rcases hstop with hnil | ⟨b', r', htail, hnd⟩
      · subst hnil; cases hr
      · rw [htail] at hr; cases hr; exact hnd)
  unfold parseTimestamp
  rw [hSignStep]
  simp only [Bind.bind, Option.bind, List.append_assoc, List.cons_append, List.nil_append] at *
  rw [hReadY]
  dsimp only
  simp only [beq_self_eq_true, ite_true]
  rw [hReadM]
  dsimp only
  simp only [beq_self_eq_true, ite_true]
  rw [hReadD]
  dsimp only
  by_cases hyBad : ((if neg then -(digitsToNat yBytes : Int) else (digitsToNat yBytes : Int)) < -9999 ||
      (if neg then -(digitsToNat yBytes : Int) else (digitsToNat yBytes : Int)) > 9999) = true
  · simp [hyBad]
  · simp only [hyBad, Bool.false_eq_true, ite_false]
    cases ht : parseTimePart tail with
    | none => rfl
    | some tr =>
      rcases tr with ⟨hasT, hour, min, sec, usec, rest7⟩
      dsimp only
      cases htz : parseTzSuffix hasT rest7 with
      | none => rfl
      | some tzr =>
        rcases tzr with ⟨tzSec, rest8⟩
        dsimp only
        by_cases hne : (!rest8.isEmpty) = true
        · simp only [hne, ite_true]
        · have hcalTrue : ((digitsToNat mBytes : Int) < 1 || (digitsToNat mBytes : Int) > 12 ||
              (digitsToNat dBytes : Int) < 1 ||
              (digitsToNat dBytes : Int) > daysInMonth (if neg then -(digitsToNat yBytes : Int) else (digitsToNat yBytes : Int))
                (digitsToNat mBytes : Int)) = true := by
            rw [← hY.2.2.2, ← hM.2.2.2, ← hD.2.2.2]
            rcases hcal with h1 | h2 | h3 | h4
            · simp [h1]
            · simp [h2]
            · simp [h3]
            · simp [h4]
          simp [hne, hcalTrue]

theorem parseTimestamp_rejects_year_gt_9999_input
    (signBytes yBytes mBytes restAfterMonth : List UInt8) (rawY month : Int)
    (hSign : signBytes = [] ∨ signBytes = [43])
    (hY : DigitField yBytes 1 6 rawY) (hyGt : rawY > 9999)
    (hM : DigitField mBytes 1 2 month) :
    parseTimestamp (signBytes ++ yBytes ++ [45] ++ mBytes ++ [45] ++ restAfterMonth) = none := by
  have hSignStep :
      splitYearSign (signBytes ++ yBytes ++ [45] ++ mBytes ++ [45] ++ restAfterMonth) =
      (false, yBytes ++ [45] ++ mBytes ++ [45] ++ restAfterMonth) := by
    rcases hSign with rfl | rfl
    · simp only [List.nil_append]
      cases yBytes with
      | nil => have := hY.1; simp at this
      | cons yb yr =>
        have hybd := hY.2.2.1 yb (by simp)
        have h45 : (yb == 45) = false := beq_false_of_ne (by intro h; subst h; simp at hybd)
        have h43 : (yb == 43) = false := beq_false_of_ne (by intro h; subst h; simp at hybd)
        simp [splitYearSign, h45, h43]
    · simp [splitYearSign]
  have hReadY := readInt_append_stop yBytes ([45] ++ mBytes ++ [45] ++ restAfterMonth) 1 6
    hY.1 hY.2.1 hY.2.2.1 (fun b r hr => by cases hr; decide)
  have hReadM := readInt_append_stop mBytes ([45] ++ restAfterMonth) 1 2
    hM.1 hM.2.1 hM.2.2.1 (fun b r hr => by cases hr; decide)
  unfold parseTimestamp
  rw [hSignStep]
  simp only [Bind.bind, Option.bind, List.append_assoc, List.cons_append, List.nil_append] at *
  rw [hReadY]
  dsimp only
  simp only [beq_self_eq_true, ite_true]
  rw [hReadM]
  dsimp only
  simp only [beq_self_eq_true, ite_true]
  cases hd : readInt restAfterMonth 1 2 with
  | none => rfl
  | some dr =>
    rcases dr with ⟨day, rest6⟩
    dsimp only
    simp only [Bool.false_eq_true, ite_false]
    have hyCond : ((digitsToNat yBytes : Int) < -9999 || (digitsToNat yBytes : Int) > 9999) = true := by
      rw [← hY.2.2.2]
      simp [hyGt]
    rw [hyCond]
    rfl

theorem parseTimestamp_rejects_year_lt_neg9999_input
    (yBytes mBytes restAfterMonth : List UInt8) (rawY month : Int)
    (hY : DigitField yBytes 1 6 rawY) (hyGt : rawY > 9999)
    (hM : DigitField mBytes 1 2 month) :
    parseTimestamp ([45] ++ yBytes ++ [45] ++ mBytes ++ [45] ++ restAfterMonth) = none := by
  have hSignStep :
      splitYearSign ([45] ++ yBytes ++ [45] ++ mBytes ++ [45] ++ restAfterMonth) =
      (true, yBytes ++ [45] ++ mBytes ++ [45] ++ restAfterMonth) := by
    simp [splitYearSign]
  have hReadY := readInt_append_stop yBytes ([45] ++ mBytes ++ [45] ++ restAfterMonth) 1 6
    hY.1 hY.2.1 hY.2.2.1 (fun b r hr => by cases hr; decide)
  have hReadM := readInt_append_stop mBytes ([45] ++ restAfterMonth) 1 2
    hM.1 hM.2.1 hM.2.2.1 (fun b r hr => by cases hr; decide)
  unfold parseTimestamp
  rw [hSignStep]
  simp only [Bind.bind, Option.bind, List.append_assoc, List.cons_append, List.nil_append] at *
  rw [hReadY]
  dsimp only
  simp only [beq_self_eq_true, ite_true]
  rw [hReadM]
  dsimp only
  simp only [beq_self_eq_true, ite_true]
  cases hd : readInt restAfterMonth 1 2 with
  | none => rfl
  | some dr =>
    rcases dr with ⟨day, rest6⟩
    dsimp only
    have hyCond : (-(digitsToNat yBytes : Int) < -9999 || -(digitsToNat yBytes : Int) > 9999) = true := by
      rw [← hY.2.2.2]
      have hlt : -rawY < -9999 := by omega
      simp [hlt]
    rw [hyCond]
    rfl

theorem parseTimestamp_calendar_and_epoch_bounds (bs : List UInt8) (pt : ParsedTimestamp)
    (hp : parseTimestamp bs = some pt) :
    TimestampInvariant pt ∧
    let dt := buildDateTime pt
    dt.year = pt.year ∧ dt.month = pt.month ∧ dt.day = pt.day ∧
    dt.hour = pt.hour ∧ dt.minute = pt.minute ∧ dt.sec = pt.sec ∧ dt.usec = pt.usec ∧
    (-9223372036854775808 : Int) ≤ dt.time ∧ dt.time ≤ 9223372036854775807 := by
  have hinv := parseTimestamp_sound bs pt hp
  have hdt := buildDateTime_preserves_fields_and_bounds pt hinv
  rcases hdt with ⟨h1, h2, h3, h4, h5, h6, h7, _, _, _, _, _, _, ht1, ht2⟩
  exact ⟨hinv, h1, h2, h3, h4, h5, h6, h7, by omega, by omega⟩

/-!
  Fractional-second Truncation & Zero-Padding, and Equivalences (`T` = `' '`, `Z` = `+00:00`)
-/

theorem parseFraction_truncates_beyond_6 (ds6 extra rest : List UInt8)
    (h6 : ds6.length = 6) (hdig6 : AllDigits ds6) (hdigE : AllDigits extra)
    (hstop : ∀ b r, rest = b :: r → isDigitByte b = false) :
    parseFraction (46 :: (ds6 ++ extra ++ rest)) = parseFraction (46 :: (ds6 ++ rest)) := by
  have hdigAll : AllDigits (ds6 ++ extra) := by
    intro b hb
    rcases List.mem_append.mp hb with hb1 | hb2
    · exact hdig6 b hb1
    · exact hdigE b hb2
  have htake1 := takeAllDigits_append_stop (ds6 ++ extra) rest hdigAll hstop
  have htake2 := takeAllDigits_append_stop ds6 rest hdig6 hstop
  have htake6 : (ds6 ++ extra).take 6 = ds6 := by
    rw [List.take_append_of_le_length (by omega), List.take_of_length_le (by omega)]
  have htake6b : ds6.take 6 = ds6 := List.take_of_length_le (by omega)
  have hlen1 : 6 - ((ds6 ++ extra).take 6).length = 0 := by rw [htake6, h6]
  have hlen2 : 6 - (ds6.take 6).length = 0 := by rw [htake6b, h6]
  have hne1 : ((ds6 ++ extra).length == 0) = false := by
    simp [List.length_append, h6]
  have hne2 : (ds6.length == 0) = false := by simp [h6]
  simp only [parseFraction, beq_self_eq_true, ite_true, List.append_assoc] at *
  rw [htake1, htake2]
  simp only [hne1, hne2, Bool.false_eq_true, ite_false, htake6, htake6b]

theorem parseFraction_zero_pads_short (ds rest : List UInt8)
    (hne : 1 ≤ ds.length) (hle : ds.length ≤ 6) (hdig : AllDigits ds)
    (hstop : ∀ b r, rest = b :: r → isDigitByte b = false) :
    parseFraction (46 :: (ds ++ rest)) =
      some ((digitsToNat ds : Int) * (pow10 (6 - ds.length) : Int), rest) := by
  have htake := takeAllDigits_append_stop ds rest hdig hstop
  have hne0 : (ds.length == 0) = false := beq_false_of_ne (by omega)
  have htake6 : ds.take 6 = ds := List.take_of_length_le hle
  simp only [parseFraction, beq_self_eq_true, ite_true]
  rw [htake]
  simp [hne0, htake6]

theorem parseFraction_one_digit (d : UInt8) (rest : List UInt8)
    (hd : 48 ≤ d.toNat ∧ d.toNat ≤ 57)
    (hstop : ∀ b r, rest = b :: r → isDigitByte b = false) :
    parseFraction (46 :: d :: rest) =
      some (((d.toNat - 48 : Nat) : Int) * 100000, rest) := by
  have h := parseFraction_zero_pads_short [d] rest (by simp) (by simp)
    (fun b hb => by simp at hb; subst hb; exact hd) hstop
  simpa [digitsToNat, pow10] using h

theorem parseTimestamp_fraction_truncates_beyond_6
    (signBytes yBytes mBytes dBytes hBytes minBytes sBytes ds6 extra tzBytes : List UInt8)
    (sep : UInt8) (hsep : sep = 32 ∨ sep = 84)
    (hSign : SpecYearSign signBytes neg)
    (hY : DigitField yBytes 1 6 rawY) (hM : DigitField mBytes 1 2 month) (hD : DigitField dBytes 1 2 day)
    (hH : DigitField hBytes 1 2 hour) (hMin : DigitField minBytes 1 2 minVal) (hS : DigitField sBytes 1 2 sec)
    (h6 : ds6.length = 6) (hdig6 : AllDigits ds6) (hdigE : AllDigits extra)
    (htz : tzBytes = [] ∨ ∃ b r, tzBytes = b :: r ∧ isDigitByte b = false) :
    parseTimestamp
      (signBytes ++ yBytes ++ [45] ++ mBytes ++ [45] ++ dBytes ++
       [sep] ++ hBytes ++ [58] ++ minBytes ++ [58] ++ sBytes ++ [46] ++ ds6 ++ extra ++ tzBytes) =
    parseTimestamp
      (signBytes ++ yBytes ++ [45] ++ mBytes ++ [45] ++ dBytes ++
       [sep] ++ hBytes ++ [58] ++ minBytes ++ [58] ++ sBytes ++ [46] ++ ds6 ++ tzBytes) := by
  have hstop : ∀ b r, tzBytes = b :: r → isDigitByte b = false := by
    intro b r hr
    rcases htz with hnil | ⟨b', r', hEq, hnd⟩
    · subst hnil; cases hr
    · rw [hEq] at hr; cases hr; exact hnd
  have hSignStep : ∀ rest,
      splitYearSign (signBytes ++ yBytes ++ [45] ++ mBytes ++ [45] ++ dBytes ++ rest) =
      (neg, yBytes ++ [45] ++ mBytes ++ [45] ++ dBytes ++ rest) := by
    intro rest
    cases hSign with
    | none =>
      simp only [List.nil_append]
      cases yBytes with
      | nil => have := hY.1; simp at this
      | cons yb yr =>
        have hybd := hY.2.2.1 yb (by simp)
        have h45 : (yb == 45) = false := beq_false_of_ne (by intro h; subst h; simp at hybd)
        have h43 : (yb == 43) = false := beq_false_of_ne (by intro h; subst h; simp at hybd)
        simp [splitYearSign, h45, h43]
    | plus => simp [splitYearSign]
    | minus => simp [splitYearSign]
  have hsepDig : isDigitByte sep = false := by rcases hsep with rfl | rfl <;> decide
  have hsepBool : (sep != 32 && sep != 84) = false := by rcases hsep with rfl | rfl <;> decide
  have hReadY1 := readInt_append_stop yBytes
    ([45] ++ mBytes ++ [45] ++ dBytes ++ [sep] ++ hBytes ++ [58] ++ minBytes ++ [58] ++ sBytes ++ [46] ++ ds6 ++ extra ++ tzBytes)
    1 6 hY.1 hY.2.1 hY.2.2.1 (fun b r hr => by cases hr; decide)
  have hReadY2 := readInt_append_stop yBytes
    ([45] ++ mBytes ++ [45] ++ dBytes ++ [sep] ++ hBytes ++ [58] ++ minBytes ++ [58] ++ sBytes ++ [46] ++ ds6 ++ tzBytes)
    1 6 hY.1 hY.2.1 hY.2.2.1 (fun b r hr => by cases hr; decide)
  have hReadM1 := readInt_append_stop mBytes
    ([45] ++ dBytes ++ [sep] ++ hBytes ++ [58] ++ minBytes ++ [58] ++ sBytes ++ [46] ++ ds6 ++ extra ++ tzBytes)
    1 2 hM.1 hM.2.1 hM.2.2.1 (fun b r hr => by cases hr; decide)
  have hReadM2 := readInt_append_stop mBytes
    ([45] ++ dBytes ++ [sep] ++ hBytes ++ [58] ++ minBytes ++ [58] ++ sBytes ++ [46] ++ ds6 ++ tzBytes)
    1 2 hM.1 hM.2.1 hM.2.2.1 (fun b r hr => by cases hr; decide)
  have hReadD1 := readInt_append_stop dBytes
    ([sep] ++ hBytes ++ [58] ++ minBytes ++ [58] ++ sBytes ++ [46] ++ ds6 ++ extra ++ tzBytes)
    1 2 hD.1 hD.2.1 hD.2.2.1 (fun b r hr => by cases hr; exact hsepDig)
  have hReadD2 := readInt_append_stop dBytes
    ([sep] ++ hBytes ++ [58] ++ minBytes ++ [58] ++ sBytes ++ [46] ++ ds6 ++ tzBytes)
    1 2 hD.1 hD.2.1 hD.2.2.1 (fun b r hr => by cases hr; exact hsepDig)
  have hReadH1 := readInt_append_stop hBytes
    ([58] ++ minBytes ++ [58] ++ sBytes ++ [46] ++ ds6 ++ extra ++ tzBytes)
    1 2 hH.1 hH.2.1 hH.2.2.1 (fun b r hr => by cases hr; decide)
  have hReadH2 := readInt_append_stop hBytes
    ([58] ++ minBytes ++ [58] ++ sBytes ++ [46] ++ ds6 ++ tzBytes)
    1 2 hH.1 hH.2.1 hH.2.2.1 (fun b r hr => by cases hr; decide)
  have hReadMin1 := readInt_append_stop minBytes
    ([58] ++ sBytes ++ [46] ++ ds6 ++ extra ++ tzBytes)
    1 2 hMin.1 hMin.2.1 hMin.2.2.1 (fun b r hr => by cases hr; decide)
  have hReadMin2 := readInt_append_stop minBytes
    ([58] ++ sBytes ++ [46] ++ ds6 ++ tzBytes)
    1 2 hMin.1 hMin.2.1 hMin.2.2.1 (fun b r hr => by cases hr; decide)
  have hReadS1 := readInt_append_stop sBytes
    ([46] ++ ds6 ++ extra ++ tzBytes)
    1 2 hS.1 hS.2.1 hS.2.2.1 (fun b r hr => by cases hr; decide)
  have hReadS2 := readInt_append_stop sBytes
    ([46] ++ ds6 ++ tzBytes)
    1 2 hS.1 hS.2.1 hS.2.2.1 (fun b r hr => by cases hr; decide)
  have hFracEq := parseFraction_truncates_beyond_6 ds6 extra tzBytes h6 hdig6 hdigE hstop
  have hTimeEq :
      parseTimePart ([sep] ++ hBytes ++ [58] ++ minBytes ++ [58] ++ sBytes ++ [46] ++ ds6 ++ extra ++ tzBytes) =
      parseTimePart ([sep] ++ hBytes ++ [58] ++ minBytes ++ [58] ++ sBytes ++ [46] ++ ds6 ++ tzBytes) := by
    simp only [parseTimePart, List.append_assoc, List.cons_append, List.nil_append,
      hsepBool, Bool.false_eq_true, ite_false, Bind.bind, Option.bind] at *
    rw [hReadH1, hReadH2]
    dsimp only
    simp only [bne_self_eq_false, Bool.false_eq_true, ite_false]
    rw [hReadMin1, hReadMin2]
    dsimp only
    simp only [bne_self_eq_false, Bool.false_eq_true, ite_false]
    rw [hReadS1, hReadS2]
    dsimp only
    have hFracEq' : parseFraction (46 :: (ds6 ++ (extra ++ tzBytes))) =
        parseFraction (46 :: (ds6 ++ tzBytes)) := by
      simpa [List.append_assoc] using hFracEq
    rw [hFracEq']
  unfold parseTimestamp
  simp only [List.append_assoc, List.cons_append, List.nil_append, Bind.bind, Option.bind] at hSignStep hReadY1 hReadY2 hReadM1 hReadM2 hReadD1 hReadD2 hTimeEq ⊢
  rw [hSignStep _, hSignStep _]
  dsimp only
  rw [hReadY1, hReadY2]
  dsimp only
  simp only [beq_self_eq_true, ite_true]
  rw [hReadM1, hReadM2]
  dsimp only
  simp only [beq_self_eq_true, ite_true]
  rw [hReadD1, hReadD2]
  dsimp only
  by_cases hyBad : ((if neg then -(digitsToNat yBytes : Int) else (digitsToNat yBytes : Int)) < -9999 ||
      (if neg then -(digitsToNat yBytes : Int) else (digitsToNat yBytes : Int)) > 9999) = true
  · simp [hyBad]
  · simp only [hyBad, Bool.false_eq_true, ite_false]
    have hTimeEq' :
        parseTimePart (sep :: (hBytes ++ 58 :: (minBytes ++ 58 :: (sBytes ++ 46 :: (ds6 ++ (extra ++ tzBytes)))))) =
        parseTimePart (sep :: (hBytes ++ 58 :: (minBytes ++ 58 :: (sBytes ++ 46 :: (ds6 ++ tzBytes))))) := by
      simpa [List.append_assoc] using hTimeEq
    rw [hTimeEq']

private theorem unique_split_of_absent {α : Type} [DecidableEq α] (x : α) :
    ∀ (a1 b1 a2 b2 : List α),
      a1 ++ [x] ++ b1 = a2 ++ [x] ++ b2 →
      x ∉ a2 → x ∉ b2 →
      a1 = a2 ∧ b1 = b2 := by
  intro a1
  induction a1 with
  | nil =>
    intro b1 a2 b2 h ha2 hb2
    cases a2 with
    | nil =>
      simp only [List.nil_append, List.singleton_append, List.cons.injEq] at h
      exact ⟨rfl, h.2⟩
    | cons z zs =>
      simp only [List.nil_append, List.cons_append, List.cons.injEq] at h
      exfalso
      exact ha2 (h.1 ▸ List.mem_cons_self)
  | cons y ys ih =>
    intro b1 a2 b2 h ha2 hb2
    cases a2 with
    | nil =>
      simp only [List.nil_append, List.cons_append, List.cons.injEq] at h
      exfalso
      rcases h with ⟨rfl, htail⟩
      have : y ∈ b2 := htail ▸ (by simp)
      exact hb2 this
    | cons z zs =>
      simp only [List.cons_append, List.cons.injEq] at h
      rcases h with ⟨rfl, htail⟩
      have hnotA : x ∉ zs := fun hm => ha2 (List.mem_cons_of_mem _ hm)
      have ⟨h1, h2⟩ := ih b1 zs b2 (by simpa [List.append_assoc] using htail) hnotA hb2
      exact ⟨congrArg (List.cons y) h1, h2⟩

theorem parseTimestamp_T_equiv_space (pfx rest : List UInt8) :
    parseTimestamp (pfx ++ [84] ++ rest) = parseTimestamp (pfx ++ [32] ++ rest) := by
  have hswap : ∀ s1 s2 (hs1 : s1 = 84 ∨ s1 = 32) (hs2 : s2 = 84 ∨ s2 = 32) p r (pt' : ParsedTimestamp),
      MatchesTimestampGrammar (p ++ [s1] ++ r) pt' →
      MatchesTimestampGrammar (p ++ [s2] ++ r) pt' := by
    intro s1 s2 hs1 hs2 p r pt' ⟨sb, yb, mb, db, tb, neg, rawY, hEq, hs, hy, hye, hm, hd, ht, hinv⟩
    rcases pt' with ⟨py', pm', pd', phr', pmn', psc', pus', ptz'⟩
    have hdateNo : s1 ∉ sb ++ yb ++ [45] ++ mb ++ [45] ++ db := by
      intro hb
      have h1 : s1 ∈ (sb ++ yb) ++ (45 :: (mb ++ (45 :: db))) := by
        simpa [List.append_assoc] using hb
      rcases List.mem_append.mp h1 with hSY | hMD
      · rcases List.mem_append.mp hSY with hS' | hY'
        · cases hs with
          | none => simp at hS'
          | plus => simp at hS'; rcases hs1 with rfl | rfl <;> simp at hS'
          | minus => simp at hS'; rcases hs1 with rfl | rfl <;> simp at hS'
        · have := hy.2.2.1 s1 hY'; rcases hs1 with rfl | rfl <;> simp at this
      · rcases List.mem_cons.mp hMD with h45 | hMD2
        · rcases hs1 with rfl | rfl <;> cases h45
        · rcases List.mem_append.mp hMD2 with hM' | hD2
          · have := hm.2.2.1 s1 hM'; rcases hs1 with rfl | rfl <;> simp at this
          · rcases List.mem_cons.mp hD2 with h45' | hD'
            · rcases hs1 with rfl | rfl <;> cases h45'
            · have := hd.2.2.1 s1 hD'; rcases hs1 with rfl | rfl <;> simp at this
    cases ht with
    | dateOnly =>
      exfalso
      have hmem : s1 ∈ p ++ [s1] ++ r := by simp
      rw [hEq] at hmem
      exact hdateNo (by simpa [List.append_assoc, List.append_nil] using hmem)
    | withTime sep hb2 mb2 sb2 fb2 tzb h_ m_ s_ u_ tz_ hsep hH hM2 hS hFrac hTz =>
      have htailNo : s1 ∉ hb2 ++ [58] ++ mb2 ++ [58] ++ sb2 ++ fb2 ++ tzb := by
        intro hb
        simp only [List.mem_append, List.mem_cons, List.not_mem_nil, or_false] at hb
        rcases hb with ((((((h1 | h2) | h3) | h4) | h5) | h6) | h7)
        · have := hH.2.2.1 s1 h1; rcases hs1 with rfl | rfl <;> simp at this
        · rcases hs1 with rfl | rfl <;> simp at h2
        · have := hM2.2.2.1 s1 h3; rcases hs1 with rfl | rfl <;> simp at this
        · rcases hs1 with rfl | rfl <;> simp at h4
        · have := hS.2.2.1 s1 h5; rcases hs1 with rfl | rfl <;> simp at this
        · cases hFrac with
          | empty => simp at h6
          | frac ds _ hdig =>
            simp only [List.mem_cons] at h6
            rcases h6 with hdot | hd'
            · rcases hs1 with rfl | rfl <;> simp at hdot
            · have := hdig s1 hd'; rcases hs1 with rfl | rfl <;> simp at this
        · cases hTz with
          | none _ => simp at h7
          | upperZ => simp at h7; rcases hs1 with rfl | rfl <;> simp at h7
          | lowerZ => simp at h7; rcases hs1 with rfl | rfl <;> simp at h7
          | offset _ _ hOff =>
            cases hOff with
            | some signB hB msB _ _ _ _ _ hbs' _ hH' hMS _ _ _ =>
              simp only [List.mem_cons, List.mem_append] at h7
              rcases h7 with h7s | h7' | h7'
              · rcases hbs' with rfl | rfl <;> rcases hs1 with rfl | rfl <;> simp at h7s
              · have := hH'.2.2.1 s1 h7'; rcases hs1 with rfl | rfl <;> simp at this
              · cases hMS with
                | none => simp at h7'
                | mins mB _ hmB _ =>
                  simp only [List.mem_cons] at h7'
                  rcases h7' with hcol | hm'
                  · rcases hs1 with rfl | rfl <;> simp at hcol
                  · have := hmB.2.2.1 s1 hm'; rcases hs1 with rfl | rfl <;> simp at this
                | minsSecs mB sB _ _ hmB hsB _ _ =>
                  simp only [List.mem_cons, List.mem_append] at h7'
                  rcases h7' with hcol | hm' | hcol | hs'
                  · rcases hs1 with rfl | rfl <;> simp at hcol
                  · have := hmB.2.2.1 s1 hm'; rcases hs1 with rfl | rfl <;> simp at this
                  · rcases hs1 with rfl | rfl <;> simp at hcol
                  · have := hsB.2.2.1 s1 hs'; rcases hs1 with rfl | rfl <;> simp at this
      have hsepEq : s1 = sep := by
        simp only [List.append_assoc] at hEq
        have hmem : s1 ∈ p ++ ([s1] ++ r) := by simp
        rw [hEq] at hmem
        have hmem2 : s1 ∈ (sb ++ yb ++ [45] ++ mb ++ [45] ++ db) ++ ([sep] ++ (hb2 ++ [58] ++ mb2 ++ [58] ++ sb2 ++ fb2 ++ tzb)) := by
          simpa [List.append_assoc] using hmem
        rcases List.mem_append.mp hmem2 with hL | hSR
        · exfalso; exact hdateNo (by simpa [List.append_assoc] using hL)
        · rcases List.mem_cons.mp hSR with rfl | hR
          · rfl
          · exfalso; exact htailNo (by simpa [List.append_assoc] using hR)
      subst hsepEq
      have hsplit := unique_split_of_absent s1 p r
        (sb ++ yb ++ [45] ++ mb ++ [45] ++ db)
        (hb2 ++ [58] ++ mb2 ++ [58] ++ sb2 ++ fb2 ++ tzb)
        (by simpa [List.append_assoc] using hEq)
        (by simpa [List.append_assoc] using hdateNo)
        (by simpa [List.append_assoc] using htailNo)
      have hNewEq : p ++ [s2] ++ r = sb ++ yb ++ [45] ++ mb ++ [45] ++ db ++
          ([s2] ++ hb2 ++ [58] ++ mb2 ++ [58] ++ sb2 ++ fb2 ++ tzb) := by
        rw [hsplit.1, hsplit.2]
        simp [List.append_assoc]
      exact ⟨sb, yb, mb, db, ([s2] ++ hb2 ++ [58] ++ mb2 ++ [58] ++ sb2 ++ fb2 ++ tzb),
        neg, rawY, hNewEq, hs, hy, hye, hm, hd,
        SpecTimeAndTz.withTime s2 hb2 mb2 sb2 fb2 tzb phr' pmn' psc' pus' ptz'
          (Or.elim hs2 Or.inr Or.inl) hH hM2 hS hFrac hTz, hinv⟩
  have hiff : ∀ pt, parseTimestamp (pfx ++ [84] ++ rest) = some pt ↔
      parseTimestamp (pfx ++ [32] ++ rest) = some pt := by
    intro pt
    rw [parseTimestamp_iff_grammar, parseTimestamp_iff_grammar]
    exact ⟨hswap 84 32 (Or.inl rfl) (Or.inr rfl) pfx rest pt,
           hswap 32 84 (Or.inr rfl) (Or.inl rfl) pfx rest pt⟩
  cases hL : parseTimestamp (pfx ++ [84] ++ rest) with
  | none =>
    cases hR : parseTimestamp (pfx ++ [32] ++ rest) with
    | none => rfl
    | some pt =>
      have := (hiff pt).mpr hR
      rw [hL] at this
      cases this
  | some pt =>
    have := (hiff pt).mp hL
    rw [this]

private theorem dateField_no_z_no_plus (hs : SpecYearSign sb neg)
    (hy : DigitField yb 1 6 rawY) (hm : DigitField mb 1 2 month) (hd : DigitField db 1 2 day) :
    ∀ x ∈ sb ++ yb ++ [45] ++ mb ++ [45] ++ db, x ≠ 90 ∧ x ≠ 122 ∧ x ≠ 58 := by
  intro x hx
  simp only [List.mem_append, List.mem_cons, List.not_mem_nil, or_false] at hx
  rcases hx with (((((h1 | h2) | h3) | h4) | h5) | h6)
  · cases hs <;> simp at h1 <;> (try subst h1; decide)
  · have := hy.2.2.1 x h2
    refine ⟨fun h => by subst h; simp at this, fun h => by subst h; simp at this, fun h => by subst h; simp at this⟩
  · subst h3; decide
  · have := hm.2.2.1 x h4
    refine ⟨fun h => by subst h; simp at this, fun h => by subst h; simp at this, fun h => by subst h; simp at this⟩
  · subst h5; decide
  · have := hd.2.2.1 x h6
    refine ⟨fun h => by subst h; simp at this, fun h => by subst h; simp at this, fun h => by subst h; simp at this⟩

theorem parseTimestamp_Z_equiv_z (pfx : List UInt8) :
    parseTimestamp (pfx ++ [90]) = parseTimestamp (pfx ++ [122]) := by
  have hswap : ∀ z1 z2 (hz1 : z1 = 90 ∨ z1 = 122) (hz2 : z2 = 90 ∨ z2 = 122) p (pt' : ParsedTimestamp),
      MatchesTimestampGrammar (p ++ [z1]) pt' →
      MatchesTimestampGrammar (p ++ [z2]) pt' := by
    intro z1 z2 hz1 hz2 p pt' ⟨sb, yb, mb, db, tb, neg, rawY, hEq, hs, hy, hye, hm, hd, ht, hinv⟩
    rcases pt' with ⟨py, pm, pd, phr, pmn, psc, pus, ptz⟩
    cases ht with
    | dateOnly =>
      exfalso
      have hmem : z1 ∈ p ++ [z1] := by simp
      rw [hEq] at hmem
      simp only [List.append_nil] at hmem
      have hno := dateField_no_z_no_plus hs hy hm hd z1 (by simpa [List.append_assoc] using hmem)
      rcases hz1 with rfl | rfl <;> simp at hno
    | withTime sep hb2 mb2 sb2 fb2 tzb h_ m_ s_ u_ tz_ hsep hH hM2 hS hFrac hTz =>
      have htzMatch : ∃ tzPre, tzb = tzPre ++ [z1] ∧ SpecTz true (tzPre ++ [z2]) ptz := by
        have hlen := congrArg List.getLast? hEq
        have hlhs : (p ++ [z1]).getLast? = some z1 := by simp [List.getLast?_append]
        rw [hlhs] at hlen
        cases hTz with
        | none _ =>
          exfalso
          have hnoTail : z1 ∉ hb2 ++ [58] ++ mb2 ++ [58] ++ sb2 ++ fb2 := by
            intro hx
            simp only [List.mem_append, List.mem_cons, List.not_mem_nil, or_false] at hx
            rcases hx with (((((h1 | h2) | h3) | h4) | h5) | h6)
            · have := hH.2.2.1 z1 h1; rcases hz1 with rfl | rfl <;> simp at this
            · rcases hz1 with rfl | rfl <;> simp at h2
            · have := hM2.2.2.1 z1 h3; rcases hz1 with rfl | rfl <;> simp at this
            · rcases hz1 with rfl | rfl <;> simp at h4
            · have := hS.2.2.1 z1 h5; rcases hz1 with rfl | rfl <;> simp at this
            · cases hFrac with
              | empty => simp at h6
              | frac ds _ hdig =>
                simp only [List.mem_cons] at h6
                rcases h6 with hdot | hd'
                · rcases hz1 with rfl | rfl <;> simp at hdot
                · have := hdig z1 hd'; rcases hz1 with rfl | rfl <;> simp at this
          have hmem : z1 ∈ p ++ [z1] := by simp
          rw [hEq] at hmem
          have hmem2 : z1 ∈ (sb ++ yb ++ [45] ++ mb ++ [45] ++ db) ++ ([sep] ++ (hb2 ++ [58] ++ mb2 ++ [58] ++ sb2 ++ fb2)) := by
            simpa [List.append_assoc] using hmem
          rcases List.mem_append.mp hmem2 with hD | hST
          · have := dateField_no_z_no_plus hs hy hm hd z1 hD
            rcases hz1 with rfl | rfl <;> simp at this
          · rcases List.mem_cons.mp hST with hsepEq | hT
            · rcases hsep with rfl | rfl <;> rcases hz1 with rfl | rfl <;> cases hsepEq
            · exact hnoTail hT
        | upperZ =>
          rcases hz1 with rfl | rfl
          · refine ⟨[], rfl, ?_⟩
            rcases hz2 with rfl | rfl
            · exact SpecTz.upperZ
            · exact SpecTz.lowerZ
          · exfalso
            have hEq' : p ++ [122] = (sb ++ yb ++ [45] ++ mb ++ [45] ++ db ++ [sep] ++ hb2 ++ [58] ++ mb2 ++ [58] ++ sb2 ++ fb2) ++ [90] := by
              simpa [List.append_assoc] using hEq
            have hgl := congrArg List.getLast? hEq'
            rw [getLast?_append_ne p [122] (List.cons_ne_nil _ _),
                getLast?_append_ne _ [90] (List.cons_ne_nil _ _)] at hgl
            cases hgl
        | lowerZ =>
          rcases hz1 with rfl | rfl
          · exfalso
            have hEq' : p ++ [90] = (sb ++ yb ++ [45] ++ mb ++ [45] ++ db ++ [sep] ++ hb2 ++ [58] ++ mb2 ++ [58] ++ sb2 ++ fb2) ++ [122] := by
              simpa [List.append_assoc] using hEq
            have hgl := congrArg List.getLast? hEq'
            rw [getLast?_append_ne p [90] (List.cons_ne_nil _ _),
                getLast?_append_ne _ [122] (List.cons_ne_nil _ _)] at hgl
            cases hgl
          · refine ⟨[], rfl, ?_⟩
            rcases hz2 with rfl | rfl
            · exact SpecTz.upperZ
            · exact SpecTz.lowerZ
        | offset _ _ hOff =>
          exfalso
          have hlastDigit : ∃ ld, tzb.getLast? = some ld ∧ 48 ≤ ld.toNat ∧ ld.toNat ≤ 57 := by
            cases hOff with
            | some signB hB msB _ _ _ _ _ _ _ hH' hMS _ _ _ =>
              cases hMS with
              | none =>
                have hne : hB ≠ [] := by intro h0; have hl := hH'.1; simp [h0] at hl
                obtain ⟨ld, hld1, hld2⟩ := getLast?_exists_mem hB hne
                refine ⟨ld, ?_, hH'.2.2.1 ld hld2⟩
                have hA : signB :: (hB ++ []) = [signB] ++ hB := by simp
                rw [hA, getLast?_append_ne [signB] hB hne, hld1]
              | mins mB _ hmB _ =>
                have hne : mB ≠ [] := by intro h0; have hl := hmB.1; simp [h0] at hl
                obtain ⟨ld, hld1, hld2⟩ := getLast?_exists_mem mB hne
                refine ⟨ld, ?_, hmB.2.2.1 ld hld2⟩
                have hA : signB :: (hB ++ 58 :: mB) = (signB :: hB ++ [58]) ++ mB := by
                  simp [List.append_assoc]
                rw [hA, getLast?_append_ne _ mB hne, hld1]
              | minsSecs mB sB _ _ hmB hsB _ _ =>
                have hne : sB ≠ [] := by intro h0; have hl := hsB.1; simp [h0] at hl
                obtain ⟨ld, hld1, hld2⟩ := getLast?_exists_mem sB hne
                refine ⟨ld, ?_, hsB.2.2.1 ld hld2⟩
                have hA : signB :: (hB ++ 58 :: (mB ++ 58 :: sB)) =
                    (signB :: hB ++ [58] ++ mB ++ [58]) ++ sB := by
                  simp [List.append_assoc]
                rw [hA, getLast?_append_ne _ sB hne, hld1]
          obtain ⟨ld, hlastTz, hldD⟩ := hlastDigit
          have hneTz : tzb ≠ [] := by
            intro h0
            simp [h0] at hlastTz
          have hEq' : p ++ [z1] = (sb ++ yb ++ [45] ++ mb ++ [45] ++ db ++ [sep] ++ hb2 ++ [58] ++ mb2 ++ [58] ++ sb2 ++ fb2) ++ tzb := by
            simpa [List.append_assoc] using hEq
          have hgl := congrArg List.getLast? hEq'
          rw [getLast?_append_ne p [z1] (List.cons_ne_nil _ _)] at hgl
          rw [getLast?_append_ne _ tzb hneTz, hlastTz] at hgl
          simp only [List.getLast?_singleton, Option.some.injEq] at hgl
          subst hgl
          rcases hz1 with rfl | rfl <;> simp at hldD
      obtain ⟨tzPre, rfl, hTzNew⟩ := htzMatch
      have hEqDrop : p = sb ++ yb ++ [45] ++ mb ++ [45] ++ db ++ [sep] ++ hb2 ++ [58] ++ mb2 ++ [58] ++ sb2 ++ fb2 ++ tzPre := by
        have hEq' : p ++ [z1] = (sb ++ yb ++ [45] ++ mb ++ [45] ++ db ++ [sep] ++ hb2 ++ [58] ++ mb2 ++ [58] ++ sb2 ++ fb2 ++ tzPre) ++ [z1] := by
          simpa [List.append_assoc] using hEq
        exact List.append_cancel_right hEq'
      exact ⟨sb, yb, mb, db, ([sep] ++ hb2 ++ [58] ++ mb2 ++ [58] ++ sb2 ++ fb2 ++ (tzPre ++ [z2])),
        neg, rawY, by rw [hEqDrop]; simp [List.append_assoc],
        hs, hy, hye, hm, hd,
        SpecTimeAndTz.withTime sep hb2 mb2 sb2 fb2 (tzPre ++ [z2]) phr pmn psc pus ptz
          hsep hH hM2 hS hFrac hTzNew, hinv⟩
  have hiff : ∀ pt, parseTimestamp (pfx ++ [90]) = some pt ↔
      parseTimestamp (pfx ++ [122]) = some pt := by
    intro pt
    rw [parseTimestamp_iff_grammar, parseTimestamp_iff_grammar]
    exact ⟨hswap 90 122 (Or.inl rfl) (Or.inr rfl) pfx pt,
           hswap 122 90 (Or.inr rfl) (Or.inl rfl) pfx pt⟩
  cases hL : parseTimestamp (pfx ++ [90]) with
  | none =>
    cases hR : parseTimestamp (pfx ++ [122]) with
    | none => rfl
    | some pt =>
      have := (hiff pt).mpr hR
      rw [hL] at this
      cases this
  | some pt =>
    have := (hiff pt).mp hL
    rw [this]

private theorem dateTimeNo43_of_nonempty {sb yb mb db : List UInt8}
    (_hs : SpecYearSign sb neg) (hy : DigitField yb 1 6 rawY)
    (hm : DigitField mb 1 2 month) (hd : DigitField db 1 2 day) :
    43 ∉ yb ++ [45] ++ mb ++ [45] ++ db := by
  intro hx
  simp only [List.mem_append, List.mem_cons, List.not_mem_nil, or_false] at hx
  rcases hx with ((((h1 | h2) | h3) | h4) | h5)
  · have := hy.2.2.1 43 h1; simp at this
  · cases h2
  · have := hm.2.2.1 43 h3; simp at this
  · cases h4
  · have := hd.2.2.1 43 h5; simp at this

theorem parseTimestamp_Z_equiv_plus00 (pfx : List UInt8) :
    parseTimestamp (pfx ++ [90]) = parseTimestamp (pfx ++ [43, 48, 48, 58, 48, 48]) := by
  have hiff : ∀ pt, parseTimestamp (pfx ++ [90]) = some pt ↔
      parseTimestamp (pfx ++ [43, 48, 48, 58, 48, 48]) = some pt := by
    intro pt
    rw [parseTimestamp_iff_grammar, parseTimestamp_iff_grammar]
    constructor
    · intro ⟨sb, yb, mb, db, tb, neg, rawY, hEq, hs, hy, hye, hm, hd, ht, hinv⟩
      rcases pt with ⟨py, pm, pd, phr, pmn, psc, pus, ptz⟩
      cases ht with
      | dateOnly =>
        exfalso
        have hmem : (90 : UInt8) ∈ pfx ++ [90] := by simp
        rw [hEq] at hmem
        simp only [List.append_nil] at hmem
        have hno := dateField_no_z_no_plus hs hy hm hd 90 (by simpa [List.append_assoc] using hmem)
        simp at hno
      | withTime sep hb2 mb2 sb2 fb2 tzb h_ m_ s_ u_ tz_ hsep hH hM2 hS hFrac hTz =>
        have htzEq : tzb = [90] ∧ ptz = some 0 := by
          cases hTz with
          | none _ =>
            exfalso
            have hmem : (90 : UInt8) ∈ pfx ++ [90] := by simp
            rw [hEq] at hmem
            have hmem2 : (90 : UInt8) ∈ (sb ++ yb ++ [45] ++ mb ++ [45] ++ db) ++ ([sep] ++ (hb2 ++ [58] ++ mb2 ++ [58] ++ sb2 ++ fb2)) := by
              simpa [List.append_assoc] using hmem
            rcases List.mem_append.mp hmem2 with hD | hST
            · have := dateField_no_z_no_plus hs hy hm hd 90 hD; simp at this
            · simp only [List.singleton_append, List.mem_cons] at hST
              rcases hST with hsepEq | hT
              · rcases hsep with rfl | rfl <;> cases hsepEq
              · simp only [List.mem_append, List.mem_cons, List.not_mem_nil, or_false] at hT
                rcases hT with (((((h1 | h2) | h3) | h4) | h5) | h6)
                · have := hH.2.2.1 90 h1; simp at this
                · cases h2
                · have := hM2.2.2.1 90 h3; simp at this
                · cases h4
                · have := hS.2.2.1 90 h5; simp at this
                · cases hFrac with
                  | empty => simp at h6
                  | frac ds _ hdig =>
                    simp only [List.mem_cons] at h6
                    rcases h6 with hdot | hd'
                    · cases hdot
                    · have := hdig 90 hd'; simp at this
          | upperZ => exact ⟨rfl, rfl⟩
          | lowerZ =>
            exfalso
            have hEq' : pfx ++ [90] = (sb ++ yb ++ [45] ++ mb ++ [45] ++ db ++ [sep] ++ hb2 ++ [58] ++ mb2 ++ [58] ++ sb2 ++ fb2) ++ [122] := by
              simpa [List.append_assoc] using hEq
            have hgl := congrArg List.getLast? hEq'
            rw [getLast?_append_ne pfx [90] (List.cons_ne_nil _ _),
                getLast?_append_ne _ [122] (List.cons_ne_nil _ _)] at hgl
            cases hgl
          | offset _ _ hOff =>
            exfalso
            have hlastDigit : ∃ ld, tzb.getLast? = some ld ∧ 48 ≤ ld.toNat ∧ ld.toNat ≤ 57 := by
              cases hOff with
              | some signB hB msB _ _ _ _ _ _ _ hH' hMS _ _ _ =>
                cases hMS with
                | none =>
                  have hne : hB ≠ [] := by intro h0; have hl := hH'.1; simp [h0] at hl
                  obtain ⟨ld, hld1, hld2⟩ := getLast?_exists_mem hB hne
                  refine ⟨ld, ?_, hH'.2.2.1 ld hld2⟩
                  have hA : signB :: (hB ++ []) = [signB] ++ hB := by simp
                  rw [hA, getLast?_append_ne [signB] hB hne, hld1]
                | mins mB _ hmB _ =>
                  have hne : mB ≠ [] := by intro h0; have hl := hmB.1; simp [h0] at hl
                  obtain ⟨ld, hld1, hld2⟩ := getLast?_exists_mem mB hne
                  refine ⟨ld, ?_, hmB.2.2.1 ld hld2⟩
                  have hA : signB :: (hB ++ 58 :: mB) = (signB :: hB ++ [58]) ++ mB := by
                    simp [List.append_assoc]
                  rw [hA, getLast?_append_ne _ mB hne, hld1]
                | minsSecs mB sB _ _ hmB hsB _ _ =>
                  have hne : sB ≠ [] := by intro h0; have hl := hsB.1; simp [h0] at hl
                  obtain ⟨ld, hld1, hld2⟩ := getLast?_exists_mem sB hne
                  refine ⟨ld, ?_, hsB.2.2.1 ld hld2⟩
                  have hA : signB :: (hB ++ 58 :: (mB ++ 58 :: sB)) =
                      (signB :: hB ++ [58] ++ mB ++ [58]) ++ sB := by
                    simp [List.append_assoc]
                  rw [hA, getLast?_append_ne _ sB hne, hld1]
            obtain ⟨ld, hlastTz, hldD⟩ := hlastDigit
            have hneTz : tzb ≠ [] := by intro h0; simp [h0] at hlastTz
            have hEq' : pfx ++ [90] = (sb ++ yb ++ [45] ++ mb ++ [45] ++ db ++ [sep] ++ hb2 ++ [58] ++ mb2 ++ [58] ++ sb2 ++ fb2) ++ tzb := by
              simpa [List.append_assoc] using hEq
            have hgl := congrArg List.getLast? hEq'
            rw [getLast?_append_ne pfx [90] (List.cons_ne_nil _ _)] at hgl
            rw [getLast?_append_ne _ tzb hneTz, hlastTz] at hgl
            simp only [List.getLast?_singleton, Option.some.injEq] at hgl
            subst hgl
            simp at hldD
        obtain ⟨rfl, htz0⟩ := htzEq
        have hEqDrop : pfx = sb ++ yb ++ [45] ++ mb ++ [45] ++ db ++ [sep] ++ hb2 ++ [58] ++ mb2 ++ [58] ++ sb2 ++ fb2 := by
          have hEq' : pfx ++ [90] = (sb ++ yb ++ [45] ++ mb ++ [45] ++ db ++ [sep] ++ hb2 ++ [58] ++ mb2 ++ [58] ++ sb2 ++ fb2) ++ [90] := by
            simpa [List.append_assoc] using hEq
          exact List.append_cancel_right hEq'
        have h48 : DigitField [48, 48] 2 2 0 := by
          refine ⟨by decide, by decide, ?_, by decide⟩
          intro b hb; simp at hb; rcases hb with rfl | rfl <;> decide
        have h48_1 : DigitField [48, 48] 1 2 0 := ⟨by decide, h48.2.1, h48.2.2⟩
        have hOff0 : SpecOffset [43, 48, 48, 58, 48, 48] (some 0) :=
          SpecOffset.some 43 [48, 48] [58, 48, 48] 1 0 0 0 0 (Or.inl rfl) rfl
            h48_1 (SpecOffsetMinSec.mins [48, 48] 0 h48 (by omega))
            (by decide) (by omega) (by omega)
        have hTzNew : SpecTz true [43, 48, 48, 58, 48, 48] ptz := by
          simpa [htz0] using SpecTz.offset [43, 48, 48, 58, 48, 48] 0 hOff0
        exact ⟨sb, yb, mb, db, ([sep] ++ hb2 ++ [58] ++ mb2 ++ [58] ++ sb2 ++ fb2 ++ [43, 48, 48, 58, 48, 48]),
          neg, rawY, by rw [hEqDrop]; simp [List.append_assoc],
          hs, hy, hye, hm, hd,
          SpecTimeAndTz.withTime sep hb2 mb2 sb2 fb2 [43, 48, 48, 58, 48, 48] phr pmn psc pus ptz
            hsep hH hM2 hS hFrac hTzNew, hinv⟩
    · intro ⟨sb, yb, mb, db, tb, neg, rawY, hEq, hs, hy, hye, hm, hd, ht, hinv⟩
      rcases pt with ⟨py, pm, pd, phr, pmn, psc, pus, ptz⟩
      have h45in : (45 : UInt8) ∈ sb ++ yb ++ [45] ++ mb ++ [45] ++ db := by simp
      have hpfxNe : pfx ≠ [] := by
        intro hnil
        rw [hnil, List.nil_append] at hEq
        have h45mem : (45 : UInt8) ∈ [43, 48, 48, 58, 48, 48] := by
          rcases ht with _ | ⟨sep, hb2, mb2, sb2, fb2, tzb, _, _, _, _, _, _, _, _, _, _, _⟩
          · rw [hEq]; simp [List.append_assoc]
          · rw [hEq]
            have : (45 : UInt8) ∈ sb ++ yb ++ [45] ++ mb ++ [45] ++ db := h45in
            simp only [List.mem_append] at this ⊢
            exact Or.inl (by simp)
        have : (45 : UInt8) ∉ [43, 48, 48, 58, 48, 48] := by decide
        exact this h45mem
      cases ht with
      | dateOnly =>
        exfalso
        have hcol : (58 : UInt8) ∈ pfx ++ [43, 48, 48, 58, 48, 48] := by simp
        rw [hEq] at hcol
        have := dateField_no_z_no_plus hs hy hm hd 58 (by simpa [List.append_assoc] using hcol)
        simp at this
      | withTime sep hb2 mb2 sb2 fb2 tzb h_ m_ s_ u_ tz_ hsep hH hM2 hS hFrac hTz =>
        have htzOff : tzb = [43, 48, 48, 58, 48, 48] ∧ ptz = some 0 := by
          have hno43Tail : 43 ∉ hb2 ++ [58] ++ mb2 ++ [58] ++ sb2 ++ fb2 := by
            intro hx
            simp only [List.mem_append, List.mem_cons, List.not_mem_nil, or_false] at hx
            rcases hx with (((((h1 | h2) | h3) | h4) | h5) | h6)
            · have := hH.2.2.1 43 h1; simp at this
            · cases h2
            · have := hM2.2.2.1 43 h3; simp at this
            · cases h4
            · have := hS.2.2.1 43 h5; simp at this
            · cases hFrac with
              | empty => simp at h6
              | frac ds _ hdig =>
                simp only [List.mem_cons] at h6
                rcases h6 with hdot | hd'
                · cases hdot
                · have := hdig 43 hd'; simp at this
          have hno43Body : 43 ∉ yb ++ [45] ++ mb ++ [45] ++ db ++ [sep] ++ hb2 ++ [58] ++ mb2 ++ [58] ++ sb2 ++ fb2 := by
            intro hm'
            have hm3 : (43 : UInt8) ∈ (yb ++ [45] ++ mb ++ [45] ++ db) ++ ([sep] ++ (hb2 ++ [58] ++ mb2 ++ [58] ++ sb2 ++ fb2)) := by
              simpa [List.append_assoc] using hm'
            rcases List.mem_append.mp hm3 with hDate | hSepTail
            · exact dateTimeNo43_of_nonempty hs hy hm hd hDate
            · simp only [List.singleton_append, List.mem_cons] at hSepTail
              rcases hSepTail with h43sep | hT
              · rcases hsep with h6 | h6 <;> simp_all
              · exact hno43Tail hT
          have hTailSplit : ∃ pfx', pfx = sb ++ pfx' ∧
              pfx' ++ [43, 48, 48, 58, 48, 48] = (yb ++ [45] ++ mb ++ [45] ++ db ++ [sep] ++ hb2 ++ [58] ++ mb2 ++ [58] ++ sb2 ++ fb2) ++ tzb := by
            cases hs with
            | none => exact ⟨pfx, rfl, by simpa [List.append_assoc] using hEq⟩
            | plus =>
              cases pfx with
              | nil => exact absurd rfl hpfxNe
              | cons a as =>
                have hh := congrArg List.head? hEq
                simp only [List.cons_append, List.head?_cons, Option.some.injEq] at hh
                have htailEq := congrArg List.tail hEq
                simp only [List.cons_append, List.tail_cons, List.append_assoc] at htailEq
                exact ⟨as, by rw [hh]; rfl, by simpa [List.append_assoc] using htailEq⟩
            | minus =>
              cases pfx with
              | nil => exact absurd rfl hpfxNe
              | cons a as =>
                have hh := congrArg List.head? hEq
                simp only [List.cons_append, List.head?_cons, Option.some.injEq] at hh
                have htailEq := congrArg List.tail hEq
                simp only [List.cons_append, List.tail_cons, List.append_assoc] at htailEq
                exact ⟨as, by rw [hh]; rfl, by simpa [List.append_assoc] using htailEq⟩
          obtain ⟨pfx', _, hEqTail⟩ := hTailSplit
          cases hTz with
          | none _ =>
            exfalso
            have h43 : (43 : UInt8) ∈ yb ++ [45] ++ mb ++ [45] ++ db ++ [sep] ++ hb2 ++ [58] ++ mb2 ++ [58] ++ sb2 ++ fb2 := by
              have h43l : (43 : UInt8) ∈ pfx' ++ [43, 48, 48, 58, 48, 48] := by simp
              rw [hEqTail] at h43l
              simpa [List.append_assoc, List.append_nil] using h43l
            exact hno43Body (by simpa [List.append_assoc] using h43)
          | upperZ =>
            exfalso
            have hEq' : pfx ++ [43, 48, 48, 58, 48, 48] = (sb ++ yb ++ [45] ++ mb ++ [45] ++ db ++ [sep] ++ hb2 ++ [58] ++ mb2 ++ [58] ++ sb2 ++ fb2) ++ [90] := by
              simpa [List.append_assoc] using hEq
            have hgl := congrArg List.getLast? hEq'
            rw [getLast?_append_ne pfx [43, 48, 48, 58, 48, 48] (List.cons_ne_nil _ _),
                getLast?_append_ne _ [90] (List.cons_ne_nil _ _)] at hgl
            cases hgl
          | lowerZ =>
            exfalso
            have hEq' : pfx ++ [43, 48, 48, 58, 48, 48] = (sb ++ yb ++ [45] ++ mb ++ [45] ++ db ++ [sep] ++ hb2 ++ [58] ++ mb2 ++ [58] ++ sb2 ++ fb2) ++ [122] := by
              simpa [List.append_assoc] using hEq
            have hgl := congrArg List.getLast? hEq'
            rw [getLast?_append_ne pfx [43, 48, 48, 58, 48, 48] (List.cons_ne_nil _ _),
                getLast?_append_ne _ [122] (List.cons_ne_nil _ _)] at hgl
            cases hgl
          | offset _ tzVal hOff =>
            cases hOff with
            | some signB hB msB signVal hVal mVal sVal _ hbs' _ hH' hMS hEqOff _ _ =>
              have hno43HMS : 43 ∉ hB ++ msB := by
                intro hm'
                simp only [List.mem_append] at hm'
                rcases hm' with h1' | h2
                · have := hH'.2.2.1 43 h1'; simp at this
                · cases hMS with
                  | none => simp at h2
                  | mins mB _ hmB _ =>
                    simp only [List.mem_cons] at h2
                    rcases h2 with h2 | h2
                    · cases h2
                    · have := hmB.2.2.1 43 h2; simp at this
                  | minsSecs mB sB _ _ hmB hsB _ _ =>
                    simp only [List.mem_cons, List.mem_append] at h2
                    rcases h2 with h2 | h2 | h2 | h2
                    · cases h2
                    · have := hmB.2.2.1 43 h2; simp at this
                    · cases h2
                    · have := hsB.2.2.1 43 h2; simp at this
              have hsign43 : signB = 43 := by
                rcases hbs' with rfl | rfl
                · rfl
                · exfalso
                  have h43lhs : (43 : UInt8) ∈ pfx' ++ [43, 48, 48, 58, 48, 48] := by simp
                  have hEqT2 : pfx' ++ [43, 48, 48, 58, 48, 48] =
                      (yb ++ [45] ++ mb ++ [45] ++ db ++ [sep] ++ hb2 ++ [58] ++ mb2 ++ [58] ++ sb2 ++ fb2) ++ ([45] ++ (hB ++ msB)) := by
                    simpa [List.append_assoc] using hEqTail
                  have h43 : (43 : UInt8) ∈ (yb ++ [45] ++ mb ++ [45] ++ db ++ [sep] ++ hb2 ++ [58] ++ mb2 ++ [58] ++ sb2 ++ fb2) ++ ([45] ++ (hB ++ msB)) := by
                    simpa [hEqT2] using h43lhs
                  rcases List.mem_append.mp h43 with hBody | hTail43
                  · exact hno43Body (by simpa [List.append_assoc] using hBody)
                  · simp only [List.singleton_append, List.mem_cons] at hTail43
                    rcases hTail43 with h45 | hHMS
                    · cases h45
                    · exact hno43HMS hHMS
              subst hsign43
              have hsp := unique_split_of_absent 43 pfx' [48, 48, 58, 48, 48]
                (yb ++ [45] ++ mb ++ [45] ++ db ++ [sep] ++ hb2 ++ [58] ++ mb2 ++ [58] ++ sb2 ++ fb2)
                (hB ++ msB)
                (by simpa [List.append_assoc] using hEqTail)
                hno43Body hno43HMS
              have hHMS := hsp.2
              have htz0 : tzVal = 0 := by
                cases hMS with
                | none =>
                  have hl := congrArg List.length hHMS
                  have hh := hH'.2.1
                  simp only [List.length_nil, List.append_nil, List.length_cons] at hl
                  omega
                | minsSecs mB sB _ _ hmB hsB _ _ =>
                  have hl := congrArg List.length hHMS
                  have hh1 := hH'.1
                  have hm1 := hmB.1
                  have hs1 := hsB.1
                  simp only [List.length_append, List.length_cons, List.length_nil] at hl
                  omega
                | mins mB _ hmB _ =>
                  have hl := congrArg List.length hHMS
                  have hmLen := hmB.1
                  have hmLen2 := hmB.2.1
                  simp only [List.length_append, List.length_cons, List.length_nil] at hl
                  have hhLen : hB.length = 2 := by omega
                  have hmEqLen : mB.length = 2 := by omega
                  rcases hB with _ | ⟨ha, _ | ⟨hb, _ | _⟩⟩
                  · simp at hhLen
                  · simp at hhLen
                  · rcases mB with _ | ⟨mc, _ | ⟨md, _ | _⟩⟩
                    · simp at hmEqLen
                    · simp at hmEqLen
                    · simp only [List.cons_append, List.nil_append, List.cons.injEq] at hHMS
                      rcases hHMS with ⟨hha, hhb, -, hmc, hmd⟩
                      have hmdEq : md = 48 := hmd.1.symm
                      subst hha hhb hmc hmdEq
                      have hh0 : hVal = 0 := by
                        have hv := hH'.2.2.2
                        simpa [digitsToNat] using hv
                      have hm0 : mVal = 0 := by
                        have mv := hmB.2.2.2
                        simpa [digitsToNat] using mv
                      subst hh0 hm0
                      omega
                    · simp at hmEqLen
                  · simp at hhLen
              refine ⟨by rw [← hHMS], by simp [← htz0]⟩
        obtain ⟨htzEq, htz0⟩ := htzOff
        have hEqDrop : pfx = sb ++ yb ++ [45] ++ mb ++ [45] ++ db ++ [sep] ++ hb2 ++ [58] ++ mb2 ++ [58] ++ sb2 ++ fb2 := by
          have hEq' : pfx ++ [43, 48, 48, 58, 48, 48] =
              (sb ++ yb ++ [45] ++ mb ++ [45] ++ db ++ [sep] ++ hb2 ++ [58] ++ mb2 ++ [58] ++ sb2 ++ fb2) ++ [43, 48, 48, 58, 48, 48] := by
            simpa [List.append_assoc, htzEq] using hEq
          exact List.append_cancel_right hEq'
        exact ⟨sb, yb, mb, db, ([sep] ++ hb2 ++ [58] ++ mb2 ++ [58] ++ sb2 ++ fb2 ++ [90]),
          neg, rawY, by rw [hEqDrop]; simp [List.append_assoc],
          hs, hy, hye, hm, hd,
          SpecTimeAndTz.withTime sep hb2 mb2 sb2 fb2 [90] phr pmn psc pus ptz
            hsep hH hM2 hS hFrac (by simpa [htz0] using SpecTz.upperZ), hinv⟩
  cases hL : parseTimestamp (pfx ++ [90]) with
  | none =>
    cases hR : parseTimestamp (pfx ++ [43, 48, 48, 58, 48, 48]) with
    | none => rfl
    | some pt =>
      have := (hiff pt).mpr hR
      rw [hL] at this
      cases this
  | some pt =>
    have := (hiff pt).mp hL
    rw [this]

/-!
  Canonical Formatting, Round-Trip, and Injectivity
-/

def d1 (n : Nat) : UInt8 := UInt8.ofNat (48 + n % 10)
def digits2 (n : Nat) : List UInt8 := [d1 (n / 10), d1 n]
def digits4 (n : Nat) : List UInt8 := [d1 (n / 1000), d1 (n / 100), d1 (n / 10), d1 n]
def digits6 (n : Nat) : List UInt8 :=
  [d1 (n / 100000), d1 (n / 10000), d1 (n / 1000), d1 (n / 100), d1 (n / 10), d1 n]

def formatTz (tz : Option Int) : List UInt8 :=
  match tz with
  | none => []
  | some off =>
    let signB : UInt8 := if off < 0 then 45 else 43
    let absOff : Nat := off.natAbs
    let h := absOff / 3600
    let m := (absOff % 3600) / 60
    let s := absOff % 60
    [signB] ++ digits2 h ++ [58] ++ digits2 m ++ [58] ++ digits2 s

def formatCanonical (pt : ParsedTimestamp) : List UInt8 :=
  (if pt.year < 0 then [45] else []) ++
  digits4 pt.year.natAbs ++ [45] ++ digits2 pt.month.toNat ++ [45] ++ digits2 pt.day.toNat ++
  [32] ++ digits2 pt.hour.toNat ++ [58] ++ digits2 pt.minute.toNat ++ [58] ++ digits2 pt.sec.toNat ++
  [46] ++ digits6 pt.usec.toNat ++ formatTz pt.tzSeconds

def CanonicalTimestamp (pt : ParsedTimestamp) : Prop :=
  -9999 ≤ pt.year ∧ pt.year ≤ 9999 ∧
  1 ≤ pt.month ∧ pt.month ≤ 12 ∧
  1 ≤ pt.day ∧ pt.day ≤ daysInMonth pt.year pt.month ∧
  0 ≤ pt.hour ∧ pt.hour ≤ 23 ∧
  0 ≤ pt.minute ∧ pt.minute ≤ 59 ∧
  0 ≤ pt.sec ∧ pt.sec ≤ 59 ∧
  0 ≤ pt.usec ∧ pt.usec ≤ 999999 ∧
  (∀ off, pt.tzSeconds = some off → -43200 ≤ off ∧ off ≤ 50400)

theorem d1_digit (n : Nat) : 48 ≤ (d1 n).toNat ∧ (d1 n).toNat ≤ 57 := by
  have h : (d1 n).toNat = (48 + n % 10) % 256 := rfl
  omega

theorem d1_val (n : Nat) : (d1 n).toNat - 48 = n % 10 := by
  have h : (d1 n).toNat = (48 + n % 10) % 256 := rfl
  omega

theorem digits2_spec (n : Nat) (hn : n < 100) : DigitField (digits2 n) 2 2 (n : Int) := by
  refine ⟨by simp [digits2], by simp [digits2], ?_, ?_⟩
  · intro b hb
    simp only [digits2, List.mem_cons, List.not_mem_nil, or_false] at hb
    rcases hb with rfl | rfl <;> exact d1_digit _
  · simp only [digits2, digitsToNat, List.foldl_cons, List.foldl_nil, Nat.zero_mul,
      Nat.zero_add, d1_val]
    omega

theorem digits4_spec (n : Nat) (hn : n < 10000) : DigitField (digits4 n) 4 4 (n : Int) := by
  refine ⟨by simp [digits4], by simp [digits4], ?_, ?_⟩
  · intro b hb
    simp only [digits4, List.mem_cons, List.not_mem_nil, or_false] at hb
    rcases hb with rfl | rfl | rfl | rfl <;> exact d1_digit _
  · simp only [digits4, digitsToNat, List.foldl_cons, List.foldl_nil, Nat.zero_mul,
      Nat.zero_add, d1_val]
    omega

theorem digits6_spec (n : Nat) (hn : n < 1000000) :
    AllDigits (digits6 n) ∧ (digits6 n).length = 6 ∧ digitsToNat (digits6 n) = n := by
  refine ⟨?_, by simp [digits6], ?_⟩
  · intro b hb
    simp only [digits6, List.mem_cons, List.not_mem_nil, or_false] at hb
    rcases hb with rfl | rfl | rfl | rfl | rfl | rfl <;> exact d1_digit _
  · simp only [digits6, digitsToNat, List.foldl_cons, List.foldl_nil, Nat.zero_mul,
      Nat.zero_add, d1_val]
    omega

theorem nat_hms_reconstruct (n : Nat) :
    (n / 3600) * 3600 + ((n % 3600) / 60) * 60 + n % 60 = n := by
  omega

theorem int_hms_reconstruct (off : Int) :
    off = (if (if off < 0 then (45 : UInt8) else 43) = 45 then (-1 : Int) else 1) *
      (((off.natAbs / 3600 : Nat) : Int) * 3600 +
       (((off.natAbs % 3600) / 60 : Nat) : Int) * 60 +
       ((off.natAbs % 60 : Nat) : Int)) := by
  have hNat := nat_hms_reconstruct off.natAbs
  have hInt : ((off.natAbs / 3600 : Nat) : Int) * 3600 +
      (((off.natAbs % 3600) / 60 : Nat) : Int) * 60 +
      ((off.natAbs % 60 : Nat) : Int) = (off.natAbs : Int) := by
    have h1 : (((off.natAbs / 3600) * 3600 + ((off.natAbs % 3600) / 60) * 60 + off.natAbs % 60 : Nat) : Int) =
        (off.natAbs : Int) := congrArg Nat.cast hNat
    rw [show (3600 : Int) = ((3600 : Nat) : Int) from rfl,
        show (60 : Int) = ((60 : Nat) : Int) from rfl]
    simpa only [Int.natCast_add, Int.natCast_mul] using h1
  rw [hInt]
  by_cases hneg : off < 0
  · have h45 : (if off < 0 then (45 : UInt8) else 43) = 45 := by simp only [hneg, ite_true]
    rw [h45]
    have hout : (if (45 : UInt8) = 45 then (-1 : Int) else 1) = -1 := rfl
    rw [hout]
    omega
  · have h43 : (if off < 0 then (45 : UInt8) else 43) = 43 := by simp only [hneg, ite_false]
    rw [h43]
    have hout : (if (43 : UInt8) = 45 then (-1 : Int) else 1) = 1 := rfl
    rw [hout]
    omega

theorem parseTimestamp_canonical_roundtrip (pt : ParsedTimestamp) (hc : CanonicalTimestamp pt) :
    parseTimestamp (formatCanonical pt) = some pt := by
  apply parseTimestamp_grammar_complete
  rcases hc with ⟨hy0, hy9, hm1, hm12, hd1, hdm, hh0, hh23, hmin0, hmin59, hs0, hs59, hu0, hu9, htzB⟩
  have hday31 : pt.day ≤ 31 := by
    have := daysInMonth_bounds pt.year pt.month hm1 hm12
    omega
  have hInv : TimestampInvariant pt :=
    ⟨hy0, hy9, hm1, hm12, hd1, hdm, hday31, hh0, hh23, hmin0, hmin59, hs0, hs59, hu0, hu9, htzB⟩
  have hY : DigitField (digits4 pt.year.natAbs) 1 6 (pt.year.natAbs : Int) := by
    have := digits4_spec pt.year.natAbs (by omega)
    rcases this with ⟨h1, h2, h3, h4⟩
    exact ⟨by omega, by omega, h3, by omega⟩
  have hM : DigitField (digits2 pt.month.toNat) 1 2 pt.month := by
    have := digits2_spec pt.month.toNat (by omega)
    rcases this with ⟨h1, h2, h3, h4⟩
    exact ⟨by omega, h2, h3, by omega⟩
  have hD : DigitField (digits2 pt.day.toNat) 1 2 pt.day := by
    have := digits2_spec pt.day.toNat (by omega)
    rcases this with ⟨h1, h2, h3, h4⟩
    exact ⟨by omega, h2, h3, by omega⟩
  have hH : DigitField (digits2 pt.hour.toNat) 1 2 pt.hour := by
    have := digits2_spec pt.hour.toNat (by omega)
    rcases this with ⟨h1, h2, h3, h4⟩
    exact ⟨by omega, h2, h3, by omega⟩
  have hMin : DigitField (digits2 pt.minute.toNat) 1 2 pt.minute := by
    have := digits2_spec pt.minute.toNat (by omega)
    rcases this with ⟨h1, h2, h3, h4⟩
    exact ⟨by omega, h2, h3, by omega⟩
  have hS : DigitField (digits2 pt.sec.toNat) 1 2 pt.sec := by
    have := digits2_spec pt.sec.toNat (by omega)
    rcases this with ⟨h1, h2, h3, h4⟩
    exact ⟨by omega, h2, h3, by omega⟩
  obtain ⟨huDig, huLen, huVal⟩ := digits6_spec pt.usec.toNat (by omega)
  have hFrac : SpecFraction (46 :: digits6 pt.usec.toNat) pt.usec := by
    have hsf := SpecFraction.frac (digits6 pt.usec.toNat) (by omega) huDig
    have htake : (digits6 pt.usec.toNat).take 6 = digits6 pt.usec.toNat :=
      List.take_of_length_le (by omega)
    have hp0 : pow10 (6 - min (digits6 pt.usec.toNat).length 6) = 1 := by
      rw [huLen]; decide
    have huInt : (digitsToNat ((digits6 pt.usec.toNat).take 6) : Int) *
        (pow10 (6 - min (digits6 pt.usec.toNat).length 6) : Int) = pt.usec := by
      rw [htake, huVal, hp0]
      omega
    simpa [huInt] using hsf
  have hTz : SpecTz true (formatTz pt.tzSeconds) pt.tzSeconds := by
    cases htzCase : pt.tzSeconds with
    | none =>
      exact SpecTz.none true
    | some off =>
      have hoffB := htzB off htzCase
      have habs : off.natAbs ≤ 50400 := by omega
      let h := off.natAbs / 3600
      let m := (off.natAbs % 3600) / 60
      let s := off.natAbs % 60
      have hhLt : h < 100 := by omega
      have hmLt : m < 100 := by omega
      have hsLt : s < 100 := by omega
      have hm59 : (m : Int) ≤ 59 := by omega
      have hs59 : (s : Int) ≤ 59 := by omega
      have hoffRec := int_hms_reconstruct off
      have hH2 := digits2_spec h hhLt
      have hH12 : DigitField (digits2 h) 1 2 (h : Int) := ⟨by simp [digits2], hH2.2.1, hH2.2.2⟩
      have hOffSpec : SpecOffset (formatTz (some off)) (some off) := by
        simp only [formatTz]
        exact SpecOffset.some (if off < 0 then 45 else 43) (digits2 h) (58 :: (digits2 m ++ 58 :: digits2 s))
          (if (if off < 0 then (45 : UInt8) else 43) = 45 then -1 else 1) h m s off
          (by by_cases hneg : off < 0 <;> simp [hneg]) rfl hH12
          (SpecOffsetMinSec.minsSecs (digits2 m) (digits2 s) m s
            (digits2_spec m hmLt) (digits2_spec s hsLt) hm59 hs59)
          hoffRec hoffB.1 hoffB.2
      exact SpecTz.offset (formatTz (some off)) off hOffSpec
  have hTail : SpecTimeAndTz
      ([32] ++ digits2 pt.hour.toNat ++ [58] ++ digits2 pt.minute.toNat ++ [58] ++
       digits2 pt.sec.toNat ++ [46] ++ digits6 pt.usec.toNat ++ formatTz pt.tzSeconds)
      pt.hour pt.minute pt.sec pt.usec pt.tzSeconds := by
    simpa [List.append_assoc] using
      SpecTimeAndTz.withTime 32 (digits2 pt.hour.toNat) (digits2 pt.minute.toNat)
        (digits2 pt.sec.toNat) (46 :: digits6 pt.usec.toNat) (formatTz pt.tzSeconds)
        pt.hour pt.minute pt.sec pt.usec pt.tzSeconds (Or.inl rfl)
        hH hMin hS hFrac hTz
  by_cases hneg : pt.year < 0
  · refine ⟨[45], digits4 pt.year.natAbs, digits2 pt.month.toNat, digits2 pt.day.toNat,
      ([32] ++ digits2 pt.hour.toNat ++ [58] ++ digits2 pt.minute.toNat ++ [58] ++
        digits2 pt.sec.toNat ++ [46] ++ digits6 pt.usec.toNat ++ formatTz pt.tzSeconds),
      true, (pt.year.natAbs : Int), ?_, SpecYearSign.minus, hY, by simp; omega, hM, hD, hTail, hInv⟩
    simp only [formatCanonical, hneg, ite_true, List.append_assoc, List.singleton_append]
  · refine ⟨[], digits4 pt.year.natAbs, digits2 pt.month.toNat, digits2 pt.day.toNat,
      ([32] ++ digits2 pt.hour.toNat ++ [58] ++ digits2 pt.minute.toNat ++ [58] ++
        digits2 pt.sec.toNat ++ [46] ++ digits6 pt.usec.toNat ++ formatTz pt.tzSeconds),
      false, (pt.year.natAbs : Int), ?_, SpecYearSign.none, hY, by simp; omega, hM, hD, hTail, hInv⟩
    simp only [formatCanonical, hneg, ite_false, List.append_assoc, List.nil_append]

theorem formatCanonical_injective (pt1 pt2 : ParsedTimestamp)
    (hc1 : CanonicalTimestamp pt1) (hc2 : CanonicalTimestamp pt2)
    (heq : formatCanonical pt1 = formatCanonical pt2) :
    pt1 = pt2 := by
  have h1 := parseTimestamp_canonical_roundtrip pt1 hc1
  have h2 := parseTimestamp_canonical_roundtrip pt2 hc2
  rw [heq] at h1
  rw [h1] at h2
  exact Option.some.inj h2

/-!
  Section 4: Conformance Vectors (curated adversarial + bounded exhaustive enumeration)
-/

structure DaysInMonthVector where
  year : Int
  month : Int
  expected : Int
  deriving Repr

structure ParseTimestampVector where
  bytes : List UInt8
  expected : Option ParsedTimestamp
  expectedTime : Int
  utcTime : Int
  deriving Repr

def daysInMonthYears : List Int :=
  [-2147483648, -400, -100, -4, 0, 1, 1600, 1700, 1800, 1900, 1996, 1999, 2000, 2004, 2023, 2024, 2025, 2026, 2100, 2400, 9999, 2147483647]

def months1To12 : List Int := [-2147483648, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 2147483647]

def daysInMonthVectors : List DaysInMonthVector :=
  daysInMonthYears.flatMap fun y =>
    months1To12.map fun m =>
      { year := y, month := m, expected := daysInMonth y m }

def mkParseVector (bs : List UInt8) : ParseTimestampVector :=
  let res := parseTimestamp bs
  let (et, ut) :=
    match res with
    | some pt =>
      let dt := buildDateTime pt
      let tz := withGmtOffset dt (pt.tzSeconds.getD 0)
      (dt.time, tz.utcTime)
    | none => (0, 0)
  { bytes := bs, expected := res, expectedTime := et, utcTime := ut }

def curatedTextCases : List String := [
  -- Valid date-only forms
  "2026-11-28",
  "2024-02-29",
  "2000-02-29",
  "1970-01-01",
  "1900-02-28",
  "2100-02-28",
  "2026-1-2",
  "0000-01-01",
  "+2026-11-28",
  "-0044-03-15",
  "-9999-01-01",
  "-10000-01-01",
  "-999999-01-01",
  "9999-12-31",
  "002026-01-01",
  "1969-12-31 23:59:59",
  "1969-12-31 23:59:59.5",
  "1969-12-31 23:59:59.000001",
  "0000-01-01 00:00:00.5",
  "-0004-02-29",
  "-0100-02-29",
  "-0400-02-29",
  "0000-02-29",
  "1600-02-29",
  "2400-02-29",
  "1700-02-29",
  "1800-02-29",
  "-0000-01-01",
  "-0-1-1",
  "+0-1-1",
  "+002026-01-01",
  "-002026-01-01",
  "2026-12-31 23:59:60",
  "2026-11-28 09:31:57.000000",
  "2026-+11-28",
  "2026-11-28 +09:31:57",
  "2026-11-28+02",
  "2026-11-28-03",
  "-00:00:00",
  "+14:00:01",
  "-12:00:01",
  "+13:60:00",
  "+12:00:60",
  "2026-11-28 09:31:57+14:00:01",
  "2026-11-28 09:31:57-12:00:01",
  "2026-11-28 09:31:57+13:60:00",
  "2026-11-28 09:31:57+12:00:60",
  "2026-11-28\r09:31:57",
  -- Valid date + time forms
  "2026-11-28 00:00:00",
  "2026-11-28T09:31:57",
  "2026-11-28 1:2:3",
  "2026-11-28 23:59:59",
  "2026-11-28T00:00:00",
  -- Fractional seconds (short, exact 6, truncated > 6)
  "2026-11-28 09:31:57.5",
  "2026-11-28 09:31:57.05",
  "2026-11-28 09:31:57.005",
  "2026-11-28 09:31:57.1234",
  "2026-11-28 09:31:57.12345",
  "2026-11-28 09:31:57.904995",
  "2026-11-28 09:31:57.000001",
  "2026-11-28 09:31:57.1234567",
  "2026-12-01T10:20:30.123456789Z",
  "2026-11-28 09:31:57.000000999",
  -- Timezone offsets (Z, z, +/-HH, +/-HH:MM, +/-HH:MM:SS, boundary offsets)
  "2026-11-28T09:31:57Z",
  "2026-11-28 09:31:57z",
  "2026-11-28 09:31:57+00",
  "2026-11-28 09:31:57-00",
  "2026-11-28 09:31:57+0",
  "2026-11-28 09:31:57-03",
  "2026-11-28 09:31:57+05:30",
  "2026-11-28 09:31:57-03:30",
  "2026-12-01 10:20:30+05:30:15",
  "2026-11-28 09:31:57+14",
  "2026-11-28 09:31:57+14:00",
  "2026-11-28 09:31:57+14:00:00",
  "2026-11-28 09:31:57-12",
  "2026-11-28 09:31:57-12:00",
  "2026-11-28 09:31:57-12:00:00",
  "2026-11-28 09:31:57.500-03",
  "2026-11-28 09:31:57.123456+14:00",
  -- Quirks present in current C3 implementation
  "2026-11-28 09:31:57Z+02:00",
  "2026-11-28T09:31:57z-03",
  "2026-11-28 09:31:57+00:99:99",
  "2026-11-28 09:31:57+12:99:99",
  "2026-11-28 09:31:57-10:99:99",
  -- Rejected empty / incomplete / malformed date
  "",
  " ",
  "-",
  "+",
  "2026",
  "2026-11",
  "2026-11-",
  "20261128",
  "not a date",
  "10000-01-01",
  "999999-01-01",
  "1000000-01-01",
  "+10000-01-01",
  "--2026-01-01",
  "+-2026-01-01",
  "2026-001-01",
  "2026-01-001",
  "2026--01-01",
  -- Rejected invalid calendar dates
  "2026-00-01",
  "2026-13-01",
  "2026-01-00",
  "2026-01-32",
  "2026-02-29",
  "1900-02-29",
  "2100-02-29",
  "2024-02-30",
  "2026-04-31",
  "2026-06-31",
  "2026-09-31",
  "2026-11-31",
  -- Rejected invalid time / fraction
  "2026-11-28t09:31:57",
  "2026-11-28\t09:31:57",
  "2026-11-28 09:31",
  "2026-11-28 09:31:",
  "2026-11-28 24:00:00",
  "2026-11-28 09:60:00",
  "2026-11-28 09:31:60",
  "2026-11-28 009:31:57",
  "2026-11-28 09:031:57",
  "2026-11-28 09:31:057",
  "2026-11-28 09:31:57.",
  "2026-11-28 09:31:57.Z",
  "2026-11-28 09:31:57.+01",
  "2026-11-28 09:31:57,5",
  "2026-11-28.5",
  -- Rejected invalid timezone / trailing bytes
  "2026-11-28Z",
  "2026-11-28+02:00",
  "2026-11-28 09:31:57ZZ",
  "2026-11-28 09:31:57z05:30",
  "2026-11-28 09:31:57+0530",
  "2026-11-28 09:31:57+14:01",
  "2026-11-28 09:31:57-12:01",
  "2026-11-28 09:31:57+15",
  "2026-11-28 09:31:57-13",
  "2026-11-28 09:31:57+05:3",
  "2026-11-28 09:31:57+05:30:1",
  "2026-11-28 09:31:57+05:30:15:00",
  "2026-11-28 09:31:57+",
  "2026-11-28 09:31:57-",
  -- Attack / injection vectors
  " 2026-11-28",
  "2026-11-28 ",
  "2026-11-28 09:31:57 ",
  "2026-11-28; DROP TABLE x",
  "2026-11-28' OR '1'='1",
  "2026-11-28\n",
  "2026-11-28 09:31:57\r\n",
  "2026-11-28 09:31:57 UTC",
  "2026-11-28é"
]

def curatedByteCases : List (List UInt8) :=
  [ bytesOf "2026-11-28" ++ [0],
    bytesOf "2026-11-28 09:31:57" ++ [0],
    [0] ++ bytesOf "2026-11-28",
    bytesOf "2026-11-28" ++ [0] ++ bytesOf " 09:31:57",
    bytesOf "2026-11-28 09:31:57.5" ++ [0],
    bytesOf "2026-11-28 09:31:57+00" ++ [255],
    [255, 254] ++ bytesOf "2026-11-28",
    bytesOf "2026-11-28 09:31:57Z" ++ [0],
    [50, 48, 50, 54, 45, 255, 49, 45, 48, 49] ]

-- Exhaustive short byte strings over a 9-byte interesting alphabet (lengths 0..2: 1 + 9 + 81 = 91)
def shortAlphabet : List UInt8 :=
  [0, 48, 45, 43, 32, 84, 58, 46, 90]

def exhaustiveShortStrings : List (List UInt8) :=
  [[]] ++
  (shortAlphabet.map fun a => [a]) ++
  (shortAlphabet.flatMap fun a => shortAlphabet.map fun b => [a, b])

-- Exhaustive calendar grid: 4 years x 4 months x 4 days = 64 cases
def exhaustiveDateGrid : List (List UInt8) :=
  ["2024", "2023", "1900", "2000"].flatMap fun y =>
    ["00", "02", "04", "13"].flatMap fun m =>
      ["28", "29", "30", "31"].map fun d =>
        bytesOf (y ++ "-" ++ m ++ "-" ++ d)

-- Exhaustive separator x hms matrix: 4 x 4 = 16 cases
def exhaustiveTimeMatrix : List (List UInt8) :=
  [" ", "T", "t", ""].flatMap fun sep =>
    ["00:00:00", "23:59:59", "24:00:00", "09:31"].map fun hms =>
      bytesOf ("2026-11-28" ++ sep ++ hms)

-- Exhaustive fraction x timezone matrix: 5 x 14 = 70 cases
def exhaustiveFracTzMatrix : List (List UInt8) :=
  ["", ".", ".5", ".123456", ".1234567"].flatMap fun frac =>
    ["", "Z", "z", "+00", "-03", "+05:30", "+14:00", "+14:01", "-12:00", "-12:01",
     "+05:30:15", "Z+01", "+0530", ";"].map fun tz =>
      bytesOf ("2026-11-28 09:31:57" ++ frac ++ tz)

-- Single-byte position mutations over "2026-11-28 09:31:57.5+02:30" (27 positions x 6 probes = 162)
def probeBytes : List UInt8 := [0, 48, 45, 58, 46, 120]

def replaceAt : List UInt8 → Nat → UInt8 → List UInt8
  | [], _, _ => []
  | _ :: xs, 0, v => v :: xs
  | x :: xs, n + 1, v => x :: replaceAt xs n v

def singleByteMutations : List (List UInt8) :=
  let base := bytesOf "2026-11-28 09:31:57.5+02:30"
  (List.range base.length).flatMap fun pos =>
    probeBytes.map fun b => replaceAt base pos b

def allParseByteCases : List (List UInt8) :=
  (curatedTextCases.map bytesOf) ++
  curatedByteCases ++
  exhaustiveShortStrings ++
  exhaustiveDateGrid ++
  exhaustiveTimeMatrix ++
  exhaustiveFracTzMatrix ++
  singleByteMutations

def parseTimestampVectors : List ParseTimestampVector :=
  allParseByteCases.map mkParseVector

/-!
  Section 5: C3 Conformance Test Code Generator (`generated`)
-/

def c3Int (i : Int) : String :=
  if i == -2147483648 then "(-2147483647 - 1)" else toString i

def formatDaysInMonthEntry (v : DaysInMonthVector) : String :=
  "\t{ .year = " ++ c3Int v.year ++ ", .month = " ++ c3Int v.month ++
  ", .expected = " ++ c3Int v.expected ++ " }"

def formatParseEntry (v : ParseTimestampVector) : String :=
  match v.expected with
  | none =>
    "\t{ .input = " ++ c3Bytes v.bytes ++ ", .accepted = " ++ c3Bool false ++
    ", .year = 0, .month = 0, .day = 0, .hour = 0, .minute = 0, .sec = 0, .usec = 0, " ++
    ".has_tz = " ++ c3Bool false ++ ", .tz_seconds = 0, .expected_time = 0, .utc_time = 0 }"
  | some pt =>
    let hasTz := pt.tzSeconds.isSome
    let tzVal := pt.tzSeconds.getD 0
    "\t{ .input = " ++ c3Bytes v.bytes ++ ", .accepted = " ++ c3Bool true ++
    ", .year = " ++ c3Int pt.year ++ ", .month = " ++ c3Int pt.month ++
    ", .day = " ++ c3Int pt.day ++ ", .hour = " ++ c3Int pt.hour ++
    ", .minute = " ++ c3Int pt.minute ++ ", .sec = " ++ c3Int pt.sec ++
    ", .usec = " ++ c3Int pt.usec ++ ", .has_tz = " ++ c3Bool hasTz ++
    ", .tz_seconds = " ++ c3Int tzVal ++ ", .expected_time = " ++ c3Long v.expectedTime ++
    ", .utc_time = " ++ c3Long v.utcTime ++ " }"

def c3Source : String :=
  let dimLines := String.intercalate ",\n" (daysInMonthVectors.map formatDaysInMonthEntry)
  let parseLines := String.intercalate ",\n" (parseTimestampVectors.map formatParseEntry)
  String.intercalate "\n" [
    "module sql;",
    "",
    "import std::time;",
    "import std::collections::maybe;",
    "",
    "struct LeanTimestampsDaysInMonthCase",
    "{",
    "\tint year;",
    "\tint month;",
    "\tint expected;",
    "}",
    "",
    "struct LeanTimestampsParseCase",
    "{",
    "\tString input;",
    "\tbool accepted;",
    "\tint year;",
    "\tint month;",
    "\tint day;",
    "\tint hour;",
    "\tint minute;",
    "\tint sec;",
    "\tint usec;",
    "\tbool has_tz;",
    "\tint tz_seconds;",
    "\tlong expected_time;",
    "\tlong utc_time;",
    "}",
    "",
    "const LeanTimestampsDaysInMonthCase[] LEAN_TIMESTAMPS_DAYS_IN_MONTH_VECTORS = {",
    dimLines,
    "};",
    "",
    "const LeanTimestampsParseCase[] LEAN_TIMESTAMPS_PARSE_VECTORS = {",
    parseLines,
    "};",
    "",
    "fn void test_lean_timestamps_days_in_month() @test",
    "{",
    "\tforeach (idx, item : LEAN_TIMESTAMPS_DAYS_IN_MONTH_VECTORS)",
    "\t{",
    "\t\tint actual = days_in_month(item.year, item.month);",
    "\t\tassert(actual == item.expected, \"days_in_month vector %d failed: expected %d, got %d\", idx, item.expected, actual);",
    "\t}",
    "}",
    "",
    "fn void test_lean_timestamps_parse_timestamp() @test",
    "{",
    "\tforeach (idx, item : LEAN_TIMESTAMPS_PARSE_VECTORS)",
    "\t{",
    "\t\tif (try parsed = parse_timestamp(item.input))",
    "\t\t{",
    "\t\t\tassert(item.accepted, \"parse_timestamp vector %d failed: expected PARSE_ERROR\", idx);",
    "\t\t\tassert(parsed.wall.year == item.year, \"parse_timestamp vector %d failed: year expected %d, got %d\", idx, item.year, parsed.wall.year);",
    "\t\t\tassert((int)parsed.wall.month.ordinal + 1 == item.month, \"parse_timestamp vector %d failed: month expected %d, got %d\", idx, item.month, (int)parsed.wall.month.ordinal + 1);",
    "\t\t\tassert((int)parsed.wall.day == item.day, \"parse_timestamp vector %d failed: day expected %d, got %d\", idx, item.day, (int)parsed.wall.day);",
    "\t\t\tassert((int)parsed.wall.hour == item.hour, \"parse_timestamp vector %d failed: hour expected %d, got %d\", idx, item.hour, (int)parsed.wall.hour);",
    "\t\t\tassert((int)parsed.wall.min == item.minute, \"parse_timestamp vector %d failed: min expected %d, got %d\", idx, item.minute, (int)parsed.wall.min);",
    "\t\t\tassert((int)parsed.wall.sec == item.sec, \"parse_timestamp vector %d failed: sec expected %d, got %d\", idx, item.sec, (int)parsed.wall.sec);",
    "\t\t\tassert(parsed.wall.usec == item.usec, \"parse_timestamp vector %d failed: usec expected %d, got %d\", idx, item.usec, parsed.wall.usec);",
    "\t\t\tassert((long)parsed.wall.time == item.expected_time, \"parse_timestamp vector %d failed: wall.time expected %d, got %d\", idx, item.expected_time, (long)parsed.wall.time);",
    "\t\t\tint offset_val = 0;",
    "\t\t\tif (item.has_tz)",
    "\t\t\t{",
    "\t\t\t\tif (try tz = parsed.tz_seconds.get())",
    "\t\t\t\t{",
    "\t\t\t\t\tassert(tz == item.tz_seconds, \"parse_timestamp vector %d failed: tz_seconds expected %d, got %d\", idx, item.tz_seconds, tz);",
    "\t\t\t\t\toffset_val = tz;",
    "\t\t\t\t}",
    "\t\t\t\telse",
    "\t\t\t\t{",
    "\t\t\t\t\tassert(false, \"parse_timestamp vector %d failed: expected tz_seconds\", idx);",
    "\t\t\t\t}",
    "\t\t\t}",
    "\t\t\telse",
    "\t\t\t{",
    "\t\t\t\tassert(!@ok(parsed.tz_seconds.get()), \"parse_timestamp vector %d failed: expected absent tz_seconds\", idx);",
    "\t\t\t}",
    "\t\t\tTzDateTime utc_dt = parsed.wall.with_gmt_offset(offset_val);",
    "\t\t\tassert((long)utc_dt.time == item.utc_time, \"parse_timestamp vector %d failed: utc.time expected %d, got %d\", idx, item.utc_time, (long)utc_dt.time);",
    "\t\t}",
    "\t\telse",
    "\t\t{",
    "\t\t\tassert(!item.accepted, \"parse_timestamp vector %d failed: expected accepted timestamp\", idx);",
    "\t\t}",
    "\t}",
    "}",
    ""
  ]

def generated : List (String × String) :=
  [("lean_timestamps_conformance_test.c3", c3Source)]

end SqlSpec.Timestamps
