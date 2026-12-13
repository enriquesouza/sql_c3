import SqlSpec.Emit
import SqlSpec.Timestamps

namespace SqlSpec.Arrays

open SqlSpec.Emit

-- ============================================================================
-- 1. Constants, byte predicates, and helpers
-- ============================================================================

def bSpace : UInt8 := 32
def bTab : UInt8 := 9
def bQuote : UInt8 := 34
def bComma : UInt8 := 44
def bBackslash : UInt8 := 92
def bLBrace : UInt8 := 123
def bRBrace : UInt8 := 125
def bPlus : UInt8 := 43
def bMinus : UInt8 := 45
def bNULL : List UInt8 := [78, 85, 76, 76]
def bLitT : List UInt8 := [116]
def bLitTrue : List UInt8 := [116, 114, 117, 101]
def bLitOne : List UInt8 := [49]

def INT64_MIN : Int := -9223372036854775808
def INT64_MAX : Int := 9223372036854775807
def INT32_MIN : Int := -2147483648
def INT32_MAX : Int := 2147483647

def isBlankByte (b : UInt8) : Bool :=
  b == bSpace || b == bTab

def isUnquotedDelim (b : UInt8) : Bool :=
  b == bComma || b == bSpace || b == bTab

def isForbiddenUnquoted (b : UInt8) : Bool :=
  b == bQuote || b == bLBrace || b == bBackslash || b == bRBrace

def isDigitByte (b : UInt8) : Bool :=
  48 ≤ b.toNat && b.toNat ≤ 57

def isOdigitByte (b : UInt8) : Bool :=
  48 ≤ b.toNat && b.toNat ≤ 55

def sliceBytes (s : List UInt8) (lo hi : Nat) : List UInt8 :=
  (s.drop lo).take (hi - lo)

-- ============================================================================
-- 2. Executable Model (mirrors src/sql/text.c3 byte for byte)
-- ============================================================================

def countLeadingBlanks : List UInt8 → Nat
  | [] => 0
  | b :: bs => if isBlankByte b then 1 + countLeadingBlanks bs else 0

def skipBlanks (s : List UInt8) (i : Nat) : Nat :=
  if i < s.length then i + countLeadingBlanks (s.drop i) else i

def skipBlanksSigned (s : List UInt8) (i : Int) : Int :=
  if i < 0 then i else Int.ofNat (skipBlanks s i.toNat)

structure ArrayElement where
  start : Nat
  endPos : Nat
  quoted : Bool
  deriving DecidableEq, Repr

def scanQuotedEnd (rest : List UInt8) (offset : Nat) (escaped : Bool) : Option Nat :=
  match rest with
  | [] => none
  | c :: cs =>
    if escaped then
      scanQuotedEnd cs (offset + 1) false
    else if c == bBackslash then
      scanQuotedEnd cs (offset + 1) true
    else if c == bQuote then
      some (offset + 1)
    else
      scanQuotedEnd cs (offset + 1) false

def takeUnquotedLen : List UInt8 → Nat
  | [] => 0
  | b :: bs => if isUnquotedDelim b then 0 else 1 + takeUnquotedLen bs

def hasForbiddenUnquoted : List UInt8 → Bool
  | [] => false
  | b :: bs => isForbiddenUnquoted b || hasForbiddenUnquoted bs

def findArrayElement (s : List UInt8) (atPos : Nat) : Option ArrayElement :=
  let start := skipBlanks s atPos
  if h : start < s.length then
    if s[start] == bQuote then
      if start + 1 ≥ s.length then
        none
      else
        match scanQuotedEnd (s.drop (start + 1)) 0 false with
        | none => none
        | some relEnd => some { start := start, endPos := start + 1 + relEnd, quoted := true }
    else
      let unqLen := takeUnquotedLen (s.drop start)
      let endPos := start + unqLen
      if hasForbiddenUnquoted (sliceBytes s start endPos) then
        none
      else
        some { start := start, endPos := endPos, quoted := false }
  else
    none

def findArrayElementSigned (s : List UInt8) (atPos : Int) : Option ArrayElement :=
  if atPos < 0 then none else findArrayElement s atPos.toNat

def ctrlUnescapeByte (c : UInt8) : Option UInt8 :=
  if c == 98 then some 8
  else if c == 102 then some 12
  else if c == 110 then some 10
  else if c == 114 then some 13
  else if c == 116 then some 9
  else none

def octDigitVal (b : UInt8) : Nat :=
  b.toNat - 48

def unescapeElement (text : List UInt8) : List UInt8 :=
  match text with
  | [] => []
  | b :: bs =>
    if b != bBackslash then
      b :: unescapeElement bs
    else
      match bs with
      | [] => [bBackslash]
      | c :: cs =>
        match ctrlUnescapeByte c with
        | some u => u :: unescapeElement cs
        | none =>
          if isOdigitByte c then
            match cs with
            | c1 :: c2 :: cs' =>
              if isOdigitByte c1 && isOdigitByte c2 then
                let val := (octDigitVal c * 64 + octDigitVal c1 * 8 + octDigitVal c2) % 256
                UInt8.ofNat val :: unescapeElement cs'
              else if isOdigitByte c1 then
                let val := (octDigitVal c * 8 + octDigitVal c1) % 256
                UInt8.ofNat val :: unescapeElement (c2 :: cs')
              else
                UInt8.ofNat (octDigitVal c) :: unescapeElement (c1 :: c2 :: cs')
            | [c1] =>
              if isOdigitByte c1 then
                let val := (octDigitVal c * 8 + octDigitVal c1) % 256
                UInt8.ofNat val :: unescapeElement []
              else
                UInt8.ofNat (octDigitVal c) :: unescapeElement [c1]
            | [] =>
              [UInt8.ofNat (octDigitVal c)]
          else
            c :: unescapeElement cs
termination_by text.length

def unescapeLen (text : List UInt8) : Nat :=
  match text with
  | [] => 0
  | b :: bs =>
    if b != bBackslash then
      1 + unescapeLen bs
    else
      match bs with
      | [] => 1
      | c :: cs =>
        match ctrlUnescapeByte c with
        | some _ => 1 + unescapeLen cs
        | none =>
          if isOdigitByte c then
            match cs with
            | c1 :: c2 :: cs' =>
              if isOdigitByte c1 && isOdigitByte c2 then
                1 + unescapeLen cs'
              else if isOdigitByte c1 then
                1 + unescapeLen (c2 :: cs')
              else
                1 + unescapeLen (c1 :: c2 :: cs')
            | [c1] =>
              if isOdigitByte c1 then 1 else 1 + unescapeLen [c1]
            | [] => 1
          else
            1 + unescapeLen cs
termination_by text.length

def unescapeElementMode (text : List UInt8) (write : Bool) : Nat × List UInt8 :=
  match text with
  | [] => (0, [])
  | b :: bs =>
    if b != bBackslash then
      let r := unescapeElementMode bs write
      (1 + r.1, if write then b :: r.2 else [])
    else
      match bs with
      | [] => (1, if write then [bBackslash] else [])
      | c :: cs =>
        match ctrlUnescapeByte c with
        | some u =>
          let r := unescapeElementMode cs write
          (1 + r.1, if write then u :: r.2 else [])
        | none =>
          if isOdigitByte c then
            match cs with
            | c1 :: c2 :: cs' =>
              if isOdigitByte c1 && isOdigitByte c2 then
                let val := (octDigitVal c * 64 + octDigitVal c1 * 8 + octDigitVal c2) % 256
                let r := unescapeElementMode cs' write
                (1 + r.1, if write then UInt8.ofNat val :: r.2 else [])
              else if isOdigitByte c1 then
                let val := (octDigitVal c * 8 + octDigitVal c1) % 256
                let r := unescapeElementMode (c2 :: cs') write
                (1 + r.1, if write then UInt8.ofNat val :: r.2 else [])
              else
                let r := unescapeElementMode (c1 :: c2 :: cs') write
                (1 + r.1, if write then UInt8.ofNat (octDigitVal c) :: r.2 else [])
            | [c1] =>
              if isOdigitByte c1 then
                let val := (octDigitVal c * 8 + octDigitVal c1) % 256
                let r := unescapeElementMode [] write
                (1 + r.1, if write then UInt8.ofNat val :: r.2 else [])
              else
                let r := unescapeElementMode [c1] write
                (1 + r.1, if write then UInt8.ofNat (octDigitVal c) :: r.2 else [])
            | [] =>
              (1, if write then [UInt8.ofNat (octDigitVal c)] else [])
          else
            let r := unescapeElementMode cs write
            (1 + r.1, if write then c :: r.2 else [])
termination_by text.length

def allDigits : List UInt8 → Bool
  | [] => true
  | b :: bs => isDigitByte b && allDigits bs

def isDecimalInteger : List UInt8 → Bool
  | [] => false
  | b :: bs =>
    if b == bMinus || b == bPlus then
      !bs.isEmpty && allDigits bs
    else
      isDigitByte b && allDigits bs

def parseDigitsNat (bs : List UInt8) (acc : Nat) : Nat :=
  match bs with
  | [] => acc
  | b :: rest => parseDigitsNat rest (acc * 10 + (b.toNat - 48))

def parseLong (text : List UInt8) : Option Int :=
  if !isDecimalInteger text then
    none
  else
    match text with
    | [] => none
    | b :: bs =>
      let val : Int :=
        if b == bMinus then -(Int.ofNat (parseDigitsNat bs 0))
        else if b == bPlus then Int.ofNat (parseDigitsNat bs 0)
        else Int.ofNat (parseDigitsNat (b :: bs) 0)
      if INT64_MIN ≤ val && val ≤ INT64_MAX then some val else none

def parseInt32 (text : List UInt8) : Option Int :=
  match parseLong text with
  | some v => if INT32_MIN ≤ v && v ≤ INT32_MAX then some v else none
  | none => none

def convertBoolElem (text : List UInt8) : Bool :=
  text == bLitT || text == bLitTrue || text == bLitOne

def zstrPrefix : List UInt8 → List UInt8
  | [] => []
  | b :: bs => if b == 0 then [] else b :: zstrPrefix bs

def stripBraces (raw : List UInt8) : Option (List UInt8) :=
  if raw.length ≥ 2 && raw.head? == some bLBrace && raw.getLast? == some bRBrace then
    some ((raw.drop 1).dropLast)
  else
    none

def parseLongElem (lenient : Bool) (quoted : Bool) (slice : List UInt8) : Option Int :=
  if !quoted then
    if slice == bNULL then
      if lenient then some 0 else none
    else
      parseLong slice
  else
    let inner := sliceBytes slice 1 (slice.length - 1)
    parseLong (unescapeElement inner)

def parseStringElem (lenient : Bool) (quoted : Bool) (slice : List UInt8) : Option (List UInt8) :=
  if !quoted then
    if slice == bNULL then
      if lenient then some [] else none
    else
      some slice
  else
    let inner := sliceBytes slice 1 (slice.length - 1)
    some (unescapeElement inner)

-- Basic bounds needed for parseArrayBody termination
theorem countLeadingBlanks_le (l : List UInt8) : countLeadingBlanks l ≤ l.length := by
  induction l with
  | nil => simp [countLeadingBlanks]
  | cons b bs ih =>
    simp only [countLeadingBlanks, List.length_cons]
    split <;> omega

theorem skipBlanks_ge (s : List UInt8) (i : Nat) : i ≤ skipBlanks s i := by
  simp only [skipBlanks]
  split <;> omega

theorem skipBlanks_le_len (s : List UInt8) (i : Nat) (h : i ≤ s.length) :
    skipBlanks s i ≤ s.length := by
  simp only [skipBlanks]
  split
  · have hb := countLeadingBlanks_le (s.drop i)
    simp only [List.length_drop] at hb
    omega
  · omega

theorem scanQuotedEnd_bounds (rest : List UInt8) (offset : Nat) (escaped : Bool) (res : Nat)
    (h : scanQuotedEnd rest offset escaped = some res) :
    offset < res ∧ res ≤ offset + rest.length := by
  induction rest generalizing offset escaped with
  | nil => simp [scanQuotedEnd] at h
  | cons c cs ih =>
    simp only [scanQuotedEnd] at h
    split at h
    · have ih' := ih (offset + 1) false h
      simp only [List.length_cons]
      omega
    · split at h
      · have ih' := ih (offset + 1) true h
        simp only [List.length_cons]
        omega
      · split at h
        · cases h
          simp only [List.length_cons]
          omega
        · have ih' := ih (offset + 1) false h
          simp only [List.length_cons]
          omega

theorem takeUnquotedLen_le (l : List UInt8) : takeUnquotedLen l ≤ l.length := by
  induction l with
  | nil => simp [takeUnquotedLen]
  | cons b bs ih =>
    simp only [takeUnquotedLen, List.length_cons]
    split <;> omega

theorem findArrayElement_bounds (s : List UInt8) (atPos : Nat) (elem : ArrayElement)
    (h : findArrayElement s atPos = some elem) :
    atPos ≤ elem.start ∧ elem.start ≤ elem.endPos ∧ elem.endPos ≤ s.length ∧
      (elem.quoted = true → elem.start + 2 ≤ elem.endPos) := by
  simp only [findArrayElement] at h
  split at h
  · rename_i hs
    split at h
    · split at h
      · simp at h
      · match hm : scanQuotedEnd (s.drop (skipBlanks s atPos + 1)) 0 false with
        | none => simp [hm] at h
        | some relEnd =>
          simp [hm] at h
          cases h
          have hb := scanQuotedEnd_bounds (s.drop (skipBlanks s atPos + 1)) 0 false relEnd hm
          simp only [List.length_drop] at hb
          have hge := skipBlanks_ge s atPos
          dsimp only
          refine ⟨hge, by omega, by omega, ?_⟩
          intro _
          omega
    · split at h
      · simp at h
      · cases h
        have hge := skipBlanks_ge s atPos
        have htu := takeUnquotedLen_le (s.drop (skipBlanks s atPos))
        simp only [List.length_drop] at htu
        dsimp only
        refine ⟨hge, by omega, by omega, ?_⟩
        intro hq
        simp at hq
  · simp at h

def parseArrayBody {α : Type} (body : List UInt8) (i : Nat)
    (decodeElem : Bool → List UInt8 → Option α) : Option (List α) :=
  match hm : findArrayElement body i with
  | none => none
  | some elem =>
    let slice := sliceBytes body elem.start elem.endPos
    match decodeElem elem.quoted slice with
    | none => none
    | some v =>
      let next := skipBlanks body elem.endPos
      if h : next < body.length then
        if body[next] == bComma then
          match parseArrayBody body (next + 1) decodeElem with
          | none => none
          | some rest => some (v :: rest)
        else
          none
      else
        some [v]
termination_by body.length - i
decreasing_by
  have _hfb := findArrayElement_bounds body i elem hm
  have _hsb := skipBlanks_ge body elem.endPos
  omega

def parseArrayWith {α : Type} (raw : List UInt8)
    (decodeElem : Bool → List UInt8 → Option α) : Option (List α) :=
  match stripBraces raw with
  | none => none
  | some body =>
    if body.isEmpty then some []
    else parseArrayBody body 0 decodeElem

def parseArrayLong (raw : List UInt8) : Option (List Int) :=
  parseArrayWith raw (parseLongElem false)

def parseArrayLenientLong (raw : List UInt8) : Option (List Int) :=
  parseArrayWith raw (parseLongElem true)

def parseArrayString (raw : List UInt8) : Option (List (List UInt8)) :=
  parseArrayWith raw (parseStringElem false)

def parseArrayLenientString (raw : List UInt8) : Option (List (List UInt8)) :=
  parseArrayWith raw (parseStringElem true)

def checkArrayElement (body : List UInt8) (atPos : Nat) (lenient checkUnq : Bool)
    (decodeCheck : List UInt8 → Bool) : Option Nat :=
  match findArrayElement body atPos with
  | none => none
  | some elem =>
    if elem.quoted then
      some elem.endPos
    else
      let sl := sliceBytes body elem.start elem.endPos
      if sl == bNULL then
        if !lenient then none else some elem.endPos
      else if checkUnq then
        if decodeCheck sl then some elem.endPos else none
      else
        some elem.endPos

def countAndCheckBody (body : List UInt8) (i count : Nat) (lenient checkUnq : Bool)
    (decodeCheck : List UInt8 → Bool) : Option Nat :=
  match hm : findArrayElement body i with
  | none => none
  | some elem =>
    let checked : Bool :=
      if elem.quoted then true
      else
        let sl := sliceBytes body elem.start elem.endPos
        if sl == bNULL then lenient
        else if checkUnq then decodeCheck sl
        else true
    if !checked then none
    else
      let next := skipBlanks body elem.endPos
      if h : next < body.length then
        if body[next] == bComma then
          countAndCheckBody body (next + 1) (count + 1) lenient checkUnq decodeCheck
        else
          none
      else
        some (count + 1)
termination_by body.length - i
decreasing_by
  have _hfb := findArrayElement_bounds body i elem hm
  have _hsb := skipBlanks_ge body elem.endPos
  omega

def parseArrayPolicy {α : Type} (raw : List UInt8) (lenient checkUnq : Bool)
    (decodeCheck : List UInt8 → Bool) (decodeElem : Bool → List UInt8 → Option α) : Option (List α) :=
  match stripBraces raw with
  | none => none
  | some body =>
    if body.isEmpty then some []
    else
      match countAndCheckBody body 0 0 lenient checkUnq decodeCheck with
      | none => none
      | some _ => parseArrayBody body 0 decodeElem

def parseInt32Elem (lenient : Bool) (quoted : Bool) (slice : List UInt8) : Option Int :=
  if !quoted && slice == bNULL then
    if lenient then some 0 else none
  else
    let text := if quoted then unescapeElement (sliceBytes slice 1 (slice.length - 1)) else slice
    parseInt32 text

def parseBoolElem (lenient : Bool) (quoted : Bool) (slice : List UInt8) : Option Bool :=
  if !quoted && slice == bNULL then
    if lenient then some false else none
  else
    let text := if quoted then unescapeElement (sliceBytes slice 1 (slice.length - 1)) else slice
    some (convertBoolElem text)

def parseZStringElem (lenient : Bool) (quoted : Bool) (slice : List UInt8) : Option (List UInt8) :=
  if !quoted && slice == bNULL then
    if lenient then some [] else none
  else
    let text := if quoted then unescapeElement (sliceBytes slice 1 (slice.length - 1)) else slice
    some (zstrPrefix text)

def parseDateTimeElem (lenient : Bool) (quoted : Bool) (slice : List UInt8) : Option Int :=
  if !quoted && slice == bNULL then
    if lenient then some 0 else none
  else
    let text := if quoted then unescapeElement (sliceBytes slice 1 (slice.length - 1)) else slice
    match SqlSpec.Timestamps.parseTimestamp text with
    | none => none
    | some pt => some (SqlSpec.Timestamps.buildDateTime pt).time

def parseTzDateTimeElem (lenient : Bool) (quoted : Bool) (slice : List UInt8) : Option Int :=
  if !quoted && slice == bNULL then
    if lenient then some 0 else none
  else
    let text := if quoted then unescapeElement (sliceBytes slice 1 (slice.length - 1)) else slice
    match SqlSpec.Timestamps.parseTimestamp text with
    | none => none
    | some pt =>
      let dt := SqlSpec.Timestamps.buildDateTime pt
      some (SqlSpec.Timestamps.withGmtOffset dt (pt.tzSeconds.getD 0)).utcTime

def parseArrayInt (raw : List UInt8) : Option (List Int) :=
  parseArrayWith raw (parseInt32Elem false)

def parseArrayLenientInt (raw : List UInt8) : Option (List Int) :=
  parseArrayWith raw (parseInt32Elem true)

def parseArrayBool (raw : List UInt8) : Option (List Bool) :=
  parseArrayWith raw (parseBoolElem false)

def parseArrayLenientBool (raw : List UInt8) : Option (List Bool) :=
  parseArrayWith raw (parseBoolElem true)

def parseArrayZString (raw : List UInt8) : Option (List (List UInt8)) :=
  parseArrayWith raw (parseZStringElem false)

def parseArrayLenientZString (raw : List UInt8) : Option (List (List UInt8)) :=
  parseArrayWith raw (parseZStringElem true)

def parseArrayDateTime (raw : List UInt8) : Option (List Int) :=
  parseArrayWith raw (parseDateTimeElem false)

def parseArrayLenientDateTime (raw : List UInt8) : Option (List Int) :=
  parseArrayWith raw (parseDateTimeElem true)

def parseArrayTzDateTime (raw : List UInt8) : Option (List Int) :=
  parseArrayWith raw (parseTzDateTimeElem false)

def parseArrayLenientTzDateTime (raw : List UInt8) : Option (List Int) :=
  parseArrayWith raw (parseTzDateTimeElem true)

-- ============================================================================
-- 3. Declarative Specifications (loop-free)
-- ============================================================================

def IsBlankByte (b : UInt8) : Prop :=
  b = bSpace ∨ b = bTab

def IsBlankList (bs : List UInt8) : Prop :=
  ∀ b ∈ bs, IsBlankByte b

def IsUnquotedDelim (b : UInt8) : Prop :=
  b = bComma ∨ b = bSpace ∨ b = bTab

def IsForbiddenUnquoted (b : UInt8) : Prop :=
  b = bQuote ∨ b = bLBrace ∨ b = bBackslash ∨ b = bRBrace

def SkipBlanksSpec (s : List UInt8) (i j : Nat) : Prop :=
  if i ≥ s.length then
    j = i
  else
    i ≤ j ∧ j ≤ s.length ∧
      (∀ k (hk : k < s.length), i ≤ k → k < j → IsBlankByte (s[k])) ∧
      (∀ (hj : j < s.length), ¬ IsBlankByte (s[j]))

inductive ValidQuotedBody : List UInt8 → Prop
  | nil : ValidQuotedBody []
  | plain (b : UInt8) (bs : List UInt8) :
      b ≠ bQuote → b ≠ bBackslash → ValidQuotedBody bs → ValidQuotedBody (b :: bs)
  | esc (b : UInt8) (bs : List UInt8) :
      ValidQuotedBody bs → ValidQuotedBody (bBackslash :: b :: bs)

def IsQuotedElemSpec (s : List UInt8) (start endPos : Nat) : Prop :=
  ∃ h1 : start < s.length, ∃ h2 : start + 2 ≤ endPos, ∃ h3 : endPos ≤ s.length,
    s[start] = bQuote ∧
    s[endPos - 1]'(by omega) = bQuote ∧
    ValidQuotedBody (sliceBytes s (start + 1) (endPos - 1))

def IsUnquotedElemSpec (s : List UInt8) (start endPos : Nat) : Prop :=
  start ≤ endPos ∧ endPos ≤ s.length ∧
    (∀ k (hk : k < s.length), start ≤ k → k < endPos →
      ¬ IsUnquotedDelim (s[k]) ∧ ¬ IsForbiddenUnquoted (s[k])) ∧
    (∀ (he : endPos < s.length), IsUnquotedDelim (s[endPos]))

def FindArrayElementSpec (s : List UInt8) (atPos : Nat) (elem : ArrayElement) : Prop :=
  SkipBlanksSpec s atPos elem.start ∧
  elem.start < s.length ∧
  ((elem.quoted = true ∧ IsQuotedElemSpec s elem.start elem.endPos) ∨
   (elem.quoted = false ∧ IsUnquotedElemSpec s elem.start elem.endPos))

inductive UnescapeSpec : List UInt8 → List UInt8 → Prop
  | nil : UnescapeSpec [] []
  | plain (b : UInt8) (bs out : List UInt8) :
      b ≠ bBackslash → UnescapeSpec bs out → UnescapeSpec (b :: bs) (b :: out)
  | trailingSlash :
      UnescapeSpec [bBackslash] [bBackslash]
  | ctrl (c u : UInt8) (bs out : List UInt8) :
      ctrlUnescapeByte c = some u → UnescapeSpec bs out →
      UnescapeSpec (bBackslash :: c :: bs) (u :: out)
  | oct1 (c : UInt8) (rest out : List UInt8) :
      isOdigitByte c = true →
      (∀ c1 xs, rest = c1 :: xs → isOdigitByte c1 = false) →
      UnescapeSpec rest out →
      UnescapeSpec (bBackslash :: c :: rest) (UInt8.ofNat (octDigitVal c) :: out)
  | oct2 (c c1 : UInt8) (rest out : List UInt8) :
      isOdigitByte c = true → isOdigitByte c1 = true →
      (∀ c2 xs, rest = c2 :: xs → isOdigitByte c2 = false) →
      UnescapeSpec rest out →
      UnescapeSpec (bBackslash :: c :: c1 :: rest)
        (UInt8.ofNat ((octDigitVal c * 8 + octDigitVal c1) % 256) :: out)
  | oct3 (c c1 c2 : UInt8) (rest out : List UInt8) :
      isOdigitByte c = true → isOdigitByte c1 = true → isOdigitByte c2 = true →
      UnescapeSpec rest out →
      UnescapeSpec (bBackslash :: c :: c1 :: c2 :: rest)
        (UInt8.ofNat ((octDigitVal c * 64 + octDigitVal c1 * 8 + octDigitVal c2) % 256) :: out)
  | other (c : UInt8) (bs out : List UInt8) :
      ctrlUnescapeByte c = none → isOdigitByte c = false →
      UnescapeSpec bs out →
      UnescapeSpec (bBackslash :: c :: bs) (c :: out)

def AllDigitBytes (bs : List UInt8) : Prop :=
  ∀ b ∈ bs, 48 ≤ b.toNat ∧ b.toNat ≤ 57

def DigitsNatVal : List UInt8 → Nat
  | [] => 0
  | b :: bs => (b.toNat - 48) * 10 ^ bs.length + DigitsNatVal bs

inductive ParseLongSpec : List UInt8 → Int → Prop
  | unsigned (d : UInt8) (ds : List UInt8) (v : Int) :
      48 ≤ d.toNat ∧ d.toNat ≤ 57 →
      AllDigitBytes ds →
      v = Int.ofNat (DigitsNatVal (d :: ds)) →
      INT64_MIN ≤ v ∧ v ≤ INT64_MAX →
      ParseLongSpec (d :: ds) v
  | plus (ds : List UInt8) (v : Int) :
      ds ≠ [] →
      AllDigitBytes ds →
      v = Int.ofNat (DigitsNatVal ds) →
      INT64_MIN ≤ v ∧ v ≤ INT64_MAX →
      ParseLongSpec (bPlus :: ds) v
  | minus (ds : List UInt8) (v : Int) :
      ds ≠ [] →
      AllDigitBytes ds →
      v = -(Int.ofNat (DigitsNatVal ds)) →
      INT64_MIN ≤ v ∧ v ≤ INT64_MAX →
      ParseLongSpec (bMinus :: ds) v

inductive ArrayToken where
  | unquoted (bytes : List UInt8)
  | quoted (inner : List UInt8)
  deriving DecidableEq, Repr

def renderToken : ArrayToken → List UInt8
  | .unquoted bs => bs
  | .quoted inner => bQuote :: inner ++ [bQuote]

def ValidUnquotedBytes (bs : List UInt8) : Prop :=
  ∀ b ∈ bs, ¬ IsUnquotedDelim b ∧ ¬ IsForbiddenUnquoted b

def ValidToken : ArrayToken → Prop
  | .unquoted bs => ValidUnquotedBytes bs
  | .quoted inner => ValidQuotedBody inner

inductive BodyTokens : List UInt8 → List ArrayToken → Prop
  | single (bL bR : List UInt8) (t : ArrayToken) :
      IsBlankList bL → IsBlankList bR → ValidToken t →
      renderToken t ≠ [] →
      BodyTokens (bL ++ renderToken t ++ bR) [t]
  | cons (bL bR : List UInt8) (t : ArrayToken) (restBytes : List UInt8) (restToks : List ArrayToken) :
      IsBlankList bL → IsBlankList bR → ValidToken t →
      BodyTokens restBytes restToks →
      BodyTokens (bL ++ renderToken t ++ bR ++ bComma :: restBytes) (t :: restToks)

def EvalLongToken (lenient : Bool) : ArrayToken → Int → Prop
  | .unquoted bs, v =>
      if bs = bNULL then lenient = true ∧ v = 0
      else ParseLongSpec bs v
  | .quoted inner, v =>
      ∃ u, UnescapeSpec inner u ∧ ParseLongSpec u v

def EvalStringToken (lenient : Bool) : ArrayToken → List UInt8 → Prop
  | .unquoted bs, v =>
      if bs = bNULL then lenient = true ∧ v = []
      else v = bs
  | .quoted inner, v =>
      UnescapeSpec inner v

inductive ListRel {α β : Type} (R : α → β → Prop) : List α → List β → Prop
  | nil : ListRel R [] []
  | cons {a : α} {b : β} {as : List α} {bs : List β} :
      R a b → ListRel R as bs → ListRel R (a :: as) (b :: bs)

def ParseArraySpec {α : Type} (Eval : ArrayToken → α → Prop)
    (raw : List UInt8) (res : List α) : Prop :=
  ∃ body, stripBraces raw = some body ∧
    ((body = [] ∧ res = []) ∨
     (body ≠ [] ∧ ∃ toks, BodyTokens body toks ∧ ListRel Eval toks res))

-- ============================================================================
-- 4. Theorems
-- ============================================================================

-- ---- 4.1 Helper lemmas for byte predicates and slicing ----

private theorem isBlankByte_iff (b : UInt8) : isBlankByte b = true ↔ IsBlankByte b := by
  simp [isBlankByte, IsBlankByte]

private theorem isUnquotedDelim_iff (b : UInt8) : isUnquotedDelim b = true ↔ IsUnquotedDelim b := by
  simp [isUnquotedDelim, IsUnquotedDelim, or_assoc]

private theorem isForbiddenUnquoted_iff (b : UInt8) :
    isForbiddenUnquoted b = true ↔ IsForbiddenUnquoted b := by
  simp [isForbiddenUnquoted, IsForbiddenUnquoted, or_assoc]

private theorem sliceBytes_empty_hi (s : List UInt8) (lo : Nat) :
    sliceBytes s lo lo = [] := by
  simp [sliceBytes]

private theorem getElem_drop_add (s : List UInt8) (a b : Nat) (h : a + b < s.length) :
    (s.drop a)[b]'(by simp [List.length_drop]; omega) = s[a + b]'h := by
  simp [List.getElem_drop]

-- ---- 4.2 Theorems for skipBlanks ----

private theorem countLeadingBlanks_all_blank (l : List UInt8) (k : Nat)
    (hk : k < countLeadingBlanks l) :
    ∃ hkl : k < l.length, IsBlankByte (l[k]'hkl) := by
  induction l generalizing k with
  | nil => simp [countLeadingBlanks] at hk
  | cons b bs ih =>
    simp only [countLeadingBlanks] at hk
    split at hk
    · rename_i hb
      cases k with
      | zero =>
        refine ⟨by simp, ?_⟩
        simpa [isBlankByte_iff] using hb
      | succ k' =>
        have hk' : k' < countLeadingBlanks bs := by omega
        obtain ⟨hkl, hbl⟩ := ih k' hk'
        exact ⟨by simp; omega, hbl⟩
    · omega

private theorem countLeadingBlanks_stop (l : List UInt8)
    (hl : countLeadingBlanks l < l.length) :
    ¬ IsBlankByte (l[countLeadingBlanks l]'hl) := by
  induction l with
  | nil => simp at hl
  | cons b bs ih =>
    by_cases hb : isBlankByte b = true
    · have hc : countLeadingBlanks (b :: bs) = 1 + countLeadingBlanks bs := by
        simp [countLeadingBlanks, hb]
      have hl' : countLeadingBlanks bs < bs.length := by
        simp only [List.length_cons, hc] at hl
        omega
      have ih' := ih hl'
      have hidx_eq : 1 + countLeadingBlanks bs = countLeadingBlanks bs + 1 := Nat.add_comm 1 _
      simp only [hc, hidx_eq, List.getElem_cons_succ]
      exact ih'
    · have hb' : isBlankByte b = false := by
        cases h : isBlankByte b <;> simp_all
      have hc : countLeadingBlanks (b :: bs) = 0 := by
        simp [countLeadingBlanks, hb']
      have hnb : ¬ IsBlankByte b := by
        rw [← isBlankByte_iff]; simp [hb']
      simpa [hc] using hnb

theorem skipBlanks_sound (s : List UInt8) (i : Nat) :
    SkipBlanksSpec s i (skipBlanks s i) := by
  by_cases hi : i < s.length
  · have hnotge : ¬ (i ≥ s.length) := by omega
    have hsb : skipBlanks s i = i + countLeadingBlanks (s.drop i) := by
      simp [skipBlanks, hi]
    rw [hsb]
    simp only [SkipBlanksSpec, hnotge, ↓reduceIte]
    have hle := countLeadingBlanks_le (s.drop i)
    simp only [List.length_drop] at hle
    refine ⟨by omega, by omega, ?_, ?_⟩
    · intro k hk hik hkj
      have hsub : k - i < countLeadingBlanks (s.drop i) := by omega
      obtain ⟨hkl, hbl⟩ := countLeadingBlanks_all_blank (s.drop i) (k - i) hsub
      have hadd : i + (k - i) = k := by omega
      have heq := getElem_drop_add s i (k - i) (by omega)
      simp only [hadd] at heq
      rw [← heq]
      exact hbl
    · intro hj
      have hlt : countLeadingBlanks (s.drop i) < (s.drop i).length := by
        simp only [List.length_drop]
        omega
      have hstop := countLeadingBlanks_stop (s.drop i) hlt
      have heq := getElem_drop_add s i (countLeadingBlanks (s.drop i)) hj
      rw [← heq]
      exact hstop
  · have hge : i ≥ s.length := by omega
    have hsb : skipBlanks s i = i := by simp [skipBlanks, hi]
    rw [hsb]
    simp [SkipBlanksSpec, hge]

theorem skipBlanks_complete (s : List UInt8) (i j : Nat)
    (hspec : SkipBlanksSpec s i j) :
    skipBlanks s i = j := by
  have hm := skipBlanks_sound s i
  simp only [SkipBlanksSpec] at hspec hm
  by_cases hge : i ≥ s.length
  · simp only [hge, ↓reduceIte] at hspec hm
    rw [hm, hspec]
  · simp only [hge, ↓reduceIte] at hspec hm
    obtain ⟨hij, hjlen, hjblank, hjstop⟩ := hspec
    obtain ⟨him, hmlen, hmblank, hmstop⟩ := hm
    by_cases hlt : skipBlanks s i < j
    · have hbl := hjblank (skipBlanks s i) (by omega) him hlt
      have hnb := hmstop (by omega)
      exact False.elim (hnb hbl)
    · by_cases hgt : j < skipBlanks s i
      · have hbl := hmblank j (by omega) hij hgt
        have hnb := hjstop (by omega)
        exact False.elim (hnb hbl)
      · omega

theorem skipBlanks_idempotent (s : List UInt8) (i : Nat) :
    skipBlanks s (skipBlanks s i) = skipBlanks s i := by
  have hm := skipBlanks_sound s i
  apply skipBlanks_complete s (skipBlanks s i) (skipBlanks s i)
  simp only [SkipBlanksSpec] at hm ⊢
  by_cases hge : skipBlanks s i ≥ s.length
  · simp [hge]
  · simp only [hge, ↓reduceIte]
    by_cases hige : i ≥ s.length
    · simp only [hige, ↓reduceIte] at hm
      rw [hm] at hge
      exact False.elim (hge hige)
    · simp only [hige, ↓reduceIte] at hm
      refine ⟨Nat.le_refl _, hm.2.1, ?_, hm.2.2.2⟩
      intro k _ hk1 hk2
      omega

theorem skipBlanks_nonblank_fixed (s : List UInt8) (i : Nat)
    (hi : i < s.length) (hnb : ¬ IsBlankByte (s[i]'hi)) :
    skipBlanks s i = i := by
  apply skipBlanks_complete s i i
  simp only [SkipBlanksSpec]
  have hnotge : ¬ (i ≥ s.length) := by omega
  simp only [hnotge, ↓reduceIte]
  refine ⟨Nat.le_refl _, by omega, ?_, ?_⟩
  · intro k _ h1 h2
    omega
  · intro _
    exact hnb

theorem skipBlanks_exact_characterization (s : List UInt8) (i : Int) :
    (i < 0 → skipBlanksSigned s i = i) ∧
    (0 ≤ i → SkipBlanksSpec s i.toNat (skipBlanksSigned s i).toNat ∧
      (skipBlanks s i.toNat = s.length ∨ i.toNat ≥ s.length ∨
        ∃ h : skipBlanks s i.toNat < s.length, ¬ IsBlankByte (s[skipBlanks s i.toNat]'h))) := by
  constructor
  · intro hlt
    simp [skipBlanksSigned, hlt]
  · intro hge
    have hnot : ¬ (i < 0) := by omega
    have hsbEq : (skipBlanksSigned s i).toNat = skipBlanks s i.toNat := by
      simp [skipBlanksSigned, hnot]
    rw [hsbEq]
    have hsound := skipBlanks_sound s i.toNat
    refine ⟨hsound, ?_⟩
    by_cases hlen : i.toNat ≥ s.length
    · exact Or.inr (Or.inl hlen)
    · have hjle : skipBlanks s i.toNat ≤ s.length := skipBlanks_le_len s i.toNat (by omega)
      by_cases heq : skipBlanks s i.toNat = s.length
      · exact Or.inl heq
      · have hlt : skipBlanks s i.toNat < s.length := by omega
        simp only [SkipBlanksSpec, hlen, ↓reduceIte] at hsound
        exact Or.inr (Or.inr ⟨hlt, hsound.2.2.2 hlt⟩)

theorem findArrayElementSigned_rejects_negative (s : List UInt8) (atPos : Int)
    (hlt : atPos < 0) :
    findArrayElementSigned s atPos = none := by
  simp [findArrayElementSigned, hlt]

-- ---- 4.3 Theorems for findArrayElement ----

private theorem scanQuotedEnd_sound_aux (rest : List UInt8) (offset relEnd : Nat)
    (h : scanQuotedEnd rest offset false = some relEnd) :
    ∃ hlt : relEnd - offset - 1 < rest.length,
      rest[relEnd - offset - 1]'hlt = bQuote ∧
      ValidQuotedBody (rest.take (relEnd - offset - 1)) := by
  match rest with
  | [] => simp [scanQuotedEnd] at h
  | [c] =>
    simp only [scanQuotedEnd, Bool.false_eq_true, ↓reduceIte] at h
    by_cases hc_bs : c == bBackslash
    · simp [hc_bs] at h
    · simp only [hc_bs, Bool.false_eq_true, ↓reduceIte] at h
      by_cases hc_q : c == bQuote
      · simp only [hc_q, ↓reduceIte] at h
        cases h
        refine ⟨by simp, ?_, ?_⟩
        · simpa using hc_q
        · simp [ValidQuotedBody.nil]
      · simp [hc_q] at h
  | c :: c1 :: cs1 =>
    simp only [scanQuotedEnd, Bool.false_eq_true, ↓reduceIte] at h
    by_cases hc_bs : c == bBackslash
    · simp only [hc_bs, ↓reduceIte] at h
      have hc_eq : c = bBackslash := by simpa using hc_bs
      subst hc_eq
      change scanQuotedEnd cs1 (offset + 1 + 1) false = some relEnd at h
      have hbounds := scanQuotedEnd_bounds cs1 (offset + 1 + 1) false relEnd h
      have ih := scanQuotedEnd_sound_aux cs1 (offset + 1 + 1) relEnd h
      obtain ⟨hlt, hq, hvalid⟩ := ih
      have hidx : relEnd - offset - 1 = (relEnd - (offset + 1 + 1) - 1) + 2 := by omega
      refine ⟨by simp only [List.length_cons]; omega, ?_, ?_⟩
      · simp only [hidx, List.getElem_cons_succ]; exact hq
      · rw [hidx]
        have htake : (bBackslash :: c1 :: cs1).take ((relEnd - (offset + 1 + 1) - 1) + 2) =
            bBackslash :: c1 :: (cs1.take (relEnd - (offset + 1 + 1) - 1)) := rfl
        simpa [htake] using ValidQuotedBody.esc c1 _ hvalid
    · simp only [hc_bs, Bool.false_eq_true, ↓reduceIte] at h
      by_cases hc_q : c == bQuote
      · simp only [hc_q, ↓reduceIte] at h
        cases h
        refine ⟨by simp, ?_, ?_⟩
        · simpa using hc_q
        · simp [ValidQuotedBody.nil]
      · simp only [hc_q, Bool.false_eq_true, ↓reduceIte] at h
        have hbounds := scanQuotedEnd_bounds (c1 :: cs1) (offset + 1) false relEnd h
        obtain ⟨hlt, hq, hvalid⟩ := scanQuotedEnd_sound_aux (c1 :: cs1) (offset + 1) relEnd h
        have hidx : relEnd - offset - 1 = (relEnd - (offset + 1) - 1) + 1 := by omega
        refine ⟨by simp only [List.length_cons] at hbounds ⊢; omega, ?_, ?_⟩
        · simpa [hidx] using hq
        · rw [hidx]
          have h1 : c ≠ bQuote := by simpa using hc_q
          have h2 : c ≠ bBackslash := by simpa using hc_bs
          simpa [List.take_succ_cons] using ValidQuotedBody.plain c _ h1 h2 hvalid
termination_by rest.length
decreasing_by all_goals (simp only [List.length_cons]; omega)

private theorem scanQuotedEnd_complete_aux (inner tail : List UInt8) (offset : Nat)
    (hv : ValidQuotedBody inner) :
    scanQuotedEnd (inner ++ bQuote :: tail) offset false =
      some (offset + inner.length + 1) := by
  induction hv generalizing offset with
  | nil =>
    have hneq : (bQuote == bBackslash) = false := rfl
    simp [scanQuotedEnd, hneq]
  | plain b bs hnq hnbs _ ih =>
    simp only [List.cons_append, scanQuotedEnd]
    have hnb : (b == bBackslash) = false := by simp [hnbs]
    have hnq' : (b == bQuote) = false := by simp [hnq]
    simp only [Bool.false_eq_true, ↓reduceIte, hnb, hnq']
    simpa [Nat.add_assoc, Nat.add_left_comm] using ih (offset + 1)
  | esc b bs _ ih =>
    simp only [List.cons_append, scanQuotedEnd, beq_self_eq_true, ↓reduceIte, Bool.false_eq_true]
    simpa [Nat.add_assoc, Nat.add_left_comm] using ih (offset + 2)

private theorem takeUnquotedLen_all_non_delim (l : List UInt8) (k : Nat)
    (hk : k < takeUnquotedLen l) :
    ∃ hkl : k < l.length, ¬ IsUnquotedDelim (l[k]'hkl) := by
  induction l generalizing k with
  | nil => simp [takeUnquotedLen] at hk
  | cons b bs ih =>
    simp only [takeUnquotedLen] at hk
    split at hk
    · omega
    · rename_i hnd
      cases k with
      | zero =>
        refine ⟨by simp, ?_⟩
        simpa [isUnquotedDelim_iff] using hnd
      | succ k' =>
        obtain ⟨hkl, hres⟩ := ih k' (by omega)
        exact ⟨by simp; omega, hres⟩

private theorem takeUnquotedLen_stop (l : List UInt8)
    (hl : takeUnquotedLen l < l.length) :
    IsUnquotedDelim (l[takeUnquotedLen l]'hl) := by
  induction l with
  | nil => simp at hl
  | cons b bs ih =>
    by_cases hd : isUnquotedDelim b = true
    · have ht : takeUnquotedLen (b :: bs) = 0 := by simp [takeUnquotedLen, hd]
      have hdb : IsUnquotedDelim b := (isUnquotedDelim_iff b).mp hd
      simpa [ht] using hdb
    · have hd' : isUnquotedDelim b = false := by
        cases h : isUnquotedDelim b <;> simp_all
      have ht : takeUnquotedLen (b :: bs) = 1 + takeUnquotedLen bs := by
        simp [takeUnquotedLen, hd']
      have hl' : takeUnquotedLen bs < bs.length := by
        simp only [List.length_cons, ht] at hl
        omega
      have hidx_eq : 1 + takeUnquotedLen bs = takeUnquotedLen bs + 1 := Nat.add_comm 1 _
      simp only [ht, hidx_eq, List.getElem_cons_succ]
      exact ih hl'

private theorem hasForbiddenUnquoted_false_iff (l : List UInt8) :
    hasForbiddenUnquoted l = false ↔ ∀ b ∈ l, ¬ IsForbiddenUnquoted b := by
  induction l with
  | nil => simp [hasForbiddenUnquoted]
  | cons b bs ih =>
    simp only [hasForbiddenUnquoted, Bool.or_eq_false_iff, List.mem_cons]
    constructor
    · rintro ⟨hb, hbs⟩ x (rfl | hx)
      · rw [← isForbiddenUnquoted_iff]; simp [hb]
      · exact (ih.mp hbs) x hx
    · intro h
      refine ⟨?_, ih.mpr (fun x hx => h x (Or.inr hx))⟩
      have hnb := h b (Or.inl rfl)
      rw [← isForbiddenUnquoted_iff] at hnb
      cases hf : isForbiddenUnquoted b
      · rfl
      · exact False.elim (hnb hf)

theorem findArrayElement_sound (s : List UInt8) (atPos : Nat) (elem : ArrayElement)
    (h : findArrayElement s atPos = some elem) :
    FindArrayElementSpec s atPos elem := by
  simp only [findArrayElement] at h
  split at h
  · rename_i hstart
    split at h
    · rename_i hq
      split at h
      · simp at h
      · rename_i hnotge
        match hm : scanQuotedEnd (s.drop (skipBlanks s atPos + 1)) 0 false with
        | none => simp [hm] at h
        | some relEnd =>
          simp [hm] at h
          cases h
          dsimp only [FindArrayElementSpec, IsQuotedElemSpec]
          refine ⟨skipBlanks_sound s atPos, hstart, Or.inl ⟨rfl, ?_⟩⟩
          obtain ⟨hlt, hclose, hvalid⟩ := scanQuotedEnd_sound_aux _ 0 relEnd hm
          have hrel := scanQuotedEnd_bounds _ 0 false relEnd hm
          simp only [List.length_drop] at hrel
          refine ⟨hstart, by omega, by omega, by simpa using hq, ?_, ?_⟩
          · have hidx : skipBlanks s atPos + 1 + (relEnd - 0 - 1) =
                skipBlanks s atPos + 1 + relEnd - 1 := by omega
            have heq := getElem_drop_add s (skipBlanks s atPos + 1) (relEnd - 0 - 1) (by omega)
            simp only [hidx] at heq
            rw [← heq]
            exact hclose
          · simp only [sliceBytes]
            have htake : skipBlanks s atPos + 1 + relEnd - 1 - (skipBlanks s atPos + 1) =
                relEnd - 0 - 1 := by omega
            rw [htake]
            exact hvalid
    · rename_i hnq
      split at h
      · simp at h
      · rename_i hnf
        cases h
        dsimp only [FindArrayElementSpec, IsUnquotedElemSpec]
        have hnf' : hasForbiddenUnquoted (sliceBytes s (skipBlanks s atPos)
            (skipBlanks s atPos + takeUnquotedLen (s.drop (skipBlanks s atPos)))) = false := by
          simpa using hnf
        rw [hasForbiddenUnquoted_false_iff] at hnf'
        refine ⟨skipBlanks_sound s atPos, hstart, Or.inr ⟨rfl, ?_⟩⟩
        have htu := takeUnquotedLen_le (s.drop (skipBlanks s atPos))
        simp only [List.length_drop] at htu
        refine ⟨by omega, by omega, ?_, ?_⟩
        · intro k hk h1 h2
          have hsub : k - skipBlanks s atPos < takeUnquotedLen (s.drop (skipBlanks s atPos)) := by
            omega
          obtain ⟨hkl, hnd⟩ := takeUnquotedLen_all_non_delim (s.drop (skipBlanks s atPos))
            (k - skipBlanks s atPos) hsub
          have hadd : skipBlanks s atPos + (k - skipBlanks s atPos) = k := by omega
          have heq := getElem_drop_add s (skipBlanks s atPos) (k - skipBlanks s atPos) (by omega)
          simp only [hadd] at heq
          refine ⟨?_, ?_⟩
          · rw [← heq]; exact hnd
          · apply hnf'
            rw [sliceBytes]
            have hlen_tk : k - skipBlanks s atPos <
                ((s.drop (skipBlanks s atPos)).take
                  (skipBlanks s atPos + takeUnquotedLen (s.drop (skipBlanks s atPos)) -
                    skipBlanks s atPos)).length := by
              rw [List.length_take, List.length_drop]
              omega
            have hmem := List.getElem_mem hlen_tk
            have hget_tk : ((s.drop (skipBlanks s atPos)).take
                (skipBlanks s atPos + takeUnquotedLen (s.drop (skipBlanks s atPos)) -
                  skipBlanks s atPos))[k - skipBlanks s atPos]'hlen_tk = s[k]'hk := by
              rw [List.getElem_take]
              exact heq
            rw [hget_tk] at hmem
            exact hmem
        · intro he
          have hlt : takeUnquotedLen (s.drop (skipBlanks s atPos)) <
              (s.drop (skipBlanks s atPos)).length := by
            simp [List.length_drop]; omega
          have hst := takeUnquotedLen_stop (s.drop (skipBlanks s atPos)) hlt
          have heq := getElem_drop_add s (skipBlanks s atPos)
            (takeUnquotedLen (s.drop (skipBlanks s atPos))) he
          rw [← heq]
          exact hst
  · simp at h

private theorem takeUnquotedLen_eq_of_spec (l : List UInt8) (n : Nat)
    (hn : n ≤ l.length)
    (hall : ∀ k (hk : k < l.length), k < n → ¬ IsUnquotedDelim (l[k]'hk))
    (hstop : ∀ (hlt : n < l.length), IsUnquotedDelim (l[n]'hlt)) :
    takeUnquotedLen l = n := by
  induction l generalizing n with
  | nil =>
    simp at hn
    subst hn
    simp [takeUnquotedLen]
  | cons b bs ih =>
    cases n with
    | zero =>
      simp only [takeUnquotedLen]
      have hd := hstop (by simp)
      simp only [List.getElem_cons_zero] at hd
      have hd' : isUnquotedDelim b = true := (isUnquotedDelim_iff b).mpr hd
      simp [hd']
    | succ n' =>
      simp only [takeUnquotedLen]
      have hnd := hall 0 (by simp) (by omega)
      simp only [List.getElem_cons_zero] at hnd
      have hnd' : isUnquotedDelim b = false := by
        cases h : isUnquotedDelim b
        · rfl
        · exact False.elim (hnd ((isUnquotedDelim_iff b).mp h))
      simp only [hnd', Bool.false_eq_true, ↓reduceIte]
      have ih' := ih n' (by simp at hn; omega)
        (fun k hk hkn => hall (k + 1) (by simp; omega) (by omega))
        (fun hlt => hstop (by simp; omega))
      omega

theorem findArrayElement_complete (s : List UInt8) (atPos : Nat) (elem : ArrayElement)
    (hspec : FindArrayElementSpec s atPos elem) :
    findArrayElement s atPos = some elem := by
  cases elem with
  | mk eStart eEnd eQuoted =>
  dsimp only [FindArrayElementSpec, IsQuotedElemSpec, IsUnquotedElemSpec] at hspec
  obtain ⟨hsb, hstart, hcases⟩ := hspec
  have hsb_eq : skipBlanks s atPos = eStart := skipBlanks_complete s atPos eStart hsb
  unfold findArrayElement
  simp only [hsb_eq]
  rw [dite_eq_left hstart]
  rcases hcases with ⟨hq, hqs⟩ | ⟨hnq, huqs⟩
  · subst hq
    obtain ⟨_, h2, h3, hs_q, he_q, hvalid⟩ := hqs
    have hqb : (s[eStart] == bQuote) = true := by simp [hs_q]
    simp only [hqb, ↓reduceIte]
    have hnotge : ¬ (eStart + 1 ≥ s.length) := by omega
    simp only [hnotge, ↓reduceIte]
    have hsplit : s.drop (eStart + 1) =
        sliceBytes s (eStart + 1) (eEnd - 1) ++
          bQuote :: s.drop eEnd := by
      have hdrop_split := List.take_append_drop (eEnd - 1 - (eStart + 1)) (s.drop (eStart + 1))
      rw [← hdrop_split]
      congr 1
      have hrest_idx : eStart + 1 + (eEnd - 1 - (eStart + 1)) = eEnd - 1 := by omega
      have hdrop_drop : (s.drop (eStart + 1)).drop (eEnd - 1 - (eStart + 1)) =
          s.drop (eEnd - 1) := by
        rw [List.drop_drop, hrest_idx]
      rw [hdrop_drop]
      have hlt_e : eEnd - 1 < s.length := by omega
      have hcons := List.getElem_cons_drop (as := s) (i := eEnd - 1) hlt_e
      have he_eq : eEnd - 1 + 1 = eEnd := by omega
      rw [he_eq, he_q] at hcons
      exact hcons.symm
    have hlen_sl : (sliceBytes s (eStart + 1) (eEnd - 1)).length = eEnd - 1 - (eStart + 1) := by
      simp only [sliceBytes, List.length_take, List.length_drop]
      omega
    rw [hsplit]
    have hscan := scanQuotedEnd_complete_aux _ (s.drop eEnd) 0 hvalid
    rw [hscan, hlen_sl]
    dsimp only
    congr 2
    omega
  · subst hnq
    obtain ⟨hle, hlen, hall, hstop⟩ := huqs
    have hnotq : s[eStart] ≠ bQuote := by
      intro hq_eq
      by_cases hlt : eStart < eEnd
      · have hforb := (hall eStart hstart (Nat.le_refl _) hlt).2
        apply hforb
        left; exact hq_eq
      · have heq : eEnd = eStart := by omega
        have hdl : eStart < s.length := hstart
        rw [heq] at hstop
        have hdel := hstop hdl
        rw [hq_eq] at hdel
        rcases hdel with h | h | h <;> simp [bQuote, bComma, bSpace, bTab] at h
    have hqb : (s[eStart] == bQuote) = false := by simp [hnotq]
    simp only [hqb, Bool.false_eq_true, ↓reduceIte]
    have htu : takeUnquotedLen (s.drop eStart) = eEnd - eStart := by
      apply takeUnquotedLen_eq_of_spec
      · simp [List.length_drop]; omega
      · intro k hk hkn
        have hk' : eStart + k < s.length := by simp [List.length_drop] at hk; omega
        have h := (hall (eStart + k) hk' (by omega) (by omega)).1
        simpa [List.getElem_drop] using h
      · intro hlt
        have hlt' : eEnd < s.length := by simp [List.length_drop] at hlt; omega
        have h := hstop hlt'
        have heq_idx : eStart + (eEnd - eStart) = eEnd := by omega
        simpa [List.getElem_drop, heq_idx] using h
    have hnf : hasForbiddenUnquoted (sliceBytes s eStart (eStart + takeUnquotedLen (s.drop eStart))) = false := by
      rw [htu, hasForbiddenUnquoted_false_iff]
      intro b hb
      simp only [sliceBytes] at hb
      obtain ⟨k, hk, hbk⟩ := List.mem_iff_getElem.mp hb
      have hk_len : k < eEnd - eStart := by
        simp only [List.length_take, List.length_drop] at hk; omega
      have hk' : eStart + k < s.length := by omega
      have hidx_sub : eStart + (eEnd - eStart) - eStart = eEnd - eStart := by omega
      have hget : ((s.drop eStart).take (eStart + (eEnd - eStart) - eStart))[k]'hk =
          s[eStart + k]'hk' := by
        simp [hidx_sub, List.getElem_take, List.getElem_drop]
      rw [← hbk, hget]
      exact (hall (eStart + k) hk' (by omega) (by omega)).2
    rw [hnf]
    simp only [Bool.false_eq_true, ↓reduceIte, htu]
    congr 2
    omega

theorem findArrayElement_spec_unique (s : List UInt8) (atPos : Nat)
    (e1 e2 : ArrayElement)
    (h1 : FindArrayElementSpec s atPos e1)
    (h2 : FindArrayElementSpec s atPos e2) :
    e1 = e2 := by
  have he1 := findArrayElement_complete s atPos e1 h1
  have he2 := findArrayElement_complete s atPos e2 h2
  rw [he1] at he2
  injection he2

theorem findArrayElement_rejects_unterminated_quote (s : List UInt8) (atPos : Nat)
    (hstart : skipBlanks s atPos < s.length)
    (hq : s[skipBlanks s atPos]'hstart = bQuote)
    (hnoclose : ¬ ∃ endPos, IsQuotedElemSpec s (skipBlanks s atPos) endPos) :
    findArrayElement s atPos = none := by
  cases h : findArrayElement s atPos with
  | none => rfl
  | some elem =>
    exfalso
    have hspec := findArrayElement_sound s atPos elem h
    obtain ⟨hsb, _, hcases⟩ := hspec
    have hsb_eq := skipBlanks_complete s atPos elem.start hsb
    rcases hcases with ⟨_, hqs⟩ | ⟨_, huqs⟩
    · rw [← hsb_eq] at hqs
      exact hnoclose ⟨elem.endPos, hqs⟩
    · obtain ⟨hle, _, hall, hstop⟩ := huqs
      by_cases hlt : elem.start < elem.endPos
      · have hforb := (hall elem.start (by omega) (Nat.le_refl _) hlt).2
        apply hforb
        left
        have hq' : s[elem.start]'(by omega) = bQuote := by simp only [← hsb_eq]; exact hq
        exact hq'
      · have heq : elem.endPos = elem.start := by omega
        have hdel : IsUnquotedDelim (s[elem.start]'(by omega)) := by
          have := hstop (by omega)
          simpa [heq] using this
        have hq' : s[elem.start]'(by omega) = bQuote := by simp only [← hsb_eq]; exact hq
        rw [hq'] at hdel
        rcases hdel with hd | hd | hd <;> simp [bQuote, bComma, bSpace, bTab] at hd

theorem findArrayElement_rejects_forbidden_unquoted (s : List UInt8) (atPos k : Nat)
    (hstart : skipBlanks s atPos < s.length)
    (hnq : s[skipBlanks s atPos]'hstart ≠ bQuote)
    (hk : k < s.length) (hge : skipBlanks s atPos ≤ k)
    (hnodelim : ∀ j (hj : j < s.length), skipBlanks s atPos ≤ j → j < k →
      ¬ IsUnquotedDelim (s[j]'hj))
    (hforb : IsForbiddenUnquoted (s[k]'hk)) :
    findArrayElement s atPos = none := by
  cases h : findArrayElement s atPos with
  | none => rfl
  | some elem =>
    exfalso
    have hspec := findArrayElement_sound s atPos elem h
    obtain ⟨hsb, _, hcases⟩ := hspec
    have hsb_eq := skipBlanks_complete s atPos elem.start hsb
    rcases hcases with ⟨_, hqs⟩ | ⟨_, huqs⟩
    · obtain ⟨_, _, _, hs_q, _, _⟩ := hqs
      have hs_q' : s[skipBlanks s atPos]'hstart = bQuote := by simp only [hsb_eq]; exact hs_q
      exact hnq hs_q'
    · obtain ⟨_, _, hall, hstop⟩ := huqs
      by_cases hkend : k < elem.endPos
      · exact (hall k hk (by omega) hkend).2 hforb
      · by_cases heq : elem.endPos = k
        · have hdel : IsUnquotedDelim (s[k]'hk) := by
            have hst := hstop (by omega)
            have hget_eq : s[elem.endPos]'(by omega) = s[k]'hk := by
              simp only [heq]
            rw [← hget_eq]
            exact hst
          rcases hdel with hd | hd | hd <;> rcases hforb with hf | hf | hf | hf <;>
            (rw [hd] at hf; exact absurd hf (by decide))
        · have hlt : elem.endPos < k := by omega
          have hdel := hstop (by omega)
          exact hnodelim elem.endPos (by omega) (by omega) hlt hdel

-- ---- 4.4 Theorems for unescapeElement & unescapeLen ----

theorem unescapeLen_eq_length (text : List UInt8) :
    unescapeLen text = (unescapeElement text).length := by
  match text with
  | [] => simp [unescapeLen, unescapeElement]
  | b :: bs =>
    unfold unescapeLen unescapeElement
    simp only []
    split
    · simp only [List.length_cons]
      have ih := unescapeLen_eq_length bs
      omega
    · match bs with
      | [] => simp
      | c :: cs =>
        simp only []
        match ctrlUnescapeByte c with
        | some u =>
          simp only [List.length_cons]
          have ih := unescapeLen_eq_length cs
          omega
        | none =>
          simp only []
          split
          · match cs with
            | [] => simp
            | [c1] =>
              simp only []
              split
              · simp [unescapeElement]
              · simp only [List.length_cons]
                have ih := unescapeLen_eq_length [c1]
                omega
            | c1 :: c2 :: cs' =>
              simp only []
              split
              · simp only [List.length_cons]
                have ih := unescapeLen_eq_length cs'
                omega
              · split
                · simp only [List.length_cons]
                  have ih := unescapeLen_eq_length (c2 :: cs')
                  omega
                · simp only [List.length_cons]
                  have ih := unescapeLen_eq_length (c1 :: c2 :: cs')
                  omega
          · simp only [List.length_cons]
            have ih := unescapeLen_eq_length cs
            omega
termination_by text.length

theorem unescapeElement_length_le (text : List UInt8) :
    (unescapeElement text).length ≤ text.length := by
  match text with
  | [] => simp [unescapeElement]
  | b :: bs =>
    unfold unescapeElement
    simp only []
    split
    · have ih := unescapeElement_length_le bs
      simp only [List.length_cons]
      omega
    · match bs with
      | [] => simp [List.length_cons]
      | c :: cs =>
        simp only []
        match ctrlUnescapeByte c with
        | some u =>
          have ih := unescapeElement_length_le cs
          simp only [List.length_cons]
          omega
        | none =>
          simp only []
          split
          · match cs with
            | [] => simp [List.length_cons]
            | [c1] =>
              simp only []
              split
              · simp [unescapeElement, List.length_cons]
              · have ih := unescapeElement_length_le [c1]
                simp only [List.length_cons] at ih ⊢
                omega
            | c1 :: c2 :: cs' =>
              simp only []
              split
              · have ih := unescapeElement_length_le cs'
                simp only [List.length_cons]
                omega
              · split
                · have ih := unescapeElement_length_le (c2 :: cs')
                  simp only [List.length_cons] at ih ⊢
                  omega
                · have ih := unescapeElement_length_le (c1 :: c2 :: cs')
                  simp only [List.length_cons] at ih ⊢
                  omega
          · have ih := unescapeElement_length_le cs
            simp only [List.length_cons]
            omega
termination_by text.length

theorem unescapeElement_sound (text : List UInt8) :
    UnescapeSpec text (unescapeElement text) := by
  match text with
  | [] =>
    simp only [unescapeElement]
    exact UnescapeSpec.nil
  | b :: bs =>
    unfold unescapeElement
    simp only []
    split
    · rename_i hnb
      have hnb' : b ≠ bBackslash := by simpa using hnb
      exact UnescapeSpec.plain b bs (unescapeElement bs) hnb' (unescapeElement_sound bs)
    · rename_i hnb
      have hb : b = bBackslash := by simpa using hnb
      subst hb
      match bs with
      | [] =>
        exact UnescapeSpec.trailingSlash
      | c :: cs =>
        simp only []
        match hctrl : ctrlUnescapeByte c with
        | some u =>
          exact UnescapeSpec.ctrl c u cs (unescapeElement cs) hctrl (unescapeElement_sound cs)
        | none =>
          simp only []
          split
          · rename_i ho0
            match cs with
            | [] =>
              exact UnescapeSpec.oct1 c [] [] ho0 (fun _ _ h => by cases h) UnescapeSpec.nil
            | [c1] =>
              simp only []
              split
              · rename_i ho1
                have heq_u : UInt8.ofNat ((octDigitVal c * 8 + octDigitVal c1) % 256) :: unescapeElement [] =
                    [UInt8.ofNat ((octDigitVal c * 8 + octDigitVal c1) % 256)] := by
                  simp [unescapeElement]
                rw [heq_u]
                exact UnescapeSpec.oct2 c c1 [] [] ho0 ho1 (fun _ _ h => by cases h) UnescapeSpec.nil
              · rename_i hno1
                have hno1' : isOdigitByte c1 = false := by simpa using hno1
                exact UnescapeSpec.oct1 c [c1] (unescapeElement [c1]) ho0
                  (fun d xs h => by cases h; exact hno1') (unescapeElement_sound [c1])
            | c1 :: c2 :: cs' =>
              simp only []
              split
              · rename_i ho12
                have ho1 : isOdigitByte c1 = true := (Bool.and_eq_true _ _).mp ho12 |>.1
                have ho2 : isOdigitByte c2 = true := (Bool.and_eq_true _ _).mp ho12 |>.2
                exact UnescapeSpec.oct3 c c1 c2 cs' (unescapeElement cs') ho0 ho1 ho2
                  (unescapeElement_sound cs')
              · rename_i hnot12
                split
                · rename_i ho1
                  have hno2 : isOdigitByte c2 = false := by
                    cases h2 : isOdigitByte c2
                    · rfl
                    · simp [ho1, h2] at hnot12
                  exact UnescapeSpec.oct2 c c1 (c2 :: cs') (unescapeElement (c2 :: cs')) ho0 ho1
                    (fun d xs h => by cases h; exact hno2) (unescapeElement_sound (c2 :: cs'))
                · rename_i hno1
                  have hno1' : isOdigitByte c1 = false := by simpa using hno1
                  exact UnescapeSpec.oct1 c (c1 :: c2 :: cs') (unescapeElement (c1 :: c2 :: cs')) ho0
                    (fun d xs h => by cases h; exact hno1') (unescapeElement_sound (c1 :: c2 :: cs'))
          · rename_i hnoc
            have hnoc' : isOdigitByte c = false := by simpa using hnoc
            exact UnescapeSpec.other c cs (unescapeElement cs) hctrl hnoc' (unescapeElement_sound cs)
termination_by text.length

private theorem ctrlUnescapeByte_of_isOdigit (c : UInt8) (h : isOdigitByte c = true) :
    ctrlUnescapeByte c = none := by
  have hc_le : c.toNat ≤ 55 := (Bool.and_eq_true _ _ |>.mp h |>.2 |> decide_eq_true_eq.mp)
  have h1 : c ≠ 98 := fun heq => by rw [heq] at hc_le; exact absurd hc_le (by decide)
  have h2 : c ≠ 102 := fun heq => by rw [heq] at hc_le; exact absurd hc_le (by decide)
  have h3 : c ≠ 110 := fun heq => by rw [heq] at hc_le; exact absurd hc_le (by decide)
  have h4 : c ≠ 114 := fun heq => by rw [heq] at hc_le; exact absurd hc_le (by decide)
  have h5 : c ≠ 116 := fun heq => by rw [heq] at hc_le; exact absurd hc_le (by decide)
  simp [ctrlUnescapeByte, h1, h2, h3, h4, h5]

theorem unescapeElement_complete (text out : List UInt8)
    (h : UnescapeSpec text out) :
    unescapeElement text = out := by
  induction h with
  | nil => simp [unescapeElement]
  | plain b bs out hnb _ ih =>
    have hnb' : (b != bBackslash) = true := by simp [hnb]
    unfold unescapeElement
    simp [hnb', ih]
  | trailingSlash =>
    simp [unescapeElement]
  | ctrl c u bs out hctrl _ ih =>
    unfold unescapeElement
    simp [hctrl, ih]
  | oct1 c rest out ho0 hnext _ ih =>
    have hnc := ctrlUnescapeByte_of_isOdigit c ho0
    unfold unescapeElement
    cases rest with
    | nil =>
      have hbb : (bBackslash != bBackslash) = false := rfl
      simp only [hbb, Bool.false_eq_true, ↓reduceIte, hnc, ho0]
      simp only [unescapeElement] at ih
      exact congrArg (List.cons _) ih
    | cons c1 xs =>
      have hno1 := hnext c1 xs rfl
      cases xs with
      | nil => simp [hnc, ho0, hno1, ih]
      | cons c2 xs' => simp [hnc, ho0, hno1, ih]
  | oct2 c c1 rest out ho0 ho1 hnext _ ih =>
    have hnc := ctrlUnescapeByte_of_isOdigit c ho0
    have hbb : (bBackslash != bBackslash) = false := rfl
    unfold unescapeElement
    cases rest with
    | nil =>
      simp only [unescapeElement, hbb, Bool.false_eq_true, ↓reduceIte, hnc, ho0, ho1]
      simp only [unescapeElement] at ih
      exact congrArg (List.cons _) ih
    | cons c2 xs =>
      have hno2 := hnext c2 xs rfl
      simp [hnc, ho0, ho1, hno2, ih]
  | oct3 c c1 c2 rest out ho0 ho1 ho2 _ ih =>
    have hnc := ctrlUnescapeByte_of_isOdigit c ho0
    unfold unescapeElement
    simp [hnc, ho0, ho1, ho2, ih]
  | other c bs out hctrl hno _ ih =>
    unfold unescapeElement
    simp [hctrl, hno, ih]

def escapeByteForArray (b : UInt8) : List UInt8 :=
  if b == bBackslash then [bBackslash, bBackslash]
  else if b == bQuote then [bBackslash, bQuote]
  else if b == 8 then [bBackslash, 98]
  else if b == 12 then [bBackslash, 102]
  else if b == 10 then [bBackslash, 110]
  else if b == 13 then [bBackslash, 114]
  else if b == 9 then [bBackslash, 116]
  else [b]

def escapeForArray : List UInt8 → List UInt8
  | [] => []
  | b :: bs => escapeByteForArray b ++ escapeForArray bs

theorem escapeForArray_validQuotedBody (bs : List UInt8) :
    ValidQuotedBody (escapeForArray bs) := by
  induction bs with
  | nil => exact ValidQuotedBody.nil
  | cons b rest ih =>
    simp only [escapeForArray, escapeByteForArray]
    by_cases h1 : b == bBackslash
    · simp [h1]; exact ValidQuotedBody.esc bBackslash _ ih
    · by_cases h2 : b == bQuote
      · simp [h1, h2]; exact ValidQuotedBody.esc bQuote _ ih
      · by_cases h3 : b == 8
        · simp [h1, h2, h3]; exact ValidQuotedBody.esc 98 _ ih
        · by_cases h4 : b == 12
          · simp [h1, h2, h3, h4]; exact ValidQuotedBody.esc 102 _ ih
          · by_cases h5 : b == 10
            · simp [h1, h2, h3, h4, h5]; exact ValidQuotedBody.esc 110 _ ih
            · by_cases h6 : b == 13
              · simp [h1, h2, h3, h4, h5, h6]; exact ValidQuotedBody.esc 114 _ ih
              · by_cases h7 : b == 9
                · simp [h1, h2, h3, h4, h5, h6, h7]; exact ValidQuotedBody.esc 116 _ ih
                · simp [h1, h2, h3, h4, h5, h6, h7]
                  have hnb : b ≠ bBackslash := fun heq => h1 (by simp [heq])
                  have hnq : b ≠ bQuote := fun heq => h2 (by simp [heq])
                  exact ValidQuotedBody.plain b _ hnq hnb ih

theorem unescapeElement_roundtrip (bs : List UInt8) :
    unescapeElement (escapeForArray bs) = bs := by
  induction bs with
  | nil => simp [escapeForArray, unescapeElement]
  | cons b rest ih =>
    simp only [escapeForArray, escapeByteForArray]
    by_cases h1 : b == bBackslash
    · have heq : b = bBackslash := by simpa using h1
      subst heq
      simp only [h1, ↓reduceIte, List.cons_append, List.nil_append]
      unfold unescapeElement
      have hctrl : ctrlUnescapeByte bBackslash = none := by rfl
      have hnod : isOdigitByte bBackslash = false := by rfl
      simp [hctrl, hnod, ih]
    · by_cases h2 : b == bQuote
      · have heq : b = bQuote := by simpa using h2
        subst heq
        simp only [h1, h2, Bool.false_eq_true, ↓reduceIte, List.cons_append, List.nil_append]
        unfold unescapeElement
        have hctrl : ctrlUnescapeByte bQuote = none := by rfl
        have hnod : isOdigitByte bQuote = false := by rfl
        simp [hctrl, hnod, ih]
      · by_cases h3 : b == 8
        · have heq : b = 8 := by simpa using h3
          subst heq
          simp only [h1, h2, h3, Bool.false_eq_true, ↓reduceIte, List.cons_append, List.nil_append]
          unfold unescapeElement
          have hctrl : ctrlUnescapeByte 98 = some 8 := by rfl
          simp [hctrl, ih]
        · by_cases h4 : b == 12
          · have heq : b = 12 := by simpa using h4
            subst heq
            simp only [h1, h2, h3, h4, Bool.false_eq_true, ↓reduceIte, List.cons_append, List.nil_append]
            unfold unescapeElement
            have hctrl : ctrlUnescapeByte 102 = some 12 := by rfl
            simp [hctrl, ih]
          · by_cases h5 : b == 10
            · have heq : b = 10 := by simpa using h5
              subst heq
              simp only [h1, h2, h3, h4, h5, Bool.false_eq_true, ↓reduceIte, List.cons_append, List.nil_append]
              unfold unescapeElement
              have hctrl : ctrlUnescapeByte 110 = some 10 := by rfl
              simp [hctrl, ih]
            · by_cases h6 : b == 13
              · have heq : b = 13 := by simpa using h6
                subst heq
                simp only [h1, h2, h3, h4, h5, h6, Bool.false_eq_true, ↓reduceIte, List.cons_append, List.nil_append]
                unfold unescapeElement
                have hctrl : ctrlUnescapeByte 114 = some 13 := by rfl
                simp [hctrl, ih]
              · by_cases h7 : b == 9
                · have heq : b = 9 := by simpa using h7
                  subst heq
                  simp only [h1, h2, h3, h4, h5, h6, h7, Bool.false_eq_true, ↓reduceIte, List.cons_append, List.nil_append]
                  unfold unescapeElement
                  have hctrl : ctrlUnescapeByte 116 = some 9 := by rfl
                  simp [hctrl, ih]
                · simp only [h1, h2, h3, h4, h5, h6, h7, Bool.false_eq_true, ↓reduceIte, List.singleton_append]
                  have hnb : (b != bBackslash) = true := by
                    have : b ≠ bBackslash := fun heq => h1 (by simp [heq])
                    simp [this]
                  unfold unescapeElement
                  simp [hnb, ih]

theorem unescapeElement_no_backslash_id (text : List UInt8)
    (h : ∀ b ∈ text, b ≠ bBackslash) :
    unescapeElement text = text := by
  induction text with
  | nil => simp [unescapeElement]
  | cons b bs ih =>
    have hb : b ≠ bBackslash := h b (by simp)
    have hnb : (b != bBackslash) = true := by simp [hb]
    unfold unescapeElement
    simp [hnb, ih (fun x hx => h x (by simp [hx]))]

-- ---- 4.5 Theorems for parseLong & isDecimalInteger ----

private theorem allDigits_iff (bs : List UInt8) :
    allDigits bs = true ↔ AllDigitBytes bs := by
  induction bs with
  | nil => simp [allDigits, AllDigitBytes]
  | cons b rest ih =>
    simp only [allDigits, AllDigitBytes, Bool.and_eq_true, List.mem_cons]
    constructor
    · rintro ⟨hb, hrest⟩ x (rfl | hx)
      · simpa [isDigitByte] using hb
      · exact (ih.mp hrest) x hx
    · intro h
      refine ⟨?_, ih.mpr (fun x hx => h x (Or.inr hx))⟩
      have hb := h b (Or.inl rfl)
      simpa [isDigitByte] using hb

private theorem parseDigitsNat_eq (bs : List UInt8) (acc : Nat) :
    parseDigitsNat bs acc = acc * 10 ^ bs.length + DigitsNatVal bs := by
  induction bs generalizing acc with
  | nil => simp [parseDigitsNat, DigitsNatVal]
  | cons b rest ih =>
    simp only [parseDigitsNat, DigitsNatVal, List.length_cons]
    rw [ih]
    have hpow : 10 ^ (rest.length + 1) = 10 * 10 ^ rest.length := by
      rw [Nat.pow_succ, Nat.mul_comm]
    rw [hpow, Nat.add_mul, Nat.mul_assoc]
    omega

private theorem ite_some_none_eq {α : Type} (c : Bool) (x v : α)
    (h : (if c = true then some x else none) = some v) : c = true ∧ x = v := by
  cases c <;> simp at h ⊢
  exact h

theorem parseLong_sound (text : List UInt8) (v : Int)
    (h : parseLong text = some v) :
    ParseLongSpec text v := by
  simp only [parseLong] at h
  cases hdec : isDecimalInteger text with
  | false => simp [hdec] at h
  | true =>
    simp only [hdec, Bool.not_true, Bool.false_eq_true, ↓reduceIte] at h
    cases text with
    | nil => simp [isDecimalInteger] at hdec
    | cons b bs =>
      dsimp only at h
      obtain ⟨hrange, hval⟩ := ite_some_none_eq _ _ _ h
      simp only [Bool.and_eq_true, decide_eq_true_eq] at hrange
      obtain ⟨hr1, hr2⟩ := hrange
      simp only [isDecimalInteger] at hdec
      by_cases hsign : (b == bMinus || b == bPlus) = true
      · simp only [hsign, ↓reduceIte] at hdec
        obtain ⟨hne, had⟩ := (Bool.and_eq_true _ _).mp hdec
        have hne' : bs ≠ [] := by simpa using hne
        have had' : AllDigitBytes bs := (allDigits_iff bs).mp had
        have hsign' : b = bMinus ∨ b = bPlus := by simpa using hsign
        rcases hsign' with rfl | rfl
        · have hbm : (bMinus == bMinus) = true := rfl
          simp only [hbm, ↓reduceIte] at hr1 hr2 hval
          have hp := parseDigitsNat_eq bs 0
          simp only [Nat.zero_mul, Nat.zero_add] at hp
          exact ParseLongSpec.minus bs v hne' had' (by rw [← hval, hp])
            ⟨by rw [← hval]; exact hr1, by rw [← hval]; exact hr2⟩
        · have hbm : (bPlus == bMinus) = false := rfl
          have hbp : (bPlus == bPlus) = true := rfl
          simp only [hbm, Bool.false_eq_true, ↓reduceIte] at hr1 hr2 hval
          simp only [hbp, ↓reduceIte] at hr1 hr2 hval
          have hp := parseDigitsNat_eq bs 0
          simp only [Nat.zero_mul, Nat.zero_add] at hp
          exact ParseLongSpec.plus bs v hne' had' (by rw [← hval, hp])
            ⟨by rw [← hval]; exact hr1, by rw [← hval]; exact hr2⟩
      · have hsignf : (b == bMinus || b == bPlus) = false := by
          cases hh : (b == bMinus || b == bPlus) <;> simp_all
        simp only [hsignf, Bool.false_eq_true, ↓reduceIte] at hdec
        obtain ⟨hd, had⟩ := (Bool.and_eq_true _ _).mp hdec
        have hd' : 48 ≤ b.toNat ∧ b.toNat ≤ 57 := by simpa [isDigitByte] using hd
        have had' : AllDigitBytes bs := (allDigits_iff bs).mp had
        have hbm : (b == bMinus) = false := by
          cases hbm' : b == bMinus
          · rfl
          · simp [hbm'] at hsignf
        have hbp : (b == bPlus) = false := by
          cases hbp' : b == bPlus
          · rfl
          · simp [hbp'] at hsignf
        simp only [hbm, hbp, Bool.false_eq_true, ↓reduceIte] at hr1 hr2 hval
        have hp := parseDigitsNat_eq (b :: bs) 0
        simp only [Nat.zero_mul, Nat.zero_add] at hp
        exact ParseLongSpec.unsigned b bs v hd' had' (by rw [← hval, hp])
          ⟨by rw [← hval]; exact hr1, by rw [← hval]; exact hr2⟩

theorem parseLong_complete (text : List UInt8) (v : Int)
    (hspec : ParseLongSpec text v) :
    parseLong text = some v := by
  cases hspec with
  | unsigned d ds v hd had hv hrange =>
    have hnd : (d == bMinus) = false := by
      cases h : d == bMinus
      · rfl
      · have : d = bMinus := by simpa using h
        subst this; simp [bMinus] at hd
    have hnp : (d == bPlus) = false := by
      cases h : d == bPlus
      · rfl
      · have : d = bPlus := by simpa using h
        subst this; simp [bPlus] at hd
    have hd' : isDigitByte d = true := by simp [isDigitByte, hd]
    have had' : allDigits ds = true := (allDigits_iff ds).mpr had
    have hdec : isDecimalInteger (d :: ds) = true := by
      simp [isDecimalInteger, hnd, hnp, hd', had']
    have hp := parseDigitsNat_eq (d :: ds) 0
    simp only [Nat.zero_mul, Nat.zero_add] at hp
    simp only [parseLong, hdec, Bool.not_true, Bool.false_eq_true, ↓reduceIte,
      hnd, hnp, hp, ← hv]
    have hr : (INT64_MIN ≤ v && v ≤ INT64_MAX) = true := by
      simp [hrange.1, hrange.2]
    simp [hr]
  | plus ds v hne had hv hrange =>
    have hne' : (!ds.isEmpty) = true := by
      cases ds with
      | nil => exact False.elim (hne rfl)
      | cons _ _ => rfl
    have had' : allDigits ds = true := (allDigits_iff ds).mpr had
    have hdec : isDecimalInteger (bPlus :: ds) = true := by
      simp [isDecimalInteger, bPlus, bMinus, hne', had']
    have hp := parseDigitsNat_eq ds 0
    simp only [Nat.zero_mul, Nat.zero_add] at hp
    have hbm : (bPlus == bMinus) = false := rfl
    have hbp : (bPlus == bPlus) = true := rfl
    simp only [parseLong, hdec, Bool.not_true, Bool.false_eq_true, ↓reduceIte,
      hbm, hbp, hp, ← hv]
    have hr : (INT64_MIN ≤ v && v ≤ INT64_MAX) = true := by
      simp [hrange.1, hrange.2]
    simp [hr]
  | minus ds v hne had hv hrange =>
    have hne' : (!ds.isEmpty) = true := by
      cases ds with
      | nil => exact False.elim (hne rfl)
      | cons _ _ => rfl
    have had' : allDigits ds = true := (allDigits_iff ds).mpr had
    have hdec : isDecimalInteger (bMinus :: ds) = true := by
      simp [isDecimalInteger, bPlus, bMinus, hne', had']
    have hp := parseDigitsNat_eq ds 0
    simp only [Nat.zero_mul, Nat.zero_add] at hp
    have hbm : (bMinus == bMinus) = true := rfl
    simp only [parseLong, hdec, Bool.not_true, Bool.false_eq_true, ↓reduceIte,
      hbm, hp, ← hv]
    have hr : (INT64_MIN ≤ v && v ≤ INT64_MAX) = true := by
      simp [hrange.1, hrange.2]
    simp [hr]

theorem parseLong_rejects_leading_blank (b : UInt8) (bs : List UInt8)
    (hb : IsBlankByte b) :
    parseLong (b :: bs) = none := by
  have hdec : isDecimalInteger (b :: bs) = false := by
    rcases hb with rfl | rfl <;> simp [isDecimalInteger, isDigitByte, bSpace, bTab, bMinus, bPlus]
  simp [parseLong, hdec]

theorem parseLong_rejects_non_digit_char (text : List UInt8) (c : UInt8)
    (hc : c ∈ text) (hnd : ¬ (48 ≤ c.toNat ∧ c.toNat ≤ 57))
    (hnsign : c ≠ bMinus ∧ c ≠ bPlus) :
    parseLong text = none := by
  cases h : parseLong text with
  | none => rfl
  | some v =>
    exfalso
    have hspec := parseLong_sound text v h
    cases hspec with
    | unsigned d ds _ hd had _ _ =>
      simp only [List.mem_cons] at hc
      rcases hc with rfl | hc'
      · exact hnd hd
      · exact hnd (had c hc')
    | plus ds _ _ had _ _ =>
      simp only [List.mem_cons] at hc
      rcases hc with rfl | hc'
      · exact hnsign.2 rfl
      · exact hnd (had c hc')
    | minus ds _ _ had _ _ =>
      simp only [List.mem_cons] at hc
      rcases hc with rfl | hc'
      · exact hnsign.1 rfl
      · exact hnd (had c hc')

-- ---- 4.6 Theorems for parseArrayBody, BodyTokens, and strict vs lenient ----

private theorem digitsNatVal_lt_pow10 (bs : List UInt8) (had : AllDigitBytes bs) :
    DigitsNatVal bs < 10 ^ bs.length := by
  induction bs with
  | nil => simp [DigitsNatVal]
  | cons b rest ih =>
    simp only [DigitsNatVal, List.length_cons]
    have hb := had b (by simp)
    have ih' := ih (fun x hx => had x (by simp [hx]))
    have hpow : 10 ^ (rest.length + 1) = 10 * 10 ^ rest.length := by
      rw [Nat.pow_succ, Nat.mul_comm]
    rw [hpow]
    have hdig : b.toNat - 48 ≤ 9 := by omega
    calc (b.toNat - 48) * 10 ^ rest.length + DigitsNatVal rest
        < (b.toNat - 48) * 10 ^ rest.length + 10 ^ rest.length := by omega
      _ = (b.toNat - 48 + 1) * 10 ^ rest.length := by
          rw [Nat.add_mul, Nat.one_mul]
      _ ≤ 10 * 10 ^ rest.length := Nat.mul_le_mul_right _ (by omega)

private theorem nat_mul_add_lt {a b M r1 r2 : Nat}
    (hab : a < b) (hr1 : r1 < M) :
    a * M + r1 < b * M + r2 := by
  have h1 : a * M + r1 < a * M + M := by omega
  have h2 : a * M + M = (a + 1) * M := by rw [Nat.add_mul, Nat.one_mul]
  have h3 : (a + 1) * M ≤ b * M := Nat.mul_le_mul_right M (by omega)
  omega

theorem digitsNatVal_canonical_injective (d1 d2 : UInt8) (ds1 ds2 : List UInt8)
    (hd1 : 49 ≤ d1.toNat ∧ d1.toNat ≤ 57) (hd2 : 49 ≤ d2.toNat ∧ d2.toNat ≤ 57)
    (h1 : AllDigitBytes ds1) (h2 : AllDigitBytes ds2)
    (heq : DigitsNatVal (d1 :: ds1) = DigitsNatVal (d2 :: ds2)) :
    d1 :: ds1 = d2 :: ds2 := by
  have hlen_eq : (d1 :: ds1).length = (d2 :: ds2).length := by
    apply Classical.byContradiction
    intro hne
    rcases Nat.lt_or_gt_of_ne hne with hlt | hgt
    · have hub := digitsNatVal_lt_pow10 (d1 :: ds1) (fun c hc => by
        simp only [List.mem_cons] at hc
        rcases hc with rfl | hc'
        · exact ⟨by omega, hd1.2⟩
        · exact h1 c hc')
      have hlb : 10 ^ ds2.length ≤ DigitsNatVal (d2 :: ds2) := by
        simp only [DigitsNatVal]
        have : 1 ≤ d2.toNat - 48 := by omega
        calc
          10 ^ ds2.length = 1 * 10 ^ ds2.length := (Nat.one_mul _).symm
          _ ≤ (d2.toNat - 48) * 10 ^ ds2.length := Nat.mul_le_mul_right _ this
          _ ≤ _ := Nat.le_add_right _ _
      have hpow_le : 10 ^ (d1 :: ds1).length ≤ 10 ^ ds2.length := by
        apply Nat.pow_le_pow_right (by omega)
        simp only [List.length_cons] at hlt ⊢; omega
      omega
    · have hub := digitsNatVal_lt_pow10 (d2 :: ds2) (fun c hc => by
        simp only [List.mem_cons] at hc
        rcases hc with rfl | hc'
        · exact ⟨by omega, hd2.2⟩
        · exact h2 c hc')
      have hlb : 10 ^ ds1.length ≤ DigitsNatVal (d1 :: ds1) := by
        simp only [DigitsNatVal]
        have : 1 ≤ d1.toNat - 48 := by omega
        calc
          10 ^ ds1.length = 1 * 10 ^ ds1.length := (Nat.one_mul _).symm
          _ ≤ (d1.toNat - 48) * 10 ^ ds1.length := Nat.mul_le_mul_right _ this
          _ ≤ _ := Nat.le_add_right _ _
      have hpow_le : 10 ^ (d2 :: ds2).length ≤ 10 ^ ds1.length := by
        apply Nat.pow_le_pow_right (by omega)
        simp only [List.length_cons] at hgt ⊢; omega
      omega
  have heq_list : ∀ (n : Nat) (l1 l2 : List UInt8),
      l1.length = n → l2.length = n →
      AllDigitBytes l1 → AllDigitBytes l2 →
      DigitsNatVal l1 = DigitsNatVal l2 → l1 = l2 := by
    intro n
    induction n with
    | zero =>
      intro l1 l2 hl1 hl2 _ _ _
      cases l1 <;> cases l2 <;> simp at hl1 hl2 ⊢
    | succ n ih_n =>
      intro l1 l2 hl1 hl2 ha1 ha2 hval
      cases l1 with
      | nil => simp at hl1
      | cons a1 as1 =>
        cases l2 with
        | nil => simp at hl2
        | cons a2 as2 =>
          simp only [DigitsNatVal] at hval
          have has1 : as1.length = n := by simp at hl1; exact hl1
          have has2 : as2.length = n := by simp at hl2; exact hl2
          rw [has1, has2] at hval
          have ha1_b := ha1 a1 (by simp)
          have ha2_b := ha2 a2 (by simp)
          have hs1 := digitsNatVal_lt_pow10 as1 (fun x hx => ha1 x (by simp [hx]))
          have hs2 := digitsNatVal_lt_pow10 as2 (fun x hx => ha2 x (by simp [hx]))
          rw [has1] at hs1
          rw [has2] at hs2
          have ha_dig : a1.toNat - 48 = a2.toNat - 48 := by
            by_cases hlt' : a1.toNat - 48 < a2.toNat - 48
            · exfalso
              have := nat_mul_add_lt (r1 := DigitsNatVal as1) (r2 := DigitsNatVal as2) hlt' hs1
              omega
            · by_cases hgt' : a2.toNat - 48 < a1.toNat - 48
              · exfalso
                have := nat_mul_add_lt (r1 := DigitsNatVal as2) (r2 := DigitsNatVal as1) hgt' hs2
                omega
              · omega
          have ha_eq : a1 = a2 := by
            have htn : a1.toNat = a2.toNat := by omega
            exact UInt8.eq_of_toBitVec_eq (BitVec.eq_of_toNat_eq htn)
          subst ha_eq
          have htail_val : DigitsNatVal as1 = DigitsNatVal as2 := by
            rw [ha_dig] at hval
            omega
          congr 1
          exact ih_n as1 as2 has1 has2
            (fun x hx => ha1 x (by simp [hx]))
            (fun x hx => ha2 x (by simp [hx]))
            htail_val
  exact heq_list (d1 :: ds1).length (d1 :: ds1) (d2 :: ds2) rfl hlen_eq.symm
    (fun c hc => by
      simp only [List.mem_cons] at hc
      rcases hc with rfl | hc'
      · exact ⟨by omega, hd1.2⟩
      · exact h1 c hc')
    (fun c hc => by
      simp only [List.mem_cons] at hc
      rcases hc with rfl | hc'
      · exact ⟨by omega, hd2.2⟩
      · exact h2 c hc')
    heq

-- Connecting parseArrayBody to BodyTokens
private def tokenOfElem (body : List UInt8) (elem : ArrayElement) : ArrayToken :=
  let slice := sliceBytes body elem.start elem.endPos
  if elem.quoted then
    .quoted (sliceBytes slice 1 (slice.length - 1))
  else
    .unquoted slice

private theorem list_getElem_congr {l1 l2 : List UInt8} {i j : Nat}
    (hl : l1 = l2) (hij : i = j) (h1 : i < l1.length) (h2 : j < l2.length) :
    l1[i]'h1 = l2[j]'h2 := by
  subst hl; subst hij; rfl

private theorem sliceBytes_concat_drop (s : List UInt8) (a b : Nat) (_ha : a ≤ b) (_hb : b ≤ s.length) :
    s.drop a = sliceBytes s a b ++ s.drop b := by
  simp only [sliceBytes]
  have h := List.take_append_drop (b - a) (s.drop a)
  have hidx : a + (b - a) = b := by omega
  rw [List.drop_drop, hidx] at h
  exact h.symm

private theorem findArrayElement_token_props (body : List UInt8) (i : Nat) (elem : ArrayElement)
    (hf : findArrayElement body i = some elem) :
    IsBlankList (sliceBytes body i elem.start) ∧
    ValidToken (tokenOfElem body elem) ∧
    renderToken (tokenOfElem body elem) = sliceBytes body elem.start elem.endPos ∧
    (elem.quoted = true → renderToken (tokenOfElem body elem) ≠ []) := by
  have hspec := findArrayElement_sound body i elem hf
  have hfb := findArrayElement_bounds body i elem hf
  obtain ⟨hsb, hstart, hcases⟩ := hspec
  refine ⟨?_, ?_, ?_, ?_⟩
  · intro b hb
    simp only [sliceBytes] at hb
    obtain ⟨k, hk, hbk⟩ := List.mem_iff_getElem.mp hb
    have hk' : k < elem.start - i := by
      simp only [List.length_take, List.length_drop] at hk; omega
    have hik : i + k < body.length := by omega
    have hget : ((body.drop i).take (elem.start - i))[k]'hk = body[i + k]'hik := by
      simp [List.getElem_take, List.getElem_drop]
    rw [← hbk, hget]
    simp only [SkipBlanksSpec] at hsb
    by_cases hige : i ≥ body.length
    · omega
    · simp only [hige, ↓reduceIte] at hsb
      exact hsb.2.2.1 (i + k) hik (by omega) (by omega)
  · rcases hcases with ⟨hq, hqs⟩ | ⟨hnq, huqs⟩
    · simp only [tokenOfElem, hq, ↓reduceIte, ValidToken]
      obtain ⟨_, h2, h3, _, _, hvalid⟩ := hqs
      have hlen_sub : (sliceBytes body elem.start elem.endPos).length = elem.endPos - elem.start := by
        simp [sliceBytes, List.length_take, List.length_drop]; omega
      have hinner : sliceBytes (sliceBytes body elem.start elem.endPos) 1
          ((sliceBytes body elem.start elem.endPos).length - 1) =
          sliceBytes body (elem.start + 1) (elem.endPos - 1) := by
        rw [hlen_sub]
        simp only [sliceBytes, List.drop_take, List.take_take, List.drop_drop]
        congr 1
        omega
      rw [hinner]
      exact hvalid
    · simp only [tokenOfElem, hnq, Bool.false_eq_true, ↓reduceIte, ValidToken, ValidUnquotedBytes]
      obtain ⟨_, _, hall, _⟩ := huqs
      intro b hb
      simp only [sliceBytes] at hb
      obtain ⟨k, hk, hbk⟩ := List.mem_iff_getElem.mp hb
      have hk' : k < elem.endPos - elem.start := by
        simp only [List.length_take, List.length_drop] at hk; omega
      have hsk : elem.start + k < body.length := by omega
      have hget : ((body.drop elem.start).take (elem.endPos - elem.start))[k]'hk =
          body[elem.start + k]'hsk := by
        simp [List.getElem_take, List.getElem_drop]
      rw [← hbk, hget]
      exact hall (elem.start + k) hsk (by omega) (by omega)
  · rcases hcases with ⟨hq, hqs⟩ | ⟨hnq, _⟩
    · simp only [tokenOfElem, hq, ↓reduceIte, renderToken]
      obtain ⟨_, h2, h3, hs_q, he_q, _⟩ := hqs
      have hlen_sub : (sliceBytes body elem.start elem.endPos).length = elem.endPos - elem.start := by
        simp [sliceBytes, List.length_take, List.length_drop]; omega
      have hslice_eq : sliceBytes body elem.start elem.endPos =
          bQuote :: sliceBytes (sliceBytes body elem.start elem.endPos) 1
            ((sliceBytes body elem.start elem.endPos).length - 1) ++ [bQuote] := by
        have hpos : 0 < (sliceBytes body elem.start elem.endPos).length := by omega
        have hcons := List.getElem_cons_drop (as := sliceBytes body elem.start elem.endPos) (i := 0) hpos
        have h0 : (sliceBytes body elem.start elem.endPos)[0]'hpos = bQuote := by
          simp [sliceBytes, List.getElem_take, List.getElem_drop, hs_q]
        rw [h0] at hcons
        have hdrop_split := List.take_append_drop (elem.endPos - elem.start - 2)
          ((sliceBytes body elem.start elem.endPos).drop 1)
        have hlast_drop : ((sliceBytes body elem.start elem.endPos).drop 1).drop
            (elem.endPos - elem.start - 2) = [bQuote] := by
          rw [List.drop_drop]
          have hsum : 1 + (elem.endPos - elem.start - 2) = elem.endPos - elem.start - 1 := by omega
          rw [hsum]
          have hlt1 : elem.endPos - elem.start - 1 < (sliceBytes body elem.start elem.endPos).length := by omega
          have heq1 := List.getElem_cons_drop (as := sliceBytes body elem.start elem.endPos)
            (i := elem.endPos - elem.start - 1) hlt1
          have helem_last : (sliceBytes body elem.start elem.endPos)[elem.endPos - elem.start - 1]'hlt1 = bQuote := by
            simp only [sliceBytes, List.getElem_take, List.getElem_drop]
            have hidx : elem.start + (elem.endPos - elem.start - 1) = elem.endPos - 1 := by omega
            simpa [hidx] using he_q
          have hdrop_nil : (sliceBytes body elem.start elem.endPos).drop
              (elem.endPos - elem.start - 1 + 1) = [] := by
            rw [List.drop_eq_nil_iff]
            omega
          rw [helem_last, hdrop_nil] at heq1
          exact heq1.symm
        rw [hlast_drop] at hdrop_split
        have htake_eq : ((sliceBytes body elem.start elem.endPos).drop 1).take
            (elem.endPos - elem.start - 2) =
            sliceBytes (sliceBytes body elem.start elem.endPos) 1
              ((sliceBytes body elem.start elem.endPos).length - 1) := by
          rw [hlen_sub]
          simp only [sliceBytes]
          congr 1
        rw [htake_eq] at hdrop_split
        rw [← hdrop_split] at hcons
        exact hcons.symm
      exact hslice_eq.symm
    · simp [tokenOfElem, hnq, renderToken]
  · intro hq
    simp [tokenOfElem, hq, renderToken]

private theorem parseArrayBody_to_tokens {α : Type} (body : List UInt8) (i : Nat)
    (_hi : i ≤ body.length)
    (decodeElem : Bool → List UInt8 → Option α)
    (Eval : ArrayToken → α → Prop)
    (hdec : ∀ q sl v, decodeElem q sl = some v →
      Eval (if q then .quoted (sliceBytes sl 1 (sl.length - 1)) else .unquoted sl) v)
    (res : List α)
    (h : parseArrayBody body i decodeElem = some res) :
    ∃ toks, BodyTokens (body.drop i) toks ∧ ListRel Eval toks res := by
  unfold parseArrayBody at h
  rcases hm : findArrayElement body i with _ | elem
  · rw [hm] at h; cases h
  · rw [hm] at h
    dsimp only at h
    have hfb := findArrayElement_bounds body i elem hm
    have hprops := findArrayElement_token_props body i elem hm
    obtain ⟨hblankL, hvalidT, hrender, hqne⟩ := hprops
    rcases hd : decodeElem elem.quoted (sliceBytes body elem.start elem.endPos) with _ | v
    · rw [hd] at h; cases h
    · rw [hd] at h
      dsimp only at h
      have heval : Eval (tokenOfElem body elem) v := hdec elem.quoted _ v hd
      let next := skipBlanks body elem.endPos
      have hsb := skipBlanks_sound body elem.endPos
      have hnext_ge : elem.endPos ≤ next := skipBlanks_ge body elem.endPos
      have hnext_le : next ≤ body.length := skipBlanks_le_len body elem.endPos hfb.2.2.1
      have hblankR : IsBlankList (sliceBytes body elem.endPos next) := by
        intro b hb
        simp only [sliceBytes] at hb
        obtain ⟨k, hk, hbk⟩ := List.mem_iff_getElem.mp hb
        have hk' : k < next - elem.endPos := by
          simp only [List.length_take, List.length_drop] at hk; omega
        have hek : elem.endPos + k < body.length := by omega
        have hget : ((body.drop elem.endPos).take (next - elem.endPos))[k]'hk =
            body[elem.endPos + k]'hek := by
          simp [List.getElem_take, List.getElem_drop]
        rw [← hbk, hget]
        simp only [SkipBlanksSpec] at hsb
        by_cases hege : elem.endPos ≥ body.length
        · omega
        · simp only [hege, ↓reduceIte] at hsb
          exact hsb.2.2.1 (elem.endPos + k) hek (by omega) (by omega)
      by_cases hlt : skipBlanks body elem.endPos < body.length
      · rw [dite_eq_left hlt] at h
        change (if (body[next]'hlt == bComma) = true then
          match parseArrayBody body (next + 1) decodeElem with
          | none => none
          | some rest => some (v :: rest)
          else none) = some res at h
        by_cases hcomma : (body[next]'hlt == bComma) = true
        · simp only [hcomma, ↓reduceIte] at h
          have hcomma_eq : body[next]'hlt = bComma := by simpa using hcomma
          rcases hr : parseArrayBody body (next + 1) decodeElem with _ | rest
          · simp [hr] at h
          · simp only [hr] at h
            cases h
            obtain ⟨restToks, hbodyRest, hforRest⟩ :=
              parseArrayBody_to_tokens body (next + 1) (by omega) decodeElem Eval hdec rest hr
            refine ⟨tokenOfElem body elem :: restToks, ?_, ListRel.cons heval hforRest⟩
            have hdrop_eq : body.drop i =
                sliceBytes body i elem.start ++ renderToken (tokenOfElem body elem) ++
                  sliceBytes body elem.endPos next ++ bComma :: body.drop (next + 1) := by
              rw [sliceBytes_concat_drop body i elem.start hfb.1 (by omega)]
              rw [sliceBytes_concat_drop body elem.start elem.endPos hfb.2.1 hfb.2.2.1]
              rw [sliceBytes_concat_drop body elem.endPos next hnext_ge hnext_le]
              have hdrop_next : body.drop next = bComma :: body.drop (next + 1) := by
                have hc := List.getElem_cons_drop (as := body) (i := next) hlt
                rw [hcomma_eq] at hc
                exact hc.symm
              rw [hdrop_next, hrender]
              simp only [List.append_assoc]
            rw [hdrop_eq]
            exact BodyTokens.cons _ _ _ _ _ hblankL hblankR hvalidT hbodyRest
        · simp only [hcomma, Bool.false_eq_true, ↓reduceIte] at h
          cases h
      · rw [dite_eq_right hlt] at h
        cases h
        have hnext_eq : next = body.length := by omega
        have hne_render : renderToken (tokenOfElem body elem) ≠ [] := by
          by_cases hq : elem.quoted = true
          · exact hqne hq
          · have hspec := findArrayElement_sound body i elem hm
            obtain ⟨hsb_i, hstart, hcases⟩ := hspec
            rcases hcases with ⟨hq', _⟩ | ⟨hnq', huqs⟩
            · exact False.elim (hq hq')
            · obtain ⟨_, _, _, hstop⟩ := huqs
              have he_lt : elem.start < elem.endPos := by
                apply Classical.byContradiction
                intro hnot
                have heq : elem.endPos = elem.start := by omega
                have hdel_start : IsUnquotedDelim (body[elem.start]'hstart) := by
                  rw [← list_getElem_congr rfl heq (by omega) hstart]
                  exact hstop (by omega)
                have hnext_start : next = elem.start := by
                  dsimp [next]
                  rw [heq]
                  apply skipBlanks_nonblank_fixed body elem.start hstart
                  intro hbl
                  simp only [SkipBlanksSpec] at hsb_i
                  have hnotge : ¬ (i ≥ body.length) := by omega
                  simp only [hnotge, ↓reduceIte] at hsb_i
                  exact hsb_i.2.2.2 hstart hbl
                omega
              rw [hrender]
              intro hnil
              have hlen0 : (sliceBytes body elem.start elem.endPos).length = 0 := by
                simp [hnil]
              simp only [sliceBytes, List.length_take, List.length_drop] at hlen0
              omega
        refine ⟨[tokenOfElem body elem], ?_, ListRel.cons heval ListRel.nil⟩
        have hdrop_eq : body.drop i =
            sliceBytes body i elem.start ++ renderToken (tokenOfElem body elem) ++
              sliceBytes body elem.endPos next := by
          rw [sliceBytes_concat_drop body i elem.start hfb.1 (by omega)]
          rw [sliceBytes_concat_drop body elem.start elem.endPos hfb.2.1 hfb.2.2.1]
          rw [sliceBytes_concat_drop body elem.endPos next hnext_ge hnext_le]
          have hdrop_nil : body.drop next = [] := by
            rw [List.drop_eq_nil_iff]; omega
          rw [hdrop_nil, List.append_nil, hrender, List.append_assoc]
        rw [hdrop_eq]
        exact BodyTokens.single _ _ _ hblankL hblankR hvalidT hne_render
termination_by body.length - i
decreasing_by
  have _hfb := findArrayElement_bounds body i elem hm
  have _hsb := skipBlanks_ge body elem.endPos
  omega

-- Helper: a blank prefix followed by a non-blank token lands skipBlanks right after bL
private theorem skipBlanks_blank_prefix (bL rest : List UInt8)
    (hbL : IsBlankList bL)
    (hstop : rest = [] ∨ ∃ x xs, rest = x :: xs ∧ ¬ IsBlankByte x) :
    skipBlanks (bL ++ rest) 0 = bL.length := by
  apply skipBlanks_complete (bL ++ rest) 0 bL.length
  simp only [SkipBlanksSpec]
  rcases hstop with rfl | ⟨x, xs, rfl, hnb⟩
  · cases bL with
    | nil => simp
    | cons b bs =>
      have hpos : ¬ (0 ≥ (b :: bs ++ []).length) := by simp
      simp only [hpos, ↓reduceIte]
      refine ⟨Nat.zero_le _, by simp, ?_, ?_⟩
      · intro k hk _ hk2
        simp only [List.append_nil] at hk hk2 ⊢
        exact hbL _ (List.getElem_mem hk)
      · intro hj
        simp at hj
  · have hpos : ¬ (0 ≥ (bL ++ x :: xs).length) := by simp
    simp only [hpos, ↓reduceIte]
    refine ⟨Nat.zero_le _, by simp, ?_, ?_⟩
    · intro k hk _ hk2
      have hk_bL : k < bL.length := hk2
      have hget : (bL ++ x :: xs)[k]'hk = bL[k]'hk_bL := by
        rw [List.getElem_append_left hk_bL]
      rw [hget]
      exact hbL _ (List.getElem_mem hk_bL)
    · intro hj
      have hget : (bL ++ x :: xs)[bL.length]'hj = x := by
        rw [List.getElem_append_right (by omega)]
        simp
      rw [hget]
      exact hnb

def ArrayToken.isQuoted : ArrayToken → Bool
  | .quoted _ => true
  | .unquoted _ => false

private theorem findArrayElement_on_token_prefix (bL bR tail : List UInt8) (t : ArrayToken)
    (hbL : IsBlankList bL) (hbR : IsBlankList bR) (hvt : ValidToken t)
    (htail : (renderToken t ≠ [] ∧ tail = []) ∨ ∃ r, tail = bComma :: r) :
    findArrayElement (bL ++ renderToken t ++ bR ++ tail) 0 =
      some { start := bL.length + (if renderToken t = [] then bR.length else 0),
             endPos := bL.length + (if renderToken t = [] then bR.length else 0) +
               (renderToken t).length,
             quoted := t.isQuoted } := by
  apply findArrayElement_complete
  cases t with
  | quoted inner =>
    have hrender_ne : renderToken (.quoted inner) ≠ [] := by simp [renderToken]
    simp only [hrender_ne, ↓reduceIte, Nat.add_zero, FindArrayElementSpec, ArrayToken.isQuoted]
    have hfirst_nb : ¬ IsBlankByte bQuote := by
      rintro (h | h) <;> simp [bQuote, bSpace, bTab] at h
    have hreassoc : bL ++ renderToken (.quoted inner) ++ bR ++ tail =
        bL ++ (bQuote :: inner ++ [bQuote] ++ bR ++ tail) := by
      simp [renderToken, List.append_assoc]
    have hsb : SkipBlanksSpec (bL ++ renderToken (.quoted inner) ++ bR ++ tail) 0 bL.length := by
      rw [hreassoc]
      have hskip := skipBlanks_blank_prefix bL (bQuote :: inner ++ [bQuote] ++ bR ++ tail) hbL
        (Or.inr ⟨bQuote, _, rfl, hfirst_nb⟩)
      rw [← hskip]
      exact skipBlanks_sound _ 0
    refine ⟨hsb, by simp [renderToken], Or.inl ⟨by simp, ?_⟩⟩
    have hlen_lt : bL.length < (bL ++ renderToken (.quoted inner) ++ bR ++ tail).length := by
      simp [renderToken]
    have hlen_rt : (renderToken (.quoted inner)).length = inner.length + 2 := by
      simp [renderToken]
    refine ⟨hlen_lt, by omega, by simp [hlen_rt], ?_, ?_, ?_⟩
    · simp only [renderToken, List.append_assoc]
      rw [List.getElem_append_right (by omega)]
      simp
    · have hidx_eq : bL.length + (renderToken (.quoted inner)).length - 1 =
          (bL ++ bQuote :: inner).length := by
        rw [hlen_rt]; simp
      have hlt_lhs : bL.length + (renderToken (.quoted inner)).length - 1 <
          (bL ++ renderToken (.quoted inner) ++ bR ++ tail).length := by
        rw [hlen_rt]; simp; omega
      have hlt_rhs : (bL ++ bQuote :: inner).length <
          ((bL ++ bQuote :: inner) ++ bQuote :: (bR ++ tail)).length := by
        simp
      have hget_eq : (bL ++ renderToken (.quoted inner) ++ bR ++ tail)[
            bL.length + (renderToken (.quoted inner)).length - 1]'hlt_lhs =
          ((bL ++ bQuote :: inner) ++ bQuote :: (bR ++ tail))[
            (bL ++ bQuote :: inner).length]'hlt_rhs :=
        list_getElem_congr (by simp [renderToken, List.append_assoc]) hidx_eq hlt_lhs hlt_rhs
      rw [hget_eq, List.getElem_append_right (Nat.le_refl _)]
      simp
    · have hslice : sliceBytes (bL ++ renderToken (.quoted inner) ++ bR ++ tail)
          (bL.length + 1) (bL.length + (renderToken (.quoted inner)).length - 1) = inner := by
        simp only [sliceBytes]
        have htake_len : bL.length + (renderToken (.quoted inner)).length - 1 - (bL.length + 1) = inner.length := by
          rw [hlen_rt]; omega
        have heq : bL ++ renderToken (.quoted inner) ++ bR ++ tail =
            (bL ++ [bQuote]) ++ (inner ++ [bQuote] ++ bR ++ tail) := by
          simp [renderToken, List.append_assoc]
        rw [heq, List.drop_left' (by simp), htake_len]
        have heq2 : inner ++ [bQuote] ++ bR ++ tail = inner ++ ([bQuote] ++ bR ++ tail) := by
          simp [List.append_assoc]
        rw [heq2, List.take_left' rfl]
      rw [hslice]
      exact hvt
  | unquoted bs =>
    cases bs with
    | nil =>
      rcases htail with ⟨habs, _⟩ | ⟨r, rfl⟩
      · exact False.elim (habs (by simp [renderToken]))
      · have hcomm_nb : ¬ IsBlankByte bComma := by
          rintro (h | h) <;> simp [bComma, bSpace, bTab] at h
        have hblankLR : IsBlankList (bL ++ bR) := by
          intro x hx
          rcases List.mem_append.mp hx with h1 | h2
          · exact hbL x h1
          · exact hbR x h2
        simp only [renderToken, ↓reduceIte, List.length_nil, Nat.add_zero, FindArrayElementSpec,
          List.append_nil, ArrayToken.isQuoted]
        have hsb : SkipBlanksSpec (bL ++ bR ++ bComma :: r) 0 (bL.length + bR.length) := by
          have hlen_eq : bL.length + bR.length = (bL ++ bR).length := by simp
          rw [hlen_eq]
          have hskip := skipBlanks_blank_prefix (bL ++ bR) (bComma :: r) hblankLR
            (Or.inr ⟨bComma, r, rfl, hcomm_nb⟩)
          rw [← hskip]
          exact skipBlanks_sound _ 0
        refine ⟨hsb, by simp, Or.inr ⟨by simp, ?_⟩⟩
        refine ⟨Nat.le_refl _, by simp, ?_, ?_⟩
        · intro k _ h1 h2; omega
        · intro _
          have hlen_eq : bL.length + bR.length = (bL ++ bR).length := by simp
          simp only [hlen_eq]
          rw [List.getElem_append_right (Nat.le_refl _)]
          simp [IsUnquotedDelim]
    | cons x xs =>
      have hne_rt : renderToken (.unquoted (x :: xs)) ≠ [] := by simp [renderToken]
      simp only [hne_rt, ↓reduceIte, Nat.add_zero, FindArrayElementSpec, ArrayToken.isQuoted]
      have hx_prop := hvt x (by simp)
      have hx_nb : ¬ IsBlankByte x := by
        intro hbl
        apply hx_prop.1
        rcases hbl with h | h
        · exact Or.inr (Or.inl h)
        · exact Or.inr (Or.inr h)
      have hreassoc : bL ++ renderToken (.unquoted (x :: xs)) ++ bR ++ tail =
          bL ++ (x :: xs ++ bR ++ tail) := by
        simp [renderToken, List.append_assoc]
      have hsb : SkipBlanksSpec (bL ++ renderToken (.unquoted (x :: xs)) ++ bR ++ tail) 0 bL.length := by
        rw [hreassoc]
        have hskip := skipBlanks_blank_prefix bL (x :: xs ++ bR ++ tail) hbL
          (Or.inr ⟨x, _, rfl, hx_nb⟩)
        rw [← hskip]
        exact skipBlanks_sound _ 0
      have hlen_rt : (renderToken (.unquoted (x :: xs))).length = (x :: xs).length := by
        simp [renderToken]
      refine ⟨hsb, by simp [renderToken], Or.inr ⟨by simp, ?_⟩⟩
      refine ⟨by omega, by simp [renderToken], ?_, ?_⟩
      · intro k hk h1 h2
        have hk_sub : k - bL.length < (x :: xs).length := by
          rw [hlen_rt] at h2; omega
        have hk_app : k < (bL ++ ((x :: xs) ++ (bR ++ tail))).length := by
          simpa [renderToken, List.append_assoc] using hk
        have hget : (bL ++ renderToken (.unquoted (x :: xs)) ++ bR ++ tail)[k]'hk =
            (x :: xs)[k - bL.length]'hk_sub := by
          have hget1 : (bL ++ renderToken (.unquoted (x :: xs)) ++ bR ++ tail)[k]'hk =
              (bL ++ ((x :: xs) ++ (bR ++ tail)))[k]'hk_app := by
            simp only [renderToken, List.append_assoc]
          rw [hget1, List.getElem_append_right h1, List.getElem_append_left hk_sub]
        rw [hget]
        exact hvt _ (List.getElem_mem hk_sub)
      · intro he
        have he_sub : (bL ++ renderToken (.unquoted (x :: xs))).length <
            ((bL ++ renderToken (.unquoted (x :: xs))) ++ (bR ++ tail)).length := by
          simp only [List.length_append] at he ⊢
          omega
        have hget : (bL ++ renderToken (.unquoted (x :: xs)) ++ bR ++ tail)[
            bL.length + (renderToken (.unquoted (x :: xs))).length]'he =
            (bR ++ tail)[0]'(by simp only [List.length_append] at he_sub ⊢; omega) := by
          have hget1 := list_getElem_congr
            (by simp [List.append_assoc] :
              bL ++ renderToken (.unquoted (x :: xs)) ++ bR ++ tail =
              (bL ++ renderToken (.unquoted (x :: xs))) ++ (bR ++ tail))
            (by simp [List.length_append] :
              bL.length + (renderToken (.unquoted (x :: xs))).length =
              (bL ++ renderToken (.unquoted (x :: xs))).length)
            he he_sub
          rw [hget1, List.getElem_append_right (Nat.le_refl _)]
          simp
        rw [hget]
        cases bR with
        | nil =>
          simp only [List.nil_append]
          rcases htail with ⟨_, rfl⟩ | ⟨r, rfl⟩
          · simp at he_sub
          · simp [IsUnquotedDelim]
        | cons br brs =>
          simp only [List.cons_append, List.getElem_cons_zero]
          rcases hbR br (by simp) with hsp | htb
          · exact Or.inr (Or.inl hsp)
          · exact Or.inr (Or.inr htb)

private theorem skipBlanks_append_shift (pref rest : List UInt8) (i : Nat) :
    skipBlanks (pref ++ rest) (pref.length + i) = pref.length + skipBlanks rest i := by
  simp only [skipBlanks, List.length_append]
  have hdrop : (pref ++ rest).drop (pref.length + i) = rest.drop i := by
    rw [← List.drop_drop, List.drop_left' rfl]
  rw [hdrop]
  split <;> split <;> omega

private theorem findArrayElement_append_shift (pref rest : List UInt8) (i : Nat) :
    findArrayElement (pref ++ rest) (pref.length + i) =
      (findArrayElement rest i).map (fun e =>
        { start := pref.length + e.start, endPos := pref.length + e.endPos, quoted := e.quoted }) := by
  simp only [findArrayElement, skipBlanks_append_shift, List.length_append]
  have hdrop1 : ∀ k, (pref ++ rest).drop (pref.length + k) = rest.drop k := by
    intro k; rw [← List.drop_drop, List.drop_left' rfl]
  by_cases h2 : skipBlanks rest i < rest.length
  · have h1 : pref.length + skipBlanks rest i < pref.length + rest.length := by omega
    rw [dite_eq_left h1, dite_eq_left h2]
    have hget : (pref ++ rest)[pref.length + skipBlanks rest i]'(by simp; omega) =
        rest[skipBlanks rest i]'h2 := by
      rw [List.getElem_append_right (by omega)]
      simp
    rw [hget]
    split
    · split
      · rename_i hge
        have hge' : skipBlanks rest i + 1 ≥ rest.length := by omega
        simp [hge']
      · rename_i hn1
        have hn2 : ¬ (skipBlanks rest i + 1 ≥ rest.length) := by omega
        simp only [hn2, ↓reduceIte]
        have hadd : pref.length + skipBlanks rest i + 1 = pref.length + (skipBlanks rest i + 1) := by omega
        rw [hadd, hdrop1]
        cases scanQuotedEnd (rest.drop (skipBlanks rest i + 1)) 0 false with
        | none => simp
        | some relEnd => simp [Nat.add_assoc]
    · rw [hdrop1]
      have hslice : sliceBytes (pref ++ rest) (pref.length + skipBlanks rest i)
          (pref.length + skipBlanks rest i + takeUnquotedLen (rest.drop (skipBlanks rest i))) =
          sliceBytes rest (skipBlanks rest i)
            (skipBlanks rest i + takeUnquotedLen (rest.drop (skipBlanks rest i))) := by
        simp only [sliceBytes, hdrop1]
        congr 1; omega
      rw [hslice]
      split <;> simp [Nat.add_assoc]
  · have h1 : ¬ (pref.length + skipBlanks rest i < pref.length + rest.length) := by omega
    rw [dite_eq_right h1, dite_eq_right h2]
    rfl

private theorem sliceBytes_append_shift (pref rest : List UInt8) (a b : Nat) (_ha : a ≤ b) :
    sliceBytes (pref ++ rest) (pref.length + a) (pref.length + b) = sliceBytes rest a b := by
  simp only [sliceBytes]
  rw [← List.drop_drop, List.drop_left' rfl]
  congr 1; omega

private theorem parseArrayBody_append_shift {α : Type} (pref rest : List UInt8) (i : Nat)
    (decodeElem : Bool → List UInt8 → Option α) :
    parseArrayBody (pref ++ rest) (pref.length + i) decodeElem =
      parseArrayBody rest i decodeElem := by
  unfold parseArrayBody
  rw [findArrayElement_append_shift]
  rcases hm : findArrayElement rest i with _ | elem
  · simp
  · simp only [Option.map_some]
    have hfb := findArrayElement_bounds rest i elem hm
    rw [sliceBytes_append_shift pref rest elem.start elem.endPos hfb.2.1]
    cases decodeElem elem.quoted (sliceBytes rest elem.start elem.endPos) with
    | none => simp
    | some v =>
      simp only []
      rw [skipBlanks_append_shift]
      simp only [List.length_append]
      by_cases hlt2 : skipBlanks rest elem.endPos < rest.length
      · have hlt1 : pref.length + skipBlanks rest elem.endPos < pref.length + rest.length := by omega
        rw [dite_eq_left hlt1, dite_eq_left hlt2]
        have hget : (pref ++ rest)[pref.length + skipBlanks rest elem.endPos]'(by simp; omega) =
            rest[skipBlanks rest elem.endPos]'hlt2 := by
          rw [List.getElem_append_right (by omega)]
          simp
        rw [hget]
        split
        · have hidx : pref.length + skipBlanks rest elem.endPos + 1 =
              pref.length + (skipBlanks rest elem.endPos + 1) := by omega
          rw [hidx, parseArrayBody_append_shift pref rest (skipBlanks rest elem.endPos + 1) decodeElem]
        · rfl
      · have hnlt1 : ¬ (pref.length + skipBlanks rest elem.endPos < pref.length + rest.length) := by omega
        rw [dite_eq_right hnlt1, dite_eq_right hlt2]
termination_by rest.length - i
decreasing_by
  have _hfb := findArrayElement_bounds rest i elem hm
  have hsb := skipBlanks_ge rest elem.endPos
  omega

private theorem parseArrayBody_of_tokens {α : Type} (body : List UInt8) (toks : List ArrayToken)
    (res : List α)
    (decodeElem : Bool → List UInt8 → Option α)
    (Eval : ArrayToken → α → Prop)
    (hdec : ∀ t v, ValidToken t → Eval t v →
      decodeElem t.isQuoted (renderToken t) = some v)
    (hbt : BodyTokens body toks)
    (hfor : ListRel Eval toks res) :
    parseArrayBody body 0 decodeElem = some res := by
  induction hbt generalizing res with
  | single bL bR t hbL hbR hvt hne =>
    cases hfor with
    | cons hev hnil =>
      cases hnil
      unfold parseArrayBody
      have hf := findArrayElement_on_token_prefix bL bR [] t hbL hbR hvt (Or.inl ⟨hne, rfl⟩)
      simp only [List.append_nil] at hf
      rw [hf]
      dsimp only
      have hne_rt : (renderToken t = []) = false := by simp [hne]
      simp only [hne_rt, Bool.false_eq_true, ↓reduceIte, Nat.add_zero]
      have hslice : sliceBytes (bL ++ renderToken t ++ bR) bL.length (bL.length + (renderToken t).length) =
          renderToken t := by
        simp only [sliceBytes]
        have heq : bL ++ renderToken t ++ bR = bL ++ (renderToken t ++ bR) := by
          simp [List.append_assoc]
        rw [heq, List.drop_left' rfl]
        have hsub : bL.length + (renderToken t).length - bL.length = (renderToken t).length := by omega
        rw [hsub, List.take_left' rfl]
      rw [hslice, hdec t _ hvt hev]
      dsimp only
      have hsb_end : skipBlanks (bL ++ renderToken t ++ bR) (bL.length + (renderToken t).length) =
          (bL ++ renderToken t ++ bR).length := by
        have hre : bL ++ renderToken t ++ bR = (bL ++ renderToken t) ++ bR := by rfl
        rw [hre]
        apply skipBlanks_complete
        simp only [SkipBlanksSpec]
        by_cases hbr_empty : bR = []
        · subst hbr_empty
          simp
        · have hnotge : ¬ (bL.length + (renderToken t).length ≥ ((bL ++ renderToken t) ++ bR).length) := by
            cases bR with
            | nil => contradiction
            | cons _ _ => simp [List.length_append]
          simp only [hnotge, ↓reduceIte]
          refine ⟨by simp [List.length_append], by simp [List.length_append], ?_, ?_⟩
          · intro k hk hk1 hk2
            have hk_br : k - (bL ++ renderToken t).length < bR.length := by
              simp only [List.length_append] at hk2 ⊢; omega
            rw [List.getElem_append_right (by simp only [List.length_append]; omega)]
            exact hbR _ (List.getElem_mem hk_br)
          · intro hj
            simp only [List.length_append] at hj
            omega
      have hnlt : ¬ (skipBlanks (bL ++ renderToken t ++ bR) (bL.length + (renderToken t).length) <
          (bL ++ renderToken t ++ bR).length) := by
        rw [hsb_end]; omega
      rw [dite_eq_right hnlt]
  | cons bL bR t restBytes restToks hbL hbR hvt hrest ih =>
    cases hfor with
    | cons hev hfor_rest =>
      unfold parseArrayBody
      have hf := findArrayElement_on_token_prefix bL bR (bComma :: restBytes) t hbL hbR hvt
        (Or.inr ⟨restBytes, rfl⟩)
      rw [hf]
      dsimp only
      have hslice : sliceBytes (bL ++ renderToken t ++ bR ++ bComma :: restBytes)
          (bL.length + (if renderToken t = [] then bR.length else 0))
          (bL.length + (if renderToken t = [] then bR.length else 0) + (renderToken t).length) =
          renderToken t := by
        simp only [sliceBytes]
        split
        · rename_i hrt
          simp [hrt]
        · have heq : bL ++ renderToken t ++ bR ++ bComma :: restBytes =
              bL ++ (renderToken t ++ (bR ++ bComma :: restBytes)) := by
            simp [List.append_assoc]
          simp only [Nat.add_zero]
          rw [heq, List.drop_left' rfl]
          have hsub : bL.length + (renderToken t).length - bL.length = (renderToken t).length := by omega
          rw [hsub, List.take_left' rfl]
      rw [hslice, hdec t _ hvt hev]
      dsimp only
      have hcomm_nb : ¬ IsBlankByte bComma := by
        rintro (h | h) <;> simp [bComma, bSpace, bTab] at h
      have hnext_eq : skipBlanks (bL ++ renderToken t ++ bR ++ bComma :: restBytes)
          (bL.length + (if renderToken t = [] then bR.length else 0) + (renderToken t).length) =
          bL.length + (renderToken t).length + bR.length := by
        apply skipBlanks_complete
        simp only [SkipBlanksSpec]
        have hnotge : ¬ (bL.length + (if renderToken t = [] then bR.length else 0) + (renderToken t).length ≥
            (bL ++ renderToken t ++ bR ++ bComma :: restBytes).length) := by
          split <;> simp [*] <;> omega
        simp only [hnotge, ↓reduceIte]
        split
        · rename_i hrt
          simp only [hrt, List.length_nil, Nat.add_zero]
          refine ⟨Nat.le_refl _, by simp, ?_, ?_⟩
          · intro k _ h1 h2; omega
          · intro hj
            have hj' : (bL ++ bR).length < ((bL ++ bR) ++ bComma :: restBytes).length := by
              simp [List.length_append]
            have hget_eq := list_getElem_congr
              (by simp : bL ++ [] ++ bR ++ bComma :: restBytes = (bL ++ bR) ++ bComma :: restBytes)
              (by simp [List.length_append] : bL.length + bR.length = (bL ++ bR).length)
              hj hj'
            rw [hget_eq, List.getElem_append_right (Nat.le_refl _)]
            simp [hcomm_nb]
        · rename_i hrt
          refine ⟨by omega,
            by simp only [List.length_append, List.length_cons]; omega, ?_, ?_⟩
          · intro k hk hk1 hk2
            have hk' : k < ((bL ++ renderToken t) ++ (bR ++ bComma :: restBytes)).length := by
              simpa [List.append_assoc] using hk
            have hget_eq := list_getElem_congr
              (by simp [List.append_assoc] :
                bL ++ renderToken t ++ bR ++ bComma :: restBytes = (bL ++ renderToken t) ++ (bR ++ bComma :: restBytes))
              rfl hk hk'
            rw [hget_eq, List.getElem_append_right (by simp only [List.length_append]; omega)]
            have hk_br : k - (bL ++ renderToken t).length < bR.length := by
              simp only [List.length_append]; omega
            rw [List.getElem_append_left hk_br]
            exact hbR _ (List.getElem_mem hk_br)
          · intro hj
            have hj' : (bL ++ renderToken t ++ bR).length <
                ((bL ++ renderToken t ++ bR) ++ bComma :: restBytes).length := by
              simp [List.length_append]
            have hget_eq := list_getElem_congr
              rfl
              (by simp [List.length_append, Nat.add_assoc] :
                bL.length + (renderToken t).length + bR.length = (bL ++ renderToken t ++ bR).length)
              hj hj'
            rw [hget_eq, List.getElem_append_right (Nat.le_refl _)]
            simp [hcomm_nb]
      have hlt : skipBlanks (bL ++ renderToken t ++ bR ++ bComma :: restBytes)
          (bL.length + (if renderToken t = [] then bR.length else 0) + (renderToken t).length) <
          (bL ++ renderToken t ++ bR ++ bComma :: restBytes).length := by
        rw [hnext_eq]; simp only [List.length_append, List.length_cons]; omega
      rw [dite_eq_left hlt]
      have hcomma_at : (bL ++ renderToken t ++ bR ++ bComma :: restBytes)[
          skipBlanks (bL ++ renderToken t ++ bR ++ bComma :: restBytes)
            (bL.length + (if renderToken t = [] then bR.length else 0) + (renderToken t).length)]'hlt =
          bComma := by
        have hlt' : (bL ++ renderToken t ++ bR).length <
            ((bL ++ renderToken t ++ bR) ++ bComma :: restBytes).length := by
          simp
        have hget_eq := list_getElem_congr
          rfl
          (by rw [hnext_eq]; simp [List.length_append, Nat.add_assoc] :
            skipBlanks (bL ++ renderToken t ++ bR ++ bComma :: restBytes)
              (bL.length + (if renderToken t = [] then bR.length else 0) + (renderToken t).length) =
            (bL ++ renderToken t ++ bR).length)
          hlt hlt'
        rw [hget_eq, List.getElem_append_right (Nat.le_refl _)]
        simp
      simp only [hcomma_at, beq_self_eq_true, ↓reduceIte]
      have hrest_idx : skipBlanks (bL ++ renderToken t ++ bR ++ bComma :: restBytes)
          (bL.length + (if renderToken t = [] then bR.length else 0) + (renderToken t).length) + 1 =
          (bL ++ renderToken t ++ bR ++ [bComma]).length := by
        rw [hnext_eq]; simp; omega
      rw [hrest_idx]
      have hre : bL ++ renderToken t ++ bR ++ bComma :: restBytes =
          (bL ++ renderToken t ++ bR ++ [bComma]) ++ restBytes := by
        simp [List.append_assoc]
      rw [hre]
      have hshift := parseArrayBody_append_shift (bL ++ renderToken t ++ bR ++ [bComma]) restBytes 0 decodeElem
      simp only [Nat.add_zero] at hshift
      rw [hshift, ih _ hfor_rest]

-- ---- 4.7 Top-level array parsing theorems ----

private theorem sliceBytes_quoted_render (inner : List UInt8) :
    sliceBytes (renderToken (.quoted inner)) 1 ((renderToken (.quoted inner)).length - 1) = inner := by
  simp only [sliceBytes, renderToken, List.length_cons, List.length_append, List.length_nil]
  have h1 : (bQuote :: inner ++ [bQuote]).drop 1 = inner ++ [bQuote] := rfl
  rw [h1]
  have hlen : inner.length + 1 + (0 + 1) - 1 - 1 = inner.length := by omega
  rw [hlen, List.take_left' rfl]

private theorem parseLongElem_sound_tok (lenient q : Bool) (sl : List UInt8) (v : Int)
    (h : parseLongElem lenient q sl = some v) :
    EvalLongToken lenient (if q then .quoted (sliceBytes sl 1 (sl.length - 1)) else .unquoted sl) v := by
  cases q
  · simp only [parseLongElem, Bool.not_false, ↓reduceIte, Bool.false_eq_true] at h ⊢
    by_cases hnull : (sl == bNULL) = true
    · have hnull_eq : sl = bNULL := by simpa using hnull
      simp only [hnull, ↓reduceIte] at h
      cases lenient
      · simp at h
      · simp only [↓reduceIte] at h
        cases h
        simp [EvalLongToken, hnull_eq]
    · have hnullf : (sl == bNULL) = false := by
        cases hh : (sl == bNULL) <;> simp_all
      have hne : sl ≠ bNULL := by
        intro heq; simp [heq] at hnullf
      simp only [hnullf, Bool.false_eq_true, ↓reduceIte] at h
      simp only [EvalLongToken, hne, ↓reduceIte]
      exact parseLong_sound sl v h
  · simp only [parseLongElem, Bool.not_true, Bool.false_eq_true, ↓reduceIte] at h ⊢
    refine ⟨unescapeElement (sliceBytes sl 1 (sl.length - 1)), ?_, ?_⟩
    · exact unescapeElement_sound _
    · exact parseLong_sound _ v h

private theorem parseLongElem_complete_tok (lenient : Bool) (t : ArrayToken) (v : Int)
    (he : EvalLongToken lenient t v) :
    parseLongElem lenient t.isQuoted (renderToken t) = some v := by
  cases t with
  | unquoted bs =>
    simp only [ArrayToken.isQuoted, renderToken, parseLongElem, Bool.not_false, ↓reduceIte]
    simp only [EvalLongToken] at he
    by_cases hnull : bs = bNULL
    · subst hnull
      simp only [beq_self_eq_true, ↓reduceIte]
      simp only [↓reduceIte] at he
      rcases he with ⟨rfl, rfl⟩
      rfl
    · have hnb : (bs == bNULL) = false := by
        cases h : bs == bNULL
        · rfl
        · exact False.elim (hnull (by simpa using h))
      simp only [hnb, Bool.false_eq_true, ↓reduceIte]
      simp only [hnull, ↓reduceIte] at he
      exact parseLong_complete bs v he
  | quoted inner =>
    simp only [ArrayToken.isQuoted, parseLongElem, Bool.not_true, Bool.false_eq_true, ↓reduceIte,
      sliceBytes_quoted_render]
    simp only [EvalLongToken] at he
    obtain ⟨u, hu, hp⟩ := he
    rw [unescapeElement_complete inner u hu]
    exact parseLong_complete u v hp

private theorem parseStringElem_sound_tok (lenient q : Bool) (sl : List UInt8) (v : List UInt8)
    (h : parseStringElem lenient q sl = some v) :
    EvalStringToken lenient (if q then .quoted (sliceBytes sl 1 (sl.length - 1)) else .unquoted sl) v := by
  cases q
  · simp only [parseStringElem, Bool.not_false, ↓reduceIte, Bool.false_eq_true] at h ⊢
    by_cases hnull : (sl == bNULL) = true
    · have hnull_eq : sl = bNULL := by simpa using hnull
      simp only [hnull, ↓reduceIte] at h
      cases lenient
      · simp at h
      · simp only [↓reduceIte] at h
        cases h
        simp [EvalStringToken, hnull_eq]
    · have hnullf : (sl == bNULL) = false := by
        cases hh : (sl == bNULL) <;> simp_all
      have hne : sl ≠ bNULL := by
        intro heq; simp [heq] at hnullf
      simp only [hnullf, Bool.false_eq_true, ↓reduceIte] at h
      cases h
      simp [EvalStringToken, hne]
  · simp only [parseStringElem, Bool.not_true, Bool.false_eq_true, ↓reduceIte] at h ⊢
    cases h
    exact unescapeElement_sound _

private theorem parseStringElem_complete_tok (lenient : Bool) (t : ArrayToken) (v : List UInt8)
    (he : EvalStringToken lenient t v) :
    parseStringElem lenient t.isQuoted (renderToken t) = some v := by
  cases t with
  | unquoted bs =>
    simp only [ArrayToken.isQuoted, renderToken, parseStringElem, Bool.not_false, ↓reduceIte]
    simp only [EvalStringToken] at he
    by_cases hnull : bs = bNULL
    · subst hnull
      simp only [beq_self_eq_true, ↓reduceIte]
      simp only [↓reduceIte] at he
      rcases he with ⟨rfl, rfl⟩
      rfl
    · have hnb : (bs == bNULL) = false := by
        cases h : bs == bNULL
        · rfl
        · exact False.elim (hnull (by simpa using h))
      simp only [hnb, Bool.false_eq_true, ↓reduceIte]
      simp only [hnull, ↓reduceIte] at he
      simp [he]
  | quoted inner =>
    simp only [ArrayToken.isQuoted, parseStringElem, Bool.not_true, Bool.false_eq_true, ↓reduceIte,
      sliceBytes_quoted_render]
    simp only [EvalStringToken] at he
    rw [unescapeElement_complete inner v he]

private theorem parseArrayWith_sound {α : Type}
    (raw : List UInt8) (res : List α)
    (decodeElem : Bool → List UInt8 → Option α)
    (Eval : ArrayToken → α → Prop)
    (hdec : ∀ q sl v, decodeElem q sl = some v →
      Eval (if q then .quoted (sliceBytes sl 1 (sl.length - 1)) else .unquoted sl) v)
    (h : parseArrayWith raw decodeElem = some res) :
    ParseArraySpec Eval raw res := by
  simp only [parseArrayWith] at h
  cases hs : stripBraces raw with
  | none => simp [hs] at h
  | some body =>
    simp only [hs] at h
    by_cases he : body.isEmpty = true
    · have hnil : body = [] := by simpa using he
      simp only [he, ↓reduceIte] at h
      cases h
      exact ⟨body, hs, Or.inl ⟨hnil, rfl⟩⟩
    · have hne_bool : body.isEmpty = false := by
        cases hh : body.isEmpty <;> simp_all
      have hne : body ≠ [] := by
        intro hb; simp [hb] at hne_bool
      simp only [hne_bool, Bool.false_eq_true, ↓reduceIte] at h
      obtain ⟨toks, hbt, hfor⟩ := parseArrayBody_to_tokens body 0 (Nat.zero_le _) decodeElem Eval hdec res h
      simp only [List.drop_zero] at hbt
      exact ⟨body, hs, Or.inr ⟨hne, toks, hbt, hfor⟩⟩

private theorem parseArrayWith_complete {α : Type}
    (raw : List UInt8) (res : List α)
    (decodeElem : Bool → List UInt8 → Option α)
    (Eval : ArrayToken → α → Prop)
    (hdec : ∀ t v, ValidToken t → Eval t v →
      decodeElem t.isQuoted (renderToken t) = some v)
    (hspec : ParseArraySpec Eval raw res) :
    parseArrayWith raw decodeElem = some res := by
  obtain ⟨body, hs, hcases⟩ := hspec
  simp only [parseArrayWith, hs]
  rcases hcases with ⟨rfl, rfl⟩ | ⟨hne, toks, hbt, hfor⟩
  · simp
  · have hnef : body.isEmpty = false := by
      cases body with
      | nil => exact False.elim (hne rfl)
      | cons _ _ => rfl
    simp only [hnef, Bool.false_eq_true, ↓reduceIte]
    exact parseArrayBody_of_tokens body toks res decodeElem Eval hdec hbt hfor

theorem parseArrayLong_sound (raw : List UInt8) (res : List Int)
    (h : parseArrayLong raw = some res) :
    ParseArraySpec (EvalLongToken false) raw res :=
  parseArrayWith_sound raw res (parseLongElem false) (EvalLongToken false)
    (parseLongElem_sound_tok false) h

theorem parseArrayLong_complete (raw : List UInt8) (res : List Int)
    (hspec : ParseArraySpec (EvalLongToken false) raw res) :
    parseArrayLong raw = some res :=
  parseArrayWith_complete raw res (parseLongElem false) (EvalLongToken false)
    (fun _ v _ he => parseLongElem_complete_tok false _ v he) hspec

theorem parseArrayLenientLong_sound (raw : List UInt8) (res : List Int)
    (h : parseArrayLenientLong raw = some res) :
    ParseArraySpec (EvalLongToken true) raw res :=
  parseArrayWith_sound raw res (parseLongElem true) (EvalLongToken true)
    (parseLongElem_sound_tok true) h

theorem parseArrayLenientLong_complete (raw : List UInt8) (res : List Int)
    (hspec : ParseArraySpec (EvalLongToken true) raw res) :
    parseArrayLenientLong raw = some res :=
  parseArrayWith_complete raw res (parseLongElem true) (EvalLongToken true)
    (fun _ v _ he => parseLongElem_complete_tok true _ v he) hspec

theorem parseArrayString_sound (raw : List UInt8) (res : List (List UInt8))
    (h : parseArrayString raw = some res) :
    ParseArraySpec (EvalStringToken false) raw res :=
  parseArrayWith_sound raw res (parseStringElem false) (EvalStringToken false)
    (parseStringElem_sound_tok false) h

theorem parseArrayString_complete (raw : List UInt8) (res : List (List UInt8))
    (hspec : ParseArraySpec (EvalStringToken false) raw res) :
    parseArrayString raw = some res :=
  parseArrayWith_complete raw res (parseStringElem false) (EvalStringToken false)
    (fun _ v _ he => parseStringElem_complete_tok false _ v he) hspec

theorem parseArrayLenientString_sound (raw : List UInt8) (res : List (List UInt8))
    (h : parseArrayLenientString raw = some res) :
    ParseArraySpec (EvalStringToken true) raw res :=
  parseArrayWith_sound raw res (parseStringElem true) (EvalStringToken true)
    (parseStringElem_sound_tok true) h

theorem parseArrayLenientString_complete (raw : List UInt8) (res : List (List UInt8))
    (hspec : ParseArraySpec (EvalStringToken true) raw res) :
    parseArrayLenientString raw = some res :=
  parseArrayWith_complete raw res (parseStringElem true) (EvalStringToken true)
    (fun _ v _ he => parseStringElem_complete_tok true _ v he) hspec

private theorem parseLongSpec_range (text : List UInt8) (v : Int) (h : ParseLongSpec text v) :
    INT64_MIN ≤ v ∧ v ≤ INT64_MAX := by
  cases h with
  | unsigned _ _ _ _ _ _ hr => exact hr
  | plus _ _ _ _ _ hr => exact hr
  | minus _ _ _ _ _ hr => exact hr

private theorem evalLongToken_range (lenient : Bool) (t : ArrayToken) (v : Int)
    (h : EvalLongToken lenient t v) :
    INT64_MIN ≤ v ∧ v ≤ INT64_MAX := by
  cases t with
  | unquoted bs =>
    simp only [EvalLongToken] at h
    by_cases hnull : bs = bNULL
    · simp only [hnull, ↓reduceIte] at h
      rcases h with ⟨_, rfl⟩
      decide
    · simp only [hnull, ↓reduceIte] at h
      exact parseLongSpec_range bs v h
  | quoted inner =>
    obtain ⟨u, _, hp⟩ := h
    exact parseLongSpec_range u v hp

private theorem listRel_evalLong_range (lenient : Bool) (toks : List ArrayToken) (res : List Int)
    (hfor : ListRel (EvalLongToken lenient) toks res) :
    ∀ v ∈ res, INT64_MIN ≤ v ∧ v ≤ INT64_MAX := by
  induction hfor with
  | nil =>
    intro v hv; simp at hv
  | cons hr _ ih =>
    intro v hv
    simp only [List.mem_cons] at hv
    rcases hv with rfl | hv'
    · exact evalLongToken_range lenient _ _ hr
    · exact ih v hv'

theorem parseLong_exact_eval_and_range (text : List UInt8) (v : Int)
    (h : parseLong text = some v) :
    ParseLongSpec text v ∧ INT64_MIN ≤ v ∧ v ≤ INT64_MAX := by
  have hs := parseLong_sound text v h
  exact ⟨hs, parseLongSpec_range text v hs⟩

theorem parseInt32_exact_and_range (text : List UInt8) (v : Int)
    (h : parseInt32 text = some v) :
    ParseLongSpec text v ∧ INT32_MIN ≤ v ∧ v ≤ INT32_MAX := by
  simp only [parseInt32] at h
  cases hl : parseLong text with
  | none => simp [hl] at h
  | some w =>
    simp only [hl] at h
    split at h
    · simp only [Option.some.injEq] at h
      rcases h with rfl
      rename_i hc
      simp only [Bool.and_eq_true, decide_eq_true_eq] at hc
      exact ⟨parseLong_sound text w hl, hc⟩
    · simp at h

theorem parseArrayLong_exact_eval (raw : List UInt8) (res : List Int)
    (h : parseArrayLong raw = some res) :
    ParseArraySpec (EvalLongToken false) raw res ∧
    (∀ v ∈ res, INT64_MIN ≤ v ∧ v ≤ INT64_MAX) := by
  have hs := parseArrayLong_sound raw res h
  refine ⟨hs, ?_⟩
  obtain ⟨_, _, ⟨_, rfl⟩ | ⟨_, toks, _, hfor⟩⟩ := hs
  · intro v hv; simp at hv
  · exact listRel_evalLong_range false toks res hfor

theorem parseArrayLenientLong_exact_eval (raw : List UInt8) (res : List Int)
    (h : parseArrayLenientLong raw = some res) :
    ParseArraySpec (EvalLongToken true) raw res ∧
    (∀ v ∈ res, INT64_MIN ≤ v ∧ v ≤ INT64_MAX) := by
  have hs := parseArrayLenientLong_sound raw res h
  refine ⟨hs, ?_⟩
  obtain ⟨_, _, ⟨_, rfl⟩ | ⟨_, toks, _, hfor⟩⟩ := hs
  · intro v hv; simp at hv
  · exact listRel_evalLong_range true toks res hfor

private theorem evalLongToken_strict_to_lenient (t : ArrayToken) (v : Int)
    (h : EvalLongToken false t v) :
    EvalLongToken true t v := by
  cases t with
  | unquoted bs =>
    simp only [EvalLongToken] at h ⊢
    by_cases hnull : bs = bNULL
    · simp [hnull] at h
    · simpa [hnull] using h
  | quoted inner => exact h

private theorem evalStringToken_strict_to_lenient (t : ArrayToken) (v : List UInt8)
    (h : EvalStringToken false t v) :
    EvalStringToken true t v := by
  cases t with
  | unquoted bs =>
    simp only [EvalStringToken] at h ⊢
    by_cases hnull : bs = bNULL
    · simp [hnull] at h
    · simpa [hnull] using h
  | quoted inner => exact h

private theorem listRel_mono {α β : Type} {R1 R2 : α → β → Prop}
    (himpl : ∀ a b, R1 a b → R2 a b)
    (as : List α) (bs : List β) (h : ListRel R1 as bs) :
    ListRel R2 as bs := by
  induction h with
  | nil => exact ListRel.nil
  | cons r _ ih => exact ListRel.cons (himpl _ _ r) ih

theorem bodyTokens_unique (body : List UInt8) (toks1 toks2 : List ArrayToken)
    (h1 : BodyTokens body toks1) (h2 : BodyTokens body toks2) :
    toks1 = toks2 := by
  let decId : Bool → List UInt8 → Option ArrayToken :=
    fun q sl => some (if q then .quoted (sliceBytes sl 1 (sl.length - 1)) else .unquoted sl)
  have hdec : ∀ t v, ValidToken t → t = v → decId t.isQuoted (renderToken t) = some v := by
    intro t v _ heq
    subst heq
    cases t with
    | quoted inner => simp [decId, ArrayToken.isQuoted, sliceBytes_quoted_render]
    | unquoted bs => simp [decId, ArrayToken.isQuoted, renderToken]
  have hself : ∀ ts : List ArrayToken, ListRel Eq ts ts := by
    intro ts
    induction ts with
    | nil => exact ListRel.nil
    | cons t ts ih => exact ListRel.cons rfl ih
  have p1 := parseArrayBody_of_tokens body toks1 toks1 decId Eq hdec h1 (hself toks1)
  have p2 := parseArrayBody_of_tokens body toks2 toks2 decId Eq hdec h2 (hself toks2)
  rw [p1] at p2
  injection p2

theorem strict_implies_lenient_long (raw : List UInt8) (res : List Int)
    (h : parseArrayLong raw = some res) :
    parseArrayLenientLong raw = some res := by
  obtain ⟨body, hs, ⟨hb, hr⟩ | ⟨hne, toks, hbt, hfor⟩⟩ := parseArrayLong_sound raw res h
  · exact parseArrayLenientLong_complete raw res ⟨body, hs, Or.inl ⟨hb, hr⟩⟩
  · exact parseArrayLenientLong_complete raw res
      ⟨body, hs, Or.inr ⟨hne, toks, hbt,
        listRel_mono evalLongToken_strict_to_lenient toks res hfor⟩⟩

theorem strict_implies_lenient_string (raw : List UInt8) (res : List (List UInt8))
    (h : parseArrayString raw = some res) :
    parseArrayLenientString raw = some res := by
  obtain ⟨body, hs, ⟨hb, hr⟩ | ⟨hne, toks, hbt, hfor⟩⟩ := parseArrayString_sound raw res h
  · exact parseArrayLenientString_complete raw res ⟨body, hs, Or.inl ⟨hb, hr⟩⟩
  · exact parseArrayLenientString_complete raw res
      ⟨body, hs, Or.inr ⟨hne, toks, hbt,
        listRel_mono evalStringToken_strict_to_lenient toks res hfor⟩⟩

theorem strict_rejects_lenient_only_on_bare_null_long
    (raw : List UInt8) (res : List Int)
    (hlen : parseArrayLenientLong raw = some res)
    (hstrict : parseArrayLong raw = none) :
    ∃ body toks, stripBraces raw = some body ∧ BodyTokens body toks ∧
      ArrayToken.unquoted bNULL ∈ toks := by
  obtain ⟨body, hs, ⟨rfl, rfl⟩ | ⟨hne, toks, hbt, hfor⟩⟩ := parseArrayLenientLong_sound raw res hlen
  · have hok : parseArrayLong raw = some [] :=
      parseArrayLong_complete raw [] ⟨[], hs, Or.inl ⟨rfl, rfl⟩⟩
    rw [hok] at hstrict; cases hstrict
  · refine ⟨body, toks, hs, hbt, ?_⟩
    apply Classical.byContradiction
    intro hno_null
    have hfor_strict : ListRel (EvalLongToken false) toks res := by
      clear hs hbt hne hstrict hlen
      induction hfor with
      | nil => exact ListRel.nil
      | @cons t v ts vs hr _ ih =>
        refine ListRel.cons ?_ (ih (fun hm => hno_null (List.mem_cons_of_mem _ hm)))
        cases t with
        | quoted inner => exact hr
        | unquoted bs =>
          simp only [EvalLongToken] at hr ⊢
          by_cases hnull : bs = bNULL
          · exfalso; apply hno_null; rw [hnull]; simp
          · simpa [hnull] using hr
    have hok := parseArrayLong_complete raw res ⟨body, hs, Or.inr ⟨hne, toks, hbt, hfor_strict⟩⟩
    rw [hok] at hstrict; cases hstrict

theorem strict_rejects_lenient_only_on_bare_null_string
    (raw : List UInt8) (res : List (List UInt8))
    (hlen : parseArrayLenientString raw = some res)
    (hstrict : parseArrayString raw = none) :
    ∃ body toks, stripBraces raw = some body ∧ BodyTokens body toks ∧
      ArrayToken.unquoted bNULL ∈ toks := by
  obtain ⟨body, hs, ⟨rfl, rfl⟩ | ⟨hne, toks, hbt, hfor⟩⟩ := parseArrayLenientString_sound raw res hlen
  · have hok : parseArrayString raw = some [] :=
      parseArrayString_complete raw [] ⟨[], hs, Or.inl ⟨rfl, rfl⟩⟩
    rw [hok] at hstrict; cases hstrict
  · refine ⟨body, toks, hs, hbt, ?_⟩
    apply Classical.byContradiction
    intro hno_null
    have hfor_strict : ListRel (EvalStringToken false) toks res := by
      clear hs hbt hne hstrict hlen
      induction hfor with
      | nil => exact ListRel.nil
      | @cons t v ts vs hr _ ih =>
        refine ListRel.cons ?_ (ih (fun hm => hno_null (List.mem_cons_of_mem _ hm)))
        cases t with
        | quoted inner => exact hr
        | unquoted bs =>
          simp only [EvalStringToken] at hr ⊢
          by_cases hnull : bs = bNULL
          · exfalso; apply hno_null; rw [hnull]; simp
          · simpa [hnull] using hr
    have hok := parseArrayString_complete raw res ⟨body, hs, Or.inr ⟨hne, toks, hbt, hfor_strict⟩⟩
    rw [hok] at hstrict; cases hstrict

theorem no_bare_null_strict_eq_lenient_long
    (raw body : List UInt8) (toks : List ArrayToken)
    (hs : stripBraces raw = some body)
    (hbt : BodyTokens body toks)
    (hno_null : ArrayToken.unquoted bNULL ∉ toks) :
    parseArrayLong raw = parseArrayLenientLong raw := by
  cases hlen : parseArrayLenientLong raw with
  | none =>
    cases hst : parseArrayLong raw with
    | none => rfl
    | some res =>
      have hlen' := strict_implies_lenient_long raw res hst
      rw [hlen'] at hlen; cases hlen
  | some res =>
    cases hst : parseArrayLong raw with
    | some res2 =>
      have hlen' := strict_implies_lenient_long raw res2 hst
      rw [hlen] at hlen'; injection hlen' with heq; rw [heq]
    | none =>
      exfalso
      obtain ⟨body2, toks2, hs2, hbt2, hmem2⟩ :=
        strict_rejects_lenient_only_on_bare_null_long raw res hlen hst
      rw [hs] at hs2; injection hs2 with hbeq; subst hbeq
      have htok_eq := bodyTokens_unique body toks toks2 hbt hbt2
      subst htok_eq
      exact hno_null hmem2

theorem no_bare_null_strict_eq_lenient_string
    (raw body : List UInt8) (toks : List ArrayToken)
    (hs : stripBraces raw = some body)
    (hbt : BodyTokens body toks)
    (hno_null : ArrayToken.unquoted bNULL ∉ toks) :
    parseArrayString raw = parseArrayLenientString raw := by
  cases hlen : parseArrayLenientString raw with
  | none =>
    cases hst : parseArrayString raw with
    | none => rfl
    | some res =>
      have hlen' := strict_implies_lenient_string raw res hst
      rw [hlen'] at hlen; cases hlen
  | some res =>
    cases hst : parseArrayString raw with
    | some res2 =>
      have hlen' := strict_implies_lenient_string raw res2 hst
      rw [hlen] at hlen'; injection hlen' with heq; rw [heq]
    | none =>
      exfalso
      obtain ⟨body2, toks2, hs2, hbt2, hmem2⟩ :=
        strict_rejects_lenient_only_on_bare_null_string raw res hlen hst
      rw [hs] at hs2; injection hs2 with hbeq; subst hbeq
      have htok_eq := bodyTokens_unique body toks toks2 hbt hbt2
      subst htok_eq
      exact hno_null hmem2

private theorem getLast?_append_right {α : Type} (l1 l2 : List α) (h : l2 ≠ []) :
    (l1 ++ l2).getLast? = l2.getLast? := by
  induction l1 with
  | nil => rfl
  | cons x xs ih =>
    cases hxs : xs ++ l2 with
    | nil =>
      have : l2 = [] := (List.append_eq_nil_iff.mp hxs).2
      contradiction
    | cons y ys =>
      have h_eq : (x :: xs ++ l2).getLast? = (xs ++ l2).getLast? := by
        simp only [List.cons_append, hxs]
        cases ys <;> rfl
      rw [h_eq, ih]

private theorem getLast?_ne_of_forall {l : List UInt8} (x : UInt8)
    (hall : ∀ b ∈ l, b ≠ x) : l.getLast? ≠ some x := by
  induction l with
  | nil => simp
  | cons a as ih =>
    cases as with
    | nil =>
      intro h
      simp only [List.getLast?_singleton] at h
      injection h with hax
      exact hall a (by simp) hax
    | cons b bs =>
      have ih' := ih (fun c hc => hall c (List.mem_cons_of_mem _ hc))
      simpa using ih'

theorem bodyTokens_no_trailing_comma (body : List UInt8) (toks : List ArrayToken)
    (hbt : BodyTokens body toks) :
    body ≠ [] ∧ body.getLast? ≠ some bComma := by
  induction hbt with
  | single bL bR t hbL hbR hvt hne =>
    have hne_b : bL ++ renderToken t ++ bR ≠ [] := by
      intro h; apply hne
      have h1 := (List.append_eq_nil_iff.mp h).1
      exact (List.append_eq_nil_iff.mp h1).2
    refine ⟨hne_b, ?_⟩
    cases bR with
    | nil =>
      simp only [List.append_nil]
      rw [getLast?_append_right bL (renderToken t) hne]
      cases t with
      | quoted inner =>
        have hlast_q : ((bQuote :: inner) ++ [bQuote]).getLast? = some bQuote := by
          rw [getLast?_append_right (bQuote :: inner) [bQuote] (by simp)]
          rfl
        simp only [renderToken, hlast_q]
        intro hc; injection hc with hqc
        simp [bQuote, bComma] at hqc
      | unquoted bs =>
        simp only [renderToken]
        apply getLast?_ne_of_forall bComma
        intro b hb heq
        have hnd := (hvt b hb).1
        apply hnd; left; exact heq
    | cons br brs =>
      rw [getLast?_append_right (bL ++ renderToken t) (br :: brs) (by simp)]
      apply getLast?_ne_of_forall bComma
      intro b hb heq
      rcases hbR b hb with hsp | htb
      · simp [heq, bComma, bSpace] at hsp
      · simp [heq, bComma, bTab] at htb
  | cons bL bR t restBytes restToks _ _ _ _ ih =>
    refine ⟨by simp, ?_⟩
    have hre : bL ++ renderToken t ++ bR ++ bComma :: restBytes =
        (bL ++ renderToken t ++ bR ++ [bComma]) ++ restBytes := by
      simp [List.append_assoc]
    rw [hre, getLast?_append_right _ restBytes ih.1]
    exact ih.2

theorem parseArrayWith_rejects_malformed_delimiters {α : Type}
    (raw : List UInt8) (decodeElem : Bool → List UInt8 → Option α)
    (hbad : raw.length < 2 ∨ raw.head? ≠ some bLBrace ∨ raw.getLast? ≠ some bRBrace ∨
      (∃ body, stripBraces raw = some body ∧ body ≠ [] ∧ body.getLast? = some bComma)) :
    parseArrayWith raw decodeElem = none := by
  rcases hbad with h1 | h2 | h3 | ⟨body, hs, _, hlast⟩
  · have hs : stripBraces raw = none := by
      have : (raw.length ≥ 2) = false := by simp; omega
      simp [stripBraces, this]
    simp [parseArrayWith, hs]
  · have hs : stripBraces raw = none := by
      have hne : (raw.head? == some bLBrace) = false := by
        cases hh : raw.head? == some bLBrace
        · rfl
        · exact False.elim (h2 (by simpa using hh))
      simp [stripBraces, hne]
    simp [parseArrayWith, hs]
  · have hs : stripBraces raw = none := by
      have hne : (raw.getLast? == some bRBrace) = false := by
        cases hh : raw.getLast? == some bRBrace
        · rfl
        · exact False.elim (h3 (by simpa using hh))
      simp [stripBraces, hne]
    simp [parseArrayWith, hs]
  · cases h : parseArrayWith raw decodeElem with
    | none => rfl
    | some res =>
      exfalso
      obtain ⟨b2, hs2, ⟨rfl, _⟩ | ⟨_, toks, hbt, _⟩⟩ :=
        parseArrayWith_sound raw res decodeElem (fun _ _ => True) (fun _ _ _ _ => trivial) h
      · rw [hs] at hs2; injection hs2 with heq; subst heq; simp at hlast
      · rw [hs] at hs2; injection hs2 with heq; subst heq
        exact (bodyTokens_no_trailing_comma body toks hbt).2 hlast

theorem parseArrayWith_rejects_trailing_comma {α : Type}
    (raw body : List UInt8) (decodeElem : Bool → List UInt8 → Option α)
    (hs : stripBraces raw = some body)
    (hlast : body.getLast? = some bComma) :
    parseArrayWith raw decodeElem = none := by
  cases h : parseArrayWith raw decodeElem with
  | none => rfl
  | some res =>
    exfalso
    obtain ⟨b2, hs2, ⟨rfl, _⟩ | ⟨_, toks, hbt, _⟩⟩ :=
      parseArrayWith_sound raw res decodeElem (fun _ _ => True) (fun _ _ _ _ => trivial) h
    · rw [hs] at hs2; injection hs2 with heq; subst heq; simp at hlast
    · rw [hs] at hs2; injection hs2 with heq; subst heq
      exact (bodyTokens_no_trailing_comma body toks hbt).2 hlast

theorem parseArrayLong_rejects_trailing_comma
    (raw body : List UInt8) (hs : stripBraces raw = some body)
    (hlast : body.getLast? = some bComma) :
    parseArrayLong raw = none :=
  parseArrayWith_rejects_trailing_comma raw body (parseLongElem false) hs hlast

theorem parseArrayString_rejects_trailing_comma
    (raw body : List UInt8) (hs : stripBraces raw = some body)
    (hlast : body.getLast? = some bComma) :
    parseArrayString raw = none :=
  parseArrayWith_rejects_trailing_comma raw body (parseStringElem false) hs hlast

theorem parseArray_rejects_forbidden_unquoted_anywhere {α : Type}
    (raw body : List UInt8) (decodeElem : Bool → List UInt8 → Option α)
    (_hs : stripBraces raw = some body)
    (i k : Nat)
    (hrest : i ≤ body.length ∧ ∃ vs,
      parseArrayWith raw decodeElem = (parseArrayBody body i decodeElem).map (vs ++ ·))
    (hstart : skipBlanks body i < body.length)
    (hnq : body[skipBlanks body i]'hstart ≠ bQuote)
    (hk : k < body.length) (hge : skipBlanks body i ≤ k)
    (hnodelim : ∀ j (hj : j < body.length), skipBlanks body i ≤ j → j < k →
      ¬ IsUnquotedDelim (body[j]'hj))
    (hforb : IsForbiddenUnquoted (body[k]'hk)) :
    parseArrayWith raw decodeElem = none := by
  rcases hrest with ⟨_, vs, heq⟩
  rw [heq]
  have hf := findArrayElement_rejects_forbidden_unquoted body i k hstart hnq hk hge hnodelim hforb
  have hnone : parseArrayBody body i decodeElem = none := by
    unfold parseArrayBody
    rw [hf]
  rw [hnone]
  rfl

theorem parseArray_rejects_unquoted_lbrace {α : Type}
    (raw body : List UInt8) (decodeElem : Bool → List UInt8 → Option α)
    (hs : stripBraces raw = some body)
    (k : Nat) (hk : k < body.length)
    (hstart : skipBlanks body 0 < body.length)
    (hnq : body[skipBlanks body 0]'hstart ≠ bQuote)
    (hge : skipBlanks body 0 ≤ k)
    (hnodelim : ∀ j (hj : j < body.length), skipBlanks body 0 ≤ j → j < k →
      ¬ IsUnquotedDelim (body[j]'hj))
    (hlb : body[k]'hk = bLBrace) :
    parseArrayWith raw decodeElem = none := by
  refine parseArray_rejects_forbidden_unquoted_anywhere raw body decodeElem hs 0 k
    ⟨Nat.zero_le _, [], ?_⟩ hstart hnq hk hge hnodelim (Or.inr (Or.inl hlb))
  simp only [parseArrayWith, hs]
  have hne : body.isEmpty = false := by cases body with | nil => simp at hk | cons _ _ => rfl
  simp [hne]

inductive ValidArrayPrefix {α : Type} (decodeElem : Bool → List UInt8 → Option α) :
    List UInt8 → List α → Prop where
  | nil : ValidArrayPrefix decodeElem [] []
  | step (bL bR : List UInt8) (t : ArrayToken) (v : α) (rest : List UInt8) (vs : List α)
      (hbL : IsBlankList bL)
      (hbR : IsBlankList bR)
      (hvt : ValidToken t)
      (hdec : decodeElem t.isQuoted (renderToken t) = some v)
      (hrest : ValidArrayPrefix decodeElem rest vs) :
      ValidArrayPrefix decodeElem (bL ++ renderToken t ++ bR ++ [bComma] ++ rest) (v :: vs)

private theorem parseArrayBody_prefix_step {α : Type}
    (bL bR tail : List UInt8) (t : ArrayToken) (v : α)
    (decodeElem : Bool → List UInt8 → Option α)
    (hbL : IsBlankList bL) (hbR : IsBlankList bR) (hvt : ValidToken t)
    (hdec : decodeElem t.isQuoted (renderToken t) = some v) :
    parseArrayBody (bL ++ renderToken t ++ bR ++ bComma :: tail) 0 decodeElem =
      (parseArrayBody tail 0 decodeElem).map (v :: ·) := by
  have hf := findArrayElement_on_token_prefix bL bR (bComma :: tail) t hbL hbR hvt (Or.inr ⟨tail, rfl⟩)
  conv => lhs; unfold parseArrayBody
  rw [hf]
  dsimp only
  have hslice : sliceBytes (bL ++ renderToken t ++ bR ++ bComma :: tail)
      (bL.length + (if renderToken t = [] then bR.length else 0))
      (bL.length + (if renderToken t = [] then bR.length else 0) + (renderToken t).length) =
      renderToken t := by
    simp only [sliceBytes]
    split
    · rename_i hrt
      simp [hrt]
    · have heq : bL ++ renderToken t ++ bR ++ bComma :: tail =
          bL ++ (renderToken t ++ (bR ++ bComma :: tail)) := by
        simp [List.append_assoc]
      simp only [Nat.add_zero]
      rw [heq, List.drop_left' rfl]
      have hsub : bL.length + (renderToken t).length - bL.length = (renderToken t).length := by omega
      rw [hsub, List.take_left' rfl]
  rw [hslice, hdec]
  dsimp only
  have hcomm_nb : ¬ IsBlankByte bComma := by
    rintro (h | h) <;> simp [bComma, bSpace, bTab] at h
  have hnext_eq : skipBlanks (bL ++ renderToken t ++ bR ++ bComma :: tail)
      (bL.length + (if renderToken t = [] then bR.length else 0) + (renderToken t).length) =
      bL.length + (renderToken t).length + bR.length := by
    apply skipBlanks_complete
    simp only [SkipBlanksSpec]
    have hnotge : ¬ (bL.length + (if renderToken t = [] then bR.length else 0) + (renderToken t).length ≥
        (bL ++ renderToken t ++ bR ++ bComma :: tail).length) := by
      split <;> simp [*] <;> omega
    simp only [hnotge, ↓reduceIte]
    split
    · rename_i hrt
      simp only [hrt, List.length_nil, Nat.add_zero]
      refine ⟨Nat.le_refl _, by simp, ?_, ?_⟩
      · intro k _ h1 h2; omega
      · intro hj
        have hj' : (bL ++ bR).length < ((bL ++ bR) ++ bComma :: tail).length := by
          simp [List.length_append]
        have hget_eq := list_getElem_congr
          (by simp : bL ++ [] ++ bR ++ bComma :: tail = (bL ++ bR) ++ bComma :: tail)
          (by simp [List.length_append] : bL.length + bR.length = (bL ++ bR).length)
          hj hj'
        rw [hget_eq, List.getElem_append_right (Nat.le_refl _)]
        simp [hcomm_nb]
    · rename_i hrt
      refine ⟨by omega,
        by simp only [List.length_append, List.length_cons]; omega, ?_, ?_⟩
      · intro k hk hk1 hk2
        have hk' : k < ((bL ++ renderToken t) ++ (bR ++ bComma :: tail)).length := by
          simpa [List.append_assoc] using hk
        have hget_eq := list_getElem_congr
          (by simp [List.append_assoc] :
            bL ++ renderToken t ++ bR ++ bComma :: tail = (bL ++ renderToken t) ++ (bR ++ bComma :: tail))
          rfl hk hk'
        rw [hget_eq, List.getElem_append_right (by simp only [List.length_append]; omega)]
        have hk_br : k - (bL ++ renderToken t).length < bR.length := by
          simp only [List.length_append]; omega
        rw [List.getElem_append_left hk_br]
        exact hbR _ (List.getElem_mem hk_br)
      · intro hj
        have hj' : (bL ++ renderToken t ++ bR).length <
            ((bL ++ renderToken t ++ bR) ++ bComma :: tail).length := by
          simp [List.length_append]
        have hget_eq := list_getElem_congr
          rfl
          (by simp [List.length_append, Nat.add_assoc] :
            bL.length + (renderToken t).length + bR.length = (bL ++ renderToken t ++ bR).length)
          hj hj'
        rw [hget_eq, List.getElem_append_right (Nat.le_refl _)]
        simp [hcomm_nb]
  have hlt : skipBlanks (bL ++ renderToken t ++ bR ++ bComma :: tail)
      (bL.length + (if renderToken t = [] then bR.length else 0) + (renderToken t).length) <
      (bL ++ renderToken t ++ bR ++ bComma :: tail).length := by
    rw [hnext_eq]; simp only [List.length_append, List.length_cons]; omega
  rw [dite_eq_left hlt]
  have hcomma_at : (bL ++ renderToken t ++ bR ++ bComma :: tail)[
      skipBlanks (bL ++ renderToken t ++ bR ++ bComma :: tail)
        (bL.length + (if renderToken t = [] then bR.length else 0) + (renderToken t).length)]'hlt =
      bComma := by
    have hlt' : (bL ++ renderToken t ++ bR).length <
        ((bL ++ renderToken t ++ bR) ++ bComma :: tail).length := by
      simp
    have hget_eq := list_getElem_congr
      rfl
      (by rw [hnext_eq]; simp [List.length_append, Nat.add_assoc] :
        skipBlanks (bL ++ renderToken t ++ bR ++ bComma :: tail)
          (bL.length + (if renderToken t = [] then bR.length else 0) + (renderToken t).length) =
        (bL ++ renderToken t ++ bR).length)
      hlt hlt'
    rw [hget_eq, List.getElem_append_right (Nat.le_refl _)]
    simp
  simp only [hcomma_at, beq_self_eq_true, ↓reduceIte]
  have hrest_idx : skipBlanks (bL ++ renderToken t ++ bR ++ bComma :: tail)
      (bL.length + (if renderToken t = [] then bR.length else 0) + (renderToken t).length) + 1 =
      (bL ++ renderToken t ++ bR ++ [bComma]).length := by
    rw [hnext_eq]; simp; omega
  rw [hrest_idx]
  have hre : bL ++ renderToken t ++ bR ++ bComma :: tail =
      (bL ++ renderToken t ++ bR ++ [bComma]) ++ tail := by
    simp [List.append_assoc]
  rw [hre]
  have hshift := parseArrayBody_append_shift (bL ++ renderToken t ++ bR ++ [bComma]) tail 0 decodeElem
  simp only [Nat.add_zero] at hshift
  rw [hshift]
  cases hpt : parseArrayBody tail 0 decodeElem <;> simp

private theorem dropLast_snoc {α : Type} (l : List α) (x : α) :
    (l ++ [x]).dropLast = l := by
  induction l with
  | nil => rfl
  | cons a as ih =>
    simp [List.dropLast_cons_of_ne_nil, ih]

private theorem stripBraces_wrapped (body : List UInt8) :
    stripBraces ([bLBrace] ++ body ++ [bRBrace]) = some body := by
  simp only [stripBraces]
  have hlen : ([bLBrace] ++ body ++ [bRBrace]).length ≥ 2 := by simp
  have hhd : ([bLBrace] ++ body ++ [bRBrace]).head? = some bLBrace := rfl
  have hgl : ([bLBrace] ++ body ++ [bRBrace]).getLast? = some bRBrace := by
    have : [bLBrace] ++ body ++ [bRBrace] = ([bLBrace] ++ body) ++ [bRBrace] := rfl
    rw [this, getLast?_append_right _ [bRBrace] (by simp)]
    rfl
  have hite : (([bLBrace] ++ body ++ [bRBrace]).length ≥ 2 &&
      ([bLBrace] ++ body ++ [bRBrace]).head? == some bLBrace &&
      ([bLBrace] ++ body ++ [bRBrace]).getLast? == some bRBrace) = true := by
    rw [hhd, hgl]
    simp
  have hdrop : (([bLBrace] ++ body ++ [bRBrace]).drop 1).dropLast = body := by
    have h1 : ([bLBrace] ++ body ++ [bRBrace]).drop 1 = body ++ [bRBrace] := rfl
    rw [h1, dropLast_snoc]
  rw [ite_eq_left hite, hdrop]

private theorem parseArrayBody_validPrefix {α : Type}
    (decodeElem : Bool → List UInt8 → Option α)
    (pfx rest : List UInt8) (vs : List α)
    (hp : ValidArrayPrefix decodeElem pfx vs) :
    parseArrayBody (pfx ++ rest) 0 decodeElem = (parseArrayBody rest 0 decodeElem).map (vs ++ ·) := by
  induction hp generalizing rest with
  | nil => simp
  | @step bL bR t v rp vs' hbL hbR hvt hdec _ ih =>
    have hassoc : (bL ++ renderToken t ++ bR ++ [bComma] ++ rp) ++ rest =
        bL ++ renderToken t ++ bR ++ bComma :: (rp ++ rest) := by
      simp [List.append_assoc]
    rw [hassoc, parseArrayBody_prefix_step bL bR (rp ++ rest) t v decodeElem hbL hbR hvt hdec, ih]
    cases parseArrayBody rest 0 decodeElem <;> simp

theorem parseArray_rejects_forbidden_unquoted_at_elem {α : Type}
    (decodeElem : Bool → List UInt8 → Option α)
    (pfx rest : List UInt8) (vs : List α)
    (hp : ValidArrayPrefix decodeElem pfx vs)
    (k : Nat) (hk : k < rest.length)
    (hstart : skipBlanks rest 0 < rest.length)
    (hnq : rest[skipBlanks rest 0]'hstart ≠ bQuote)
    (hge : skipBlanks rest 0 ≤ k)
    (hnodelim : ∀ j (hj : j < rest.length), skipBlanks rest 0 ≤ j → j < k →
      ¬ IsUnquotedDelim (rest[j]'hj))
    (hforb : IsForbiddenUnquoted (rest[k]'hk)) :
    parseArrayWith ([bLBrace] ++ (pfx ++ rest) ++ [bRBrace]) decodeElem = none := by
  have hs := stripBraces_wrapped (pfx ++ rest)
  have hne : (pfx ++ rest).isEmpty = false := by
    cases hpr : pfx ++ rest with
    | nil =>
      have hlen := congrArg List.length hpr
      simp only [List.length_append, List.length_nil] at hlen
      omega
    | cons _ _ => rfl
  have hf := findArrayElement_rejects_forbidden_unquoted rest 0 k hstart hnq hk hge hnodelim hforb
  have hnone : parseArrayBody rest 0 decodeElem = none := by
    unfold parseArrayBody; rw [hf]
  simp only [parseArrayWith, hs, hne, Bool.false_eq_true, ↓reduceIte]
  rw [parseArrayBody_validPrefix decodeElem pfx rest vs hp, hnone]
  rfl

theorem parseArray_rejects_trailing_junk_after_quoted_at_elem {α : Type}
    (decodeElem : Bool → List UInt8 → Option α)
    (pfx rest : List UInt8) (vs : List α)
    (hp : ValidArrayPrefix decodeElem pfx vs)
    (elem : ArrayElement)
    (hf : findArrayElement rest 0 = some elem)
    (hnext : skipBlanks rest elem.endPos < rest.length)
    (hneComma : rest[skipBlanks rest elem.endPos]'hnext ≠ bComma) :
    parseArrayWith ([bLBrace] ++ (pfx ++ rest) ++ [bRBrace]) decodeElem = none := by
  have hs := stripBraces_wrapped (pfx ++ rest)
  have hfb := findArrayElement_bounds rest 0 elem hf
  have hne : (pfx ++ rest).isEmpty = false := by
    cases hpr : pfx ++ rest with
    | nil =>
      have hlen := congrArg List.length hpr
      simp only [List.length_append, List.length_nil] at hlen
      omega
    | cons _ _ => rfl
  have hnb : (rest[skipBlanks rest elem.endPos]'hnext == bComma) = false := beq_false_of_ne hneComma
  have hnone : parseArrayBody rest 0 decodeElem = none := by
    unfold parseArrayBody
    rw [hf]
    dsimp only
    cases decodeElem elem.quoted (sliceBytes rest elem.start elem.endPos) with
    | none => rfl
    | some _ => simp [dite_eq_left hnext, hnb]
  simp only [parseArrayWith, hs, hne, Bool.false_eq_true, ↓reduceIte]
  rw [parseArrayBody_validPrefix decodeElem pfx rest vs hp, hnone]
  rfl

theorem parseArray_quoted_null_long_rejected_anywhere
    (raw body : List UInt8) (toks : List ArrayToken) (lenient : Bool)
    (hs : stripBraces raw = some body)
    (hbt : BodyTokens body toks)
    (hm : ArrayToken.quoted bNULL ∈ toks) :
    parseArrayWith raw (parseLongElem lenient) = none := by
  cases h : parseArrayWith raw (parseLongElem lenient) with
  | none => rfl
  | some res =>
    exfalso
    obtain ⟨b2, hs2, hcases⟩ := parseArrayWith_sound raw res _ (EvalLongToken lenient)
      (parseLongElem_sound_tok lenient) h
    rw [hs] at hs2; injection hs2 with heq; subst heq
    rcases hcases with ⟨rfl, _⟩ | ⟨_, toks2, hbt2, hfor⟩
    · exact False.elim ((bodyTokens_no_trailing_comma [] toks hbt).1 rfl)
    · have hu := bodyTokens_unique body toks toks2 hbt hbt2
      subst hu
      have hfail : ∀ ts rs, ListRel (EvalLongToken lenient) ts rs →
          ArrayToken.quoted bNULL ∈ ts → False := by
        intro ts rs hlr hmem
        induction hlr with
        | nil => simp at hmem
        | @cons t v ts' rs' ht _ ih =>
          rcases List.mem_cons.mp hmem with rfl | htail
          · obtain ⟨u, hu_esc, hp⟩ := ht
            have hu_spec : UnescapeSpec bNULL bNULL :=
              UnescapeSpec.plain _ _ _ (by decide) <|
              UnescapeSpec.plain _ _ _ (by decide) <|
              UnescapeSpec.plain _ _ _ (by decide) <|
              UnescapeSpec.plain _ _ _ (by decide) UnescapeSpec.nil
            have hue := (unescapeElement_complete _ _ hu_esc).symm.trans
              (unescapeElement_complete _ _ hu_spec)
            rw [hue] at hp
            cases hp with
            | unsigned _ _ _ hd _ _ _ => exact absurd hd (by decide)
          · exact ih htail
      exact hfail toks res hfor hm

theorem parseArray_quoted_null_string_preserved_anywhere
    (t : ArrayToken) (ht : t = .quoted bNULL) :
    EvalStringToken false t bNULL ∧ EvalStringToken true t bNULL := by
  subst ht
  have hesc : UnescapeSpec bNULL bNULL :=
    UnescapeSpec.plain _ _ _ (by decide) <|
    UnescapeSpec.plain _ _ _ (by decide) <|
    UnescapeSpec.plain _ _ _ (by decide) <|
    UnescapeSpec.plain _ _ _ (by decide) UnescapeSpec.nil
  exact ⟨hesc, hesc⟩

private theorem unescapeElementMode_len (text : List UInt8) (w : Bool) :
    (unescapeElementMode text w).1 = unescapeLen text := by
  match text with
  | [] => simp [unescapeElementMode, unescapeLen]
  | b :: bs =>
    unfold unescapeElementMode unescapeLen
    by_cases hbb : (b != bBackslash) = true
    · simp only [hbb, ↓reduceIte]
      have ih := unescapeElementMode_len bs w
      omega
    · simp only [hbb, Bool.false_eq_true, ↓reduceIte]
      cases bs with
      | nil => simp
      | cons c cs =>
        cases hcu : ctrlUnescapeByte c with
        | some u =>
          simp only [hcu]
          have ih := unescapeElementMode_len cs w
          omega
        | none =>
          simp only [hcu]
          by_cases hod : isOdigitByte c = true
          · simp only [hod, ↓reduceIte]
            cases cs with
            | nil => simp
            | cons c1 csRest =>
              cases csRest with
              | nil =>
                by_cases ho1 : isOdigitByte c1 = true
                · simp [ho1, unescapeElementMode]
                · simp only [ho1, Bool.false_eq_true, ↓reduceIte]
                  have ih := unescapeElementMode_len [c1] w
                  omega
              | cons c2 cs' =>
                by_cases ho12 : (isOdigitByte c1 && isOdigitByte c2) = true
                · have ho12' : isOdigitByte c1 = true ∧ isOdigitByte c2 = true := by
                    simpa [Bool.and_eq_true] using ho12
                  simp only [ho12'.1, ho12'.2, Bool.true_and, ↓reduceIte]
                  have ih := unescapeElementMode_len cs' w
                  omega
                · by_cases ho1 : isOdigitByte c1 = true
                  · have ho2 : isOdigitByte c2 = false := by
                      cases h2 : isOdigitByte c2 <;> simp_all
                    simp only [ho1, ho2, Bool.true_and, Bool.false_eq_true, ↓reduceIte]
                    have ih := unescapeElementMode_len (c2 :: cs') w
                    omega
                  · simp only [ho1, Bool.false_and, Bool.false_eq_true, ↓reduceIte]
                    have ih := unescapeElementMode_len (c1 :: c2 :: cs') w
                    omega
          · simp only [hod, Bool.false_eq_true, ↓reduceIte]
            have ih := unescapeElementMode_len cs w
            omega
termination_by text.length

private theorem unescapeElementMode_bytes (text : List UInt8) :
    (unescapeElementMode text true).2 = unescapeElement text := by
  match text with
  | [] => simp [unescapeElementMode, unescapeElement]
  | b :: bs =>
    unfold unescapeElementMode unescapeElement
    by_cases hbb : (b != bBackslash) = true
    · simp only [hbb, ↓reduceIte]
      have ih := unescapeElementMode_bytes bs
      rw [ih]
    · simp only [hbb, Bool.false_eq_true, ↓reduceIte]
      cases bs with
      | nil => simp
      | cons c cs =>
        cases hcu : ctrlUnescapeByte c with
        | some u =>
          simp only [hcu]
          have ih := unescapeElementMode_bytes cs
          rw [ih]
        | none =>
          simp only [hcu]
          by_cases hod : isOdigitByte c = true
          · simp only [hod, ↓reduceIte]
            cases cs with
            | nil => simp
            | cons c1 csRest =>
              cases csRest with
              | nil =>
                by_cases ho1 : isOdigitByte c1 = true
                · simp [ho1, unescapeElementMode, unescapeElement]
                · simp only [ho1, Bool.false_eq_true, ↓reduceIte]
                  have ih := unescapeElementMode_bytes [c1]
                  rw [ih]
              | cons c2 cs' =>
                by_cases ho12 : (isOdigitByte c1 && isOdigitByte c2) = true
                · have ho12' : isOdigitByte c1 = true ∧ isOdigitByte c2 = true := by
                    simpa [Bool.and_eq_true] using ho12
                  simp only [ho12'.1, ho12'.2, Bool.true_and, ↓reduceIte]
                  have ih := unescapeElementMode_bytes cs'
                  rw [ih]
                · by_cases ho1 : isOdigitByte c1 = true
                  · have ho2 : isOdigitByte c2 = false := by
                      cases h2 : isOdigitByte c2 <;> simp_all
                    simp only [ho1, ho2, Bool.true_and, Bool.false_eq_true, ↓reduceIte]
                    have ih := unescapeElementMode_bytes (c2 :: cs')
                    rw [ih]
                  · simp only [ho1, Bool.false_and, Bool.false_eq_true, ↓reduceIte]
                    have ih := unescapeElementMode_bytes (c1 :: c2 :: cs')
                    rw [ih]
          · simp only [hod, Bool.false_eq_true, ↓reduceIte]
            have ih := unescapeElementMode_bytes cs
            rw [ih]
termination_by text.length

theorem unescapeElementMode_two_pass (text : List UInt8) :
    (unescapeElementMode text false).1 = unescapeLen text ∧
    (unescapeElementMode text true).1 = (unescapeElement text).length ∧
    (unescapeElementMode text true).2 = unescapeElement text := by
  refine ⟨unescapeElementMode_len text false, ?_, unescapeElementMode_bytes text⟩
  rw [unescapeElementMode_len text true, unescapeLen_eq_length text]

theorem unescapeElement_octal3_mod256 (c c1 c2 : UInt8) (rest : List UInt8)
    (hc : isOdigitByte c = true) (hc1 : isOdigitByte c1 = true) (hc2 : isOdigitByte c2 = true) :
    unescapeElement (bBackslash :: c :: c1 :: c2 :: rest) =
      UInt8.ofNat ((octDigitVal c * 64 + octDigitVal c1 * 8 + octDigitVal c2) % 256) ::
        unescapeElement rest := by
  have hnc := ctrlUnescapeByte_of_isOdigit c hc
  conv => lhs; unfold unescapeElement
  simp [hnc, hc, hc1, hc2]

theorem unescapeElement_octal_overflow_and_nul_examples :
    unescapeElement [bBackslash, 52, 48, 48] = [0] ∧
    unescapeElement [bBackslash, 55, 55, 55] = [255] ∧
    zstrPrefix (unescapeElement [bBackslash, 52, 48, 48, 97, 98, 99, 100]) = [] := by
  have h400 : unescapeElement [bBackslash, 52, 48, 48] = [0] := by
    rw [unescapeElement_octal3_mod256 52 48 48 [] (by decide) (by decide) (by decide)]
    rw [unescapeElement]
    rfl
  have h777 : unescapeElement [bBackslash, 55, 55, 55] = [255] := by
    rw [unescapeElement_octal3_mod256 55 55 55 [] (by decide) (by decide) (by decide)]
    rw [unescapeElement]
    rfl
  have hnul : zstrPrefix (unescapeElement [bBackslash, 52, 48, 48, 97, 98, 99, 100]) = [] := by
    rw [unescapeElement_octal3_mod256 52 48 48 [97, 98, 99, 100] (by decide) (by decide) (by decide)]
    have hval : UInt8.ofNat ((octDigitVal 52 * 64 + octDigitVal 48 * 8 + octDigitVal 48) % 256) = 0 := by decide
    rw [hval]
    rfl
  exact ⟨h400, h777, hnul⟩

theorem zstrPrefix_truncates_at_nul (pfx rest : List UInt8)
    (hpfx : ∀ b ∈ pfx, b ≠ 0) :
    zstrPrefix (pfx ++ 0 :: rest) = pfx := by
  induction pfx with
  | nil => simp [zstrPrefix]
  | cons b bs ih =>
    have hb : b ≠ 0 := hpfx b List.mem_cons_self
    have hb0 : (b == 0) = false := beq_false_of_ne hb
    simp [zstrPrefix, hb0, ih (fun x hx => hpfx x (List.mem_cons_of_mem _ hx))]

theorem unescapeElement_unknown_escape (c : UInt8) (rest : List UInt8)
    (hnc : ctrlUnescapeByte c = none) (hno : isOdigitByte c = false) :
    unescapeElement (bBackslash :: c :: rest) = c :: unescapeElement rest := by
  conv => lhs; unfold unescapeElement
  simp [hnc, hno]

theorem parseArrayBool_accepts_invalid_word_as_false :
    parseArrayBool [bLBrace, 109, 97, 121, 98, 101, bRBrace] = some [false] ∧
    (∀ (bs : List UInt8), bs ≠ [] → bs ≠ bNULL →
      ValidUnquotedBytes bs → bs ≠ bLitT → bs ≠ bLitTrue → bs ≠ bLitOne →
      parseArrayBool ([bLBrace] ++ bs ++ [bRBrace]) = some [false]) := by
  have hgen : ∀ (bs : List UInt8), bs ≠ [] → bs ≠ bNULL →
      ValidUnquotedBytes bs → bs ≠ bLitT → bs ≠ bLitTrue → bs ≠ bLitOne →
      parseArrayBool ([bLBrace] ++ bs ++ [bRBrace]) = some [false] := by
    intro bs hne hnull hvb ht htrue h1
    have hbt : BodyTokens bs [.unquoted bs] := by
      simpa [renderToken] using
        BodyTokens.single [] [] (.unquoted bs) (fun _ h => by simp at h) (fun _ h => by simp at h) hvb hne
    have hsb := stripBraces_wrapped bs
    have hne_b : bs.isEmpty = false := by cases bs with | nil => contradiction | cons _ _ => rfl
    have heq : parseArrayBool ([bLBrace] ++ bs ++ [bRBrace]) =
        parseArrayBody bs 0 (parseBoolElem false) := by
      rw [parseArrayBool, parseArrayWith, hsb]
      simp [hne_b]
    rw [heq]
    refine parseArrayBody_of_tokens bs [.unquoted bs] [false] (parseBoolElem false)
      (fun t b => match t with
        | .unquoted u => u ≠ bNULL ∧ b = convertBoolElem u
        | .quoted inner => b = convertBoolElem (unescapeElement inner))
      (fun t v _ hr => by
        cases t with
        | unquoted u =>
          rcases hr with ⟨hnu, rfl⟩
          have hnb : (u == bNULL) = false := beq_false_of_ne hnu
          simp [ArrayToken.isQuoted, renderToken, parseBoolElem, hnb]
        | quoted inner =>
          simp [ArrayToken.isQuoted, parseBoolElem, sliceBytes_quoted_render, hr])
      hbt
      (ListRel.cons ⟨hnull, by simp [convertBoolElem, beq_false_of_ne ht, beq_false_of_ne htrue, beq_false_of_ne h1]⟩ ListRel.nil)
  refine ⟨?_, hgen⟩
  exact hgen [109, 97, 121, 98, 101] (by decide) (by decide)
    (fun b hb => by
      simp only [List.mem_cons, List.not_mem_nil, or_false] at hb
      rcases hb with rfl | rfl | rfl | rfl | rfl <;>
        simp [IsUnquotedDelim, IsForbiddenUnquoted, bComma, bSpace, bTab, bQuote, bLBrace, bBackslash, bRBrace])
    (by decide) (by decide) (by decide)

theorem empty_unquoted_before_comma_string_vs_long :
    parseArrayString [bLBrace, bComma, 97, bRBrace] = some [[], [97]] ∧
    (∀ raw body toks lenient, stripBraces raw = some body → BodyTokens body toks →
      ArrayToken.unquoted [] ∈ toks → parseArrayWith raw (parseLongElem lenient) = none) := by
  refine ⟨?_, ?_⟩
  · apply parseArrayString_complete
    refine ⟨[bComma, 97], rfl, Or.inr ⟨by decide, [.unquoted [], .unquoted [97]], ?_, ?_⟩⟩
    · exact BodyTokens.cons [] [] (.unquoted []) [97] [.unquoted [97]]
        (fun _ h => by simp at h) (fun _ h => by simp at h)
        (fun _ h => by simp at h)
        (BodyTokens.single [] [] (.unquoted [97]) (fun _ h => by simp at h) (fun _ h => by simp at h)
          (fun b hb => by
            simp at hb; subst hb
            simp [IsUnquotedDelim, IsForbiddenUnquoted, bComma, bSpace, bTab, bQuote, bLBrace, bBackslash, bRBrace]) (by decide))
    · exact ListRel.cons (by simp [EvalStringToken, bNULL])
        (ListRel.cons (by simp [EvalStringToken, bNULL]) ListRel.nil)
  · intro raw body toks lenient hs hbt hm
    cases h : parseArrayWith raw (parseLongElem lenient) with
    | none => rfl
    | some res =>
      exfalso
      obtain ⟨b2, hs2, hcases⟩ := parseArrayWith_sound raw res _ (EvalLongToken lenient)
        (parseLongElem_sound_tok lenient) h
      rw [hs] at hs2; injection hs2 with heq; subst heq
      rcases hcases with ⟨rfl, _⟩ | ⟨_, toks2, hbt2, hfor⟩
      · exact False.elim ((bodyTokens_no_trailing_comma [] toks hbt).1 rfl)
      · have hu := bodyTokens_unique body toks toks2 hbt hbt2
        subst hu
        have hfail : ∀ ts rs, ListRel (EvalLongToken lenient) ts rs →
            ArrayToken.quoted [] = ArrayToken.unquoted [] ∨ ArrayToken.unquoted [] ∈ ts → False := by
          intro ts rs hlr hor
          rcases hor with hq | hmem
          · cases hq
          · induction hlr with
            | nil => simp at hmem
            | @cons t v ts' rs' ht _ ih =>
              rcases List.mem_cons.mp hmem with rfl | htail
              · have hneNull : [] ≠ bNULL := by decide
                simp only [EvalLongToken, hneNull, ↓reduceIte] at ht
                cases ht
              · exact ih htail
        exact hfail toks res hfor (Or.inr hm)

private theorem findArrayElement_of_ge (s : List UInt8) (atPos : Nat) (hge : atPos ≥ s.length) :
    findArrayElement s atPos = none := by
  unfold findArrayElement
  have _hsb := skipBlanks_ge s atPos
  dsimp only
  split
  · omega
  · rfl

private theorem countAndCheckBody_pass1_aux {α : Type}
    (lenient : Bool)
    (decodeCheck : List UInt8 → Bool)
    (decodeElem : Bool → List UInt8 → Option α)
    (hagree : ∀ sl, sl ≠ bNULL → (decodeCheck sl = true ↔ (decodeElem false sl).isSome))
    (hnullStrict : ∀ sl, sl = bNULL → decodeElem false sl = none) :
    ∀ n body i cnt res,
      body.length - i ≤ n →
      parseArrayBody body i decodeElem = some res →
      countAndCheckBody body i cnt lenient true decodeCheck = some (cnt + res.length) := by
  intro n
  induction n with
  | zero =>
    intro body i cnt res hle hbody
    have hge : i ≥ body.length := by omega
    have hf := findArrayElement_of_ge body i hge
    unfold parseArrayBody at hbody
    rw [hf] at hbody
    cases hbody
  | succ n ih =>
    intro body i cnt res hle hbody
    unfold parseArrayBody at hbody
    unfold countAndCheckBody
    rcases hf : findArrayElement body i with _ | elem
    · rw [hf] at hbody; cases hbody
    · rw [hf] at hbody
      dsimp only at hbody ⊢
      have hdec_some : (decodeElem elem.quoted (sliceBytes body elem.start elem.endPos)).isSome = true := by
        cases hd : decodeElem elem.quoted (sliceBytes body elem.start elem.endPos)
        · rw [hd] at hbody; cases hbody
        · simp
      have hchecked :
          (if elem.quoted = true then true
            else if (sliceBytes body elem.start elem.endPos == bNULL) = true then lenient
            else decodeCheck (sliceBytes body elem.start elem.endPos)) = true := by
        cases hq : elem.quoted
        · simp only [Bool.false_eq_true, ↓reduceIte]
          by_cases hnull : (sliceBytes body elem.start elem.endPos == bNULL) = true
          · have hnulleq : sliceBytes body elem.start elem.endPos = bNULL := by simpa using hnull
            cases hl : lenient
            · exfalso
              have hnone := hnullStrict _ hnulleq
              simp only [hq] at hdec_some
              rw [hnone] at hdec_some
              simp at hdec_some
            · simp [hnull]
          · have hne : sliceBytes body elem.start elem.endPos ≠ bNULL := by
              intro heq; apply hnull; simp [heq]
            simp only [hnull, Bool.false_eq_true, ↓reduceIte]
            simp only [hq] at hdec_some
            exact (hagree _ hne).mpr hdec_some
        · simp
      have hnotchecked :
          (!(if elem.quoted = true then true
              else if (sliceBytes body elem.start elem.endPos == bNULL) = true then lenient
              else decodeCheck (sliceBytes body elem.start elem.endPos))) = false := by
        rw [hchecked]; rfl
      simp only [hnotchecked, Bool.false_eq_true, ↓reduceIte]
      cases hdecEq : decodeElem elem.quoted (sliceBytes body elem.start elem.endPos) with
      | none => rw [hdecEq] at hbody; cases hbody
      | some v =>
        rw [hdecEq] at hbody
        dsimp only at hbody
        by_cases hlt : skipBlanks body elem.endPos < body.length
        · rw [dite_eq_left hlt] at hbody ⊢
          by_cases hcom : (body[skipBlanks body elem.endPos]'hlt == bComma) = true
          · simp only [hcom, ↓reduceIte] at hbody ⊢
            cases hrest : parseArrayBody body (skipBlanks body elem.endPos + 1) decodeElem with
            | none => rw [hrest] at hbody; cases hbody
            | some rest =>
              rw [hrest] at hbody
              simp only [Option.some.injEq] at hbody
              subst hbody
              have _hfb := findArrayElement_bounds body i elem hf
              have _hsb := skipBlanks_ge body elem.endPos
              have hih := ih body (skipBlanks body elem.endPos + 1) (cnt + 1) rest (by omega) hrest
              rw [hih]
              simp only [List.length_cons, Option.some.injEq]
              omega
          · simp [hcom] at hbody
        · rw [dite_eq_right hlt] at hbody ⊢
          simp only [Option.some.injEq] at hbody
          subst hbody
          rfl

theorem countAndCheckBody_pass1_sound {α : Type}
    (body : List UInt8) (i cnt : Nat) (lenient : Bool)
    (decodeCheck : List UInt8 → Bool)
    (decodeElem : Bool → List UInt8 → Option α)
    (hagree : ∀ sl, sl ≠ bNULL → (decodeCheck sl = true ↔ (decodeElem false sl).isSome))
    (hnullStrict : ∀ sl, sl = bNULL → decodeElem false sl = none)
    (res : List α) (hbody : parseArrayBody body i decodeElem = some res) :
    countAndCheckBody body i cnt lenient true decodeCheck = some (cnt + res.length) :=
  countAndCheckBody_pass1_aux lenient decodeCheck decodeElem hagree hnullStrict
    (body.length - i) body i cnt res (Nat.le_refl _) hbody

theorem parseArrayPolicy_eq_parseArrayWith {α : Type} (raw : List UInt8) (lenient : Bool)
    (decodeCheck : List UInt8 → Bool) (decodeElem : Bool → List UInt8 → Option α)
    (hagree : ∀ sl, sl ≠ bNULL → (decodeCheck sl = true ↔ (decodeElem false sl).isSome))
    (hnullStrict : ∀ sl, sl = bNULL → decodeElem false sl = none) :
    parseArrayPolicy raw lenient true decodeCheck decodeElem = parseArrayWith raw decodeElem := by
  simp only [parseArrayPolicy, parseArrayWith]
  cases stripBraces raw with
  | none => rfl
  | some body =>
    dsimp only
    by_cases he : body.isEmpty = true
    · simp [he]
    · simp only [he, Bool.false_eq_true, ↓reduceIte]
      cases hb : parseArrayBody body 0 decodeElem with
      | none =>
        cases countAndCheckBody body 0 0 lenient true decodeCheck <;> rfl
      | some res =>
        rw [countAndCheckBody_pass1_sound body 0 0 lenient decodeCheck decodeElem hagree hnullStrict res hb]

theorem checkArrayElement_unquoted_safe {α : Type}
    (body : List UInt8) (i endPos : Nat) (lenient : Bool)
    (decodeCheck : List UInt8 → Bool) (decodeElem : Bool → List UInt8 → Option α)
    (hagree : ∀ sl, sl ≠ bNULL → (decodeCheck sl = true → (decodeElem false sl).isSome))
    (hnullLen : ∀ sl, sl = bNULL → (decodeElem true sl).isSome)
    (hchk : checkArrayElement body i lenient true decodeCheck = some endPos)
    (elem : ArrayElement) (hf : findArrayElement body i = some elem) (hunq : elem.quoted = false) :
    (decodeElem false (sliceBytes body elem.start elem.endPos)).isSome ∨
    (sliceBytes body elem.start elem.endPos = bNULL ∧ lenient = true ∧
      (decodeElem true (sliceBytes body elem.start elem.endPos)).isSome) := by
  simp only [checkArrayElement, hf, hunq, Bool.false_eq_true, ↓reduceIte] at hchk
  by_cases hnull : (sliceBytes body elem.start elem.endPos == bNULL) = true
  · have hnulleq : sliceBytes body elem.start elem.endPos = bNULL := by simpa using hnull
    cases hl : lenient
    · simp [hnull, hl] at hchk
    · exact Or.inr ⟨hnulleq, rfl, hnullLen _ hnulleq⟩
  · have hne : sliceBytes body elem.start elem.endPos ≠ bNULL := fun heq => hnull (by simp [heq])
    simp only [hnull, Bool.false_eq_true, ↓reduceIte] at hchk
    cases hdc : decodeCheck (sliceBytes body elem.start elem.endPos)
    · simp [hdc] at hchk
    · exact Or.inl (hagree _ hne hdc)

theorem pass1_pass2_policy_equivalence_and_quoted_gap :
    countAndCheckBody [49, bComma, bQuote, 98, 97, 100, bQuote] 0 0 false true
      (fun sl => (parseLongElem false false sl).isSome) = some 2 ∧
    parseArrayPolicy [bLBrace, 49, bComma, bQuote, 98, 97, 100, bQuote, bRBrace] false true
      (fun sl => (parseLongElem false false sl).isSome) (parseLongElem false) = none ∧
    parseArrayLong [bLBrace, 49, bComma, bQuote, 98, 97, 100, bQuote, bRBrace] = none := by
  have h1 : countAndCheckBody [49, bComma, bQuote, 98, 97, 100, bQuote] 0 0 false true
      (fun sl => (parseLongElem false false sl).isSome) = some 2 := by
    have hf1 : findArrayElement [49, bComma, bQuote, 98, 97, 100, bQuote] 0 =
        some { start := 0, endPos := 1, quoted := false } := by decide
    have hf2 : findArrayElement [49, bComma, bQuote, 98, 97, 100, bQuote] 2 =
        some { start := 2, endPos := 7, quoted := true } := by decide
    have hc1 : (parseLongElem false false [49]).isSome = true := by decide
    have hsb1 : skipBlanks [49, bComma, bQuote, 98, 97, 100, bQuote] 1 = 1 := by decide
    have hsb2 : skipBlanks [49, bComma, bQuote, 98, 97, 100, bQuote] 7 = 7 := by decide
    conv => lhs; unfold countAndCheckBody
    rw [hf1]
    simp only [sliceBytes, List.drop_zero, List.take_succ_cons, List.take_zero, Bool.false_eq_true]
    have hnb : ([49] == bNULL) = false := by decide
    rw [hnb]
    simp only [hc1, hsb1]
    conv => lhs; unfold countAndCheckBody
    rw [hf2]
    simp [hsb2]
  have h3 : parseArrayLong [bLBrace, 49, bComma, bQuote, 98, 97, 100, bQuote, bRBrace] = none := by
    cases h : parseArrayLong [bLBrace, 49, bComma, bQuote, 98, 97, 100, bQuote, bRBrace] with
    | none => rfl
    | some res =>
      exfalso
      obtain ⟨b, hs, ⟨rfl, _⟩ | ⟨_, toks, hbt, hfor⟩⟩ := parseArrayLong_sound _ _ h
      · simp [stripBraces] at hs
      · have hbs : b = [49, bComma, bQuote, 98, 97, 100, bQuote] := by
          simp [stripBraces] at hs; exact hs.symm
        subst hbs
        have hbt2 : BodyTokens [49, bComma, bQuote, 98, 97, 100, bQuote]
            [.unquoted [49], .quoted [98, 97, 100]] :=
          BodyTokens.cons [] [] (.unquoted [49]) [bQuote, 98, 97, 100, bQuote] [.quoted [98, 97, 100]]
            (fun _ h => by simp at h) (fun _ h => by simp at h)
            (fun b hb => by
              simp at hb; subst hb
              simp [IsUnquotedDelim, IsForbiddenUnquoted, bComma, bSpace, bTab, bQuote, bLBrace, bBackslash, bRBrace])
            (BodyTokens.single [] [] (.quoted [98, 97, 100])
              (fun _ h => by simp at h) (fun _ h => by simp at h)
              (ValidQuotedBody.plain 98 _ (by decide) (by decide)
                (ValidQuotedBody.plain 97 _ (by decide) (by decide)
                  (ValidQuotedBody.plain 100 _ (by decide) (by decide) ValidQuotedBody.nil)))
              (by decide))
        have hu := bodyTokens_unique _ toks _ hbt hbt2
        subst hu
        cases hfor with
        | cons _ hrest =>
          cases hrest with
          | cons hq _ =>
            obtain ⟨u, hu_esc, hp⟩ := hq
            have hu_spec : UnescapeSpec [98, 97, 100] [98, 97, 100] :=
              UnescapeSpec.plain _ _ _ (by decide) <|
              UnescapeSpec.plain _ _ _ (by decide) <|
              UnescapeSpec.plain _ _ _ (by decide) UnescapeSpec.nil
            have hue := (unescapeElement_complete _ _ hu_esc).symm.trans
              (unescapeElement_complete _ _ hu_spec)
            rw [hue] at hp
            cases hp with
            | unsigned _ _ _ hd _ _ _ => exact absurd hd (by decide)
  have h2 : parseArrayPolicy [bLBrace, 49, bComma, bQuote, 98, 97, 100, bQuote, bRBrace] false true
      (fun sl => (parseLongElem false false sl).isSome) (parseLongElem false) = none := by
    rw [parseArrayPolicy_eq_parseArrayWith]
    · exact h3
    · intro sl _; rfl
    · intro sl hsl; subst hsl; simp [parseLongElem]
  exact ⟨h1, h2, h3⟩

-- ============================================================================
-- 5. Bounded Exhaustive & Adversarial Vectors
-- ============================================================================

structure SkipVector where
  s : List UInt8
  start : Int
  expected : Int
  deriving Repr

structure FindVector where
  s : List UInt8
  atPos : Int
  expected : Option ArrayElement
  deriving Repr

structure UnescVector where
  text : List UInt8
  expected : List UInt8
  deriving Repr

structure LongArrVector where
  raw : List UInt8
  lenient : Bool
  expected : Option (List Int)
  deriving Repr

structure BoolArrVector where
  raw : List UInt8
  lenient : Bool
  expected : Option (List Bool)
  deriving Repr

structure StringArrVector where
  raw : List UInt8
  lenient : Bool
  expected : Option (List (List UInt8))
  deriving Repr

structure DoubleArrVector where
  raw : List UInt8
  lenient : Bool
  expected : Option (List String)
  deriving Repr

def mkSkipVec (s : List UInt8) (start : Int) : SkipVector :=
  { s := s, start := start, expected := skipBlanksSigned s start }

def mkFindVec (s : List UInt8) (atPos : Int) : FindVector :=
  { s := s, atPos := atPos, expected := findArrayElementSigned s atPos }

def mkUnescVec (text : List UInt8) : UnescVector :=
  { text := text, expected := unescapeElement text }

def mkLongVec (raw : List UInt8) (lenient : Bool) : LongArrVector :=
  { raw := raw
    lenient := lenient
    expected := if lenient then parseArrayLenientLong raw else parseArrayLong raw }

def mkIntVec (raw : List UInt8) (lenient : Bool) : LongArrVector :=
  { raw := raw
    lenient := lenient
    expected := if lenient then parseArrayLenientInt raw else parseArrayInt raw }

def mkBoolVec (raw : List UInt8) (lenient : Bool) : BoolArrVector :=
  { raw := raw
    lenient := lenient
    expected := if lenient then parseArrayLenientBool raw else parseArrayBool raw }

def mkStringVec (raw : List UInt8) (lenient : Bool) : StringArrVector :=
  { raw := raw
    lenient := lenient
    expected := if lenient then parseArrayLenientString raw else parseArrayString raw }

def mkZStringVec (raw : List UInt8) (lenient : Bool) : StringArrVector :=
  { raw := raw
    lenient := lenient
    expected := if lenient then parseArrayLenientZString raw else parseArrayZString raw }

def mkDateTimeVec (raw : List UInt8) (lenient : Bool) : LongArrVector :=
  { raw := raw
    lenient := lenient
    expected := if lenient then parseArrayLenientDateTime raw else parseArrayDateTime raw }

def mkTzDateTimeVec (raw : List UInt8) (lenient : Bool) : LongArrVector :=
  { raw := raw
    lenient := lenient
    expected := if lenient then parseArrayLenientTzDateTime raw else parseArrayTzDateTime raw }

def wordsOfLen (alpha : List UInt8) : Nat → List (List UInt8)
  | 0 => [[]]
  | n + 1 =>
    let rest := wordsOfLen alpha n
    alpha.flatMap (fun b => rest.map (fun bs => b :: bs))

def wordsUpTo (alpha : List UInt8) : Nat → List (List UInt8)
  | 0 => [[]]
  | n + 1 => wordsUpTo alpha n ++ wordsOfLen alpha (n + 1)

def wrapBraces (body : List UInt8) : List UInt8 :=
  [bLBrace] ++ body ++ [bRBrace]

def curatedSkipInputs : List (List UInt8 × Int) :=
  [ (bytesOf "", 0)
  , (bytesOf "", 1)
  , (bytesOf "", -1)
  , (bytesOf "   ", 0)
  , (bytesOf "   ", 1)
  , (bytesOf "   ", 3)
  , (bytesOf "   ", 5)
  , (bytesOf "   ", -1)
  , (bytesOf "abc", -5)
  , (bytesOf "\t\t\t", 0)
  , (bytesOf "\t\t\t", 2)
  , (bytesOf " \t \t a", 0)
  , (bytesOf " \t \t a", 1)
  , (bytesOf " \t \t a", 4)
  , (bytesOf " \t \t a", 5)
  , (bytesOf "abc", 0)
  , (bytesOf "abc", 1)
  , (bytesOf "\nabc", 0)
  , (bytesOf "\rabc", 0)
  , ([11, 32, 97], 0)
  , ([12, 32, 97], 0)
  , ([0, 32, 97], 0)
  , ([128, 32, 97], 0)
  , ([255, 9, 97], 0)
  , (bytesOf " , ", 0)
  , (bytesOf " , ", 1)
  , (bytesOf " , ", 2)
  , (bytesOf "  123  ", 0)
  , (bytesOf "  123  ", 2)
  , (bytesOf "  123  ", 5)
  , (bytesOf "  123  ", 7)
  ]

def skipVectors : List SkipVector :=
  let curated := curatedSkipInputs.map (fun (s, st) => mkSkipVec s st)
  let ex0 := (wordsUpTo [bSpace, bTab, 97, 10] 3).map (fun s => mkSkipVec s 0)
  let ex1 := (wordsOfLen [bSpace, bTab, 97] 2).map (fun s => mkSkipVec s 1)
  curated ++ ex0 ++ ex1

def curatedFindInputs : List (List UInt8 × Int) :=
  [ (bytesOf "", 0)
  , (bytesOf "", 2)
  , (bytesOf "", -1)
  , (bytesOf "   ", 0)
  , (bytesOf "   ", -5)
  , (bytesOf " \t ", 1)
  , (bytesOf "\"\"", 0)
  , (bytesOf "  \"\"  ", 0)
  , (bytesOf "\"abc\"", 0)
  , (bytesOf "  \"abc\"  ", 0)
  , (bytesOf "\t\"a,b\"\t", 0)
  , (bytesOf "\"a\\\"b\",c", 0)
  , (bytesOf "\"a\\\\b\",c", 0)
  , (bytesOf "\"\\\"\",c", 0)
  , (bytesOf "\"\\\\\\\"\"", 0)
  , (bytesOf "\"unterminated", 0)
  , (bytesOf "\"trail\\", 0)
  , (bytesOf "\"a\\\"b", 0)
  , (bytesOf "\"", 0)
  , (bytesOf "  \"", 0)
  , (bytesOf "\"abc\"def", 0)
  , (bytesOf "123", 0)
  , (bytesOf "  123 , 456", 0)
  , (bytesOf "\tNULL\t", 0)
  , (bytesOf ",abc", 0)
  , (bytesOf " ,abc", 0)
  , (bytesOf " \t ,abc", 0)
  , (bytesOf "abc,", 0)
  , (bytesOf "abc\n,", 0)
  , ([0], 0)
  , ([97, 0, 98], 0)
  , ([128, 97], 0)
  , ([255, 44, 98], 0)
  , (bytesOf "a\"b", 0)
  , (bytesOf "a{b", 0)
  , (bytesOf "a}b", 0)
  , (bytesOf "a\\b", 0)
  , (bytesOf "{1}", 0)
  , (bytesOf "1}2,3", 0)
  , (bytesOf "1\"2,3", 0)
  , (bytesOf "1\\2,3", 0)
  , (bytesOf "1, 22, 333", 0)
  , (bytesOf "1, 22, 333", 1)
  , (bytesOf "1, 22, 333", 2)
  , (bytesOf "1, 22, 333", 3)
  , (bytesOf "1, 22, 333", 5)
  , (bytesOf "1, 22, 333", 6)
  , (bytesOf "1, 22, 333", 7)
  , (bytesOf "1, 22, 333", 12)
  , (bytesOf "\"a{b}c\", d", 0)
  , (bytesOf "\"a{b}c\", d", 8)
  ]

def findVectors : List FindVector :=
  let curated := curatedFindInputs.map (fun (s, p) => mkFindVec s p)
  let ex12 := (wordsUpTo [bSpace, bComma, bQuote, bBackslash, 97] 2).map (fun s => mkFindVec s 0)
  let ex3 := (wordsOfLen [bSpace, bComma, bQuote, 97] 3).map (fun s => mkFindVec s 0)
  curated ++ ex12 ++ ex3

def curatedUnescInputs : List (List UInt8) :=
  [ bytesOf ""
  , bytesOf "abc"
  , bytesOf "NULL"
  , bytesOf "\\b"
  , bytesOf "\\f"
  , bytesOf "\\n"
  , bytesOf "\\r"
  , bytesOf "\\t"
  , bytesOf "\\b\\f\\n\\r\\t"
  , bytesOf "a\\nb\\tc\\rd"
  , bytesOf "\\\\"
  , bytesOf "\\\""
  , bytesOf "\\'"
  , bytesOf "\\a"
  , bytesOf "\\z"
  , bytesOf "\\B"
  , bytesOf "\\N"
  , bytesOf "\\x41"
  , bytesOf "\\"
  , bytesOf "abc\\"
  , bytesOf "\\0"
  , bytesOf "\\7"
  , bytesOf "\\00"
  , bytesOf "\\77"
  , bytesOf "\\101"
  , bytesOf "\\377"
  , bytesOf "\\400"
  , bytesOf "\\777"
  , bytesOf "\\128"
  , bytesOf "\\182"
  , bytesOf "\\0123"
  , bytesOf "\\0\\12\\123"
  , bytesOf "a\\0b\\000c"
  , bytesOf "\\\\\\\"\\n\\101\\\\"
  , bytesOf "\\1\\2\\3\\4"
  , [0, bBackslash, 110, 0]
  , [bBackslash, bBackslash, bBackslash]
  , bytesOf "hello\\,world"
  , bytesOf "\\8"
  , bytesOf "\\9"
  , [bBackslash, 255]
  ]

def unescVectors : List UnescVector :=
  let curated := curatedUnescInputs.map mkUnescVec
  let ex2 := (wordsOfLen [bBackslash, 110, 48, 56, 97] 2).map mkUnescVec
  let ex3b := ((wordsOfLen [bBackslash, 110, 48, 55, 56, 97] 3).filter
    (fun l => l.head? == some bBackslash)).map mkUnescVec
  let ex3oct := (wordsOfLen [bBackslash, 48, 55] 3).map mkUnescVec
  curated ++ ex2 ++ ex3b ++ ex3oct

def curatedLongRaw : List (List UInt8) :=
  [ bytesOf ""
  , bytesOf "{"
  , bytesOf "}"
  , bytesOf "{}"
  , bytesOf "{ }"
  , bytesOf "{\t}"
  , bytesOf "{}x"
  , bytesOf "x{}"
  , bytesOf " {1}"
  , bytesOf "{1} "
  , bytesOf "{0}"
  , bytesOf "{-0}"
  , bytesOf "{+0}"
  , bytesOf "{007}"
  , bytesOf "{1,-2,+3}"
  , bytesOf "{ 42 , -7 , +0 }"
  , bytesOf "{\t10\t,\t20\t}"
  , bytesOf "{\"123\"}"
  , bytesOf "{\"-42\",\"+99\"}"
  , bytesOf "{\"\\061\\062\"}"
  , bytesOf "{\"\\x31\"}"
  , bytesOf "{\" 123\"}"
  , bytesOf "{\"123 \"}"
  , bytesOf "{\"\"}"
  , bytesOf "{\"\\\"1\\\"\"}"
  , bytesOf "{9223372036854775807}"
  , bytesOf "{-9223372036854775808}"
  , bytesOf "{9223372036854775808}"
  , bytesOf "{-9223372036854775809}"
  , bytesOf "{99999999999999999999}"
  , bytesOf "{-99999999999999999999}"
  , bytesOf "{18446744073709551616}"
  , bytesOf "{\"9223372036854775807\"}"
  , bytesOf "{\"-9223372036854775808\"}"
  , bytesOf "{\"9223372036854775808\"}"
  , bytesOf "{\"-9223372036854775809\"}"
  , bytesOf "{NULL}"
  , bytesOf "{1,NULL,2}"
  , bytesOf "{NULL,NULL}"
  , bytesOf "{  NULL  }"
  , bytesOf "{null}"
  , bytesOf "{Null}"
  , bytesOf "{\"NULL\"}"
  , bytesOf "{1,}"
  , bytesOf "{,}"
  , bytesOf "{1,,2}"
  , bytesOf "{,1}"
  , bytesOf "{ , 1}"
  , bytesOf "{1 2}"
  , bytesOf "{1;2}"
  , bytesOf "{1abc}"
  , bytesOf "{\"1}"
  , bytesOf "{\"1\\}"
  , bytesOf "{\"}"
  , bytesOf "{{1}}"
  , bytesOf "{1,2}3"
  , bytesOf "{1}2"
  , bytesOf "{1\"2}"
  , bytesOf "{1\\2}"
  , bytesOf "{0x10}"
  , bytesOf "{0b10}"
  , bytesOf "{0o10}"
  , bytesOf "{1_000}"
  , bytesOf "{+}"
  , bytesOf "{-}"
  , bytesOf "{1e2}"
  , bytesOf "{\"\\n1\"}"
  , bytesOf "{1,\"bad\"}"
  , bytesOf "{\"1\",\"9223372036854775808\"}"
  , bytesOf "{000000000000000000009223372036854775807}"
  , bytesOf "{-000000000000000000009223372036854775808}"
  , [bLBrace, 49, 50, 51, 0, bRBrace]
  , bytesOf "{\"123\\0004\"}"
  ]

def longArrVectors : List LongArrVector :=
  let bothModes (r : List UInt8) := [mkLongVec r false, mkLongVec r true]
  let curated := curatedLongRaw.flatMap bothModes
  let exBodies := wordsUpTo [49, 44, 32, 34, 123, 45, 78] 2
  let ex := exBodies.flatMap (fun b => bothModes (wrapBraces b))
  curated ++ ex

def curatedStringRaw : List (List UInt8) :=
  [ bytesOf ""
  , bytesOf "{"
  , bytesOf "}"
  , bytesOf "{}"
  , bytesOf "{ }"
  , bytesOf "{\t}"
  , bytesOf "{}x"
  , bytesOf "x{}"
  , bytesOf "{a}"
  , bytesOf "{a,b,c}"
  , bytesOf "{  alpha , beta  }"
  , bytesOf "{\"\"}"
  , bytesOf "{\"\",\"\"}"
  , bytesOf "{ , }"
  , bytesOf "{NULL}"
  , bytesOf "{a,NULL,b}"
  , bytesOf "{NULL,NULL}"
  , bytesOf "{  NULL  }"
  , bytesOf "{\"NULL\"}"
  , bytesOf "{a,\"NULL\",b}"
  , bytesOf "{null}"
  , bytesOf "{Null}"
  , bytesOf "{\"a\\\"b\",\"c\\\\d\"}"
  , bytesOf "{\"\\b\\f\\n\\r\\t\"}"
  , bytesOf "{\"\\101\\102\\103\"}"
  , bytesOf "{\"\\377\\400\"}"
  , bytesOf "{\"a{b}c\",\"x,y\"}"
  , bytesOf "{\"  spaced  \"}"
  , bytesOf "{\"trail\\\\\"}"
  , bytesOf "{\"a\\0b\"}"
  , bytesOf "{1,,2}"
  , bytesOf "{,a}"
  , bytesOf "{ , a}"
  , bytesOf "{,NULL}"
  , bytesOf "{1,}"
  , bytesOf "{,}"
  , bytesOf "{{a}}"
  , bytesOf "{a\"b}"
  , bytesOf "{a\\b}"
  , bytesOf "{a}b"
  , bytesOf "{a b}"
  , bytesOf "{\"unterminated}"
  , bytesOf "{\"\\}"
  , bytesOf "{\"a\" b}"
  , bytesOf "{a \"b\"}"
  , bytesOf "{a\nb}"
  , bytesOf "{ \"a\" , \"b\" }"
  , bytesOf "{a,\"\",b}"
  , bytesOf "{a}}"
  , bytesOf "{{a}"
  , bytesOf "{\"a\"\"b\"}"
  , [bLBrace, 0, bRBrace]
  , [bLBrace, 255, bRBrace]
  , [bLBrace, bQuote, 97, bBackslash, 255, 98, bQuote, bRBrace]
  , bytesOf "{a\rb}"
  , [bLBrace, 97, 11, 98, bRBrace]
  ]

def curatedIntRaw : List (List UInt8) :=
  [ bytesOf "{}"
  , bytesOf "{0}"
  , bytesOf "{1,-2,2147483647,-2147483648}"
  , bytesOf "{2147483648}"
  , bytesOf "{-2147483649}"
  , bytesOf "{0000000000002147483647}"
  , bytesOf "{1,NULL,-3}"
  , bytesOf "{1,,2}"
  , bytesOf "{\"42\"}"
  , bytesOf "{1,\"bad\"}"
  , bytesOf "{0x10}"
  ]

def intArrVectors : List LongArrVector :=
  curatedIntRaw.flatMap (fun r => [mkIntVec r false, mkIntVec r true])

def curatedBoolRaw : List (List UInt8) :=
  [ bytesOf "{}"
  , bytesOf "{t,true,1}"
  , bytesOf "{f,false,0}"
  , bytesOf "{maybe}"
  , bytesOf "{TRUE}"
  , bytesOf "{yes}"
  , bytesOf "{2}"
  , bytesOf "{\"t\",\"false\",\"1\"}"
  , bytesOf "{t,NULL,1}"
  , bytesOf "{t,,f}"
  ]

def boolArrVectors : List BoolArrVector :=
  curatedBoolRaw.flatMap (fun r => [mkBoolVec r false, mkBoolVec r true])

def curatedZStrRaw : List (List UInt8) :=
  [ bytesOf "{}"
  , bytesOf "{a,b}"
  , bytesOf "{\"a\",\"\"}"
  , bytesOf "{a,NULL,b}"
  , bytesOf "{\"NULL\"}"
  , bytesOf "{\"hello\\0world\"}"
  , bytesOf "{\"\\000abc\"}"
  , bytesOf "{\"\\400abc\"}"
  , bytesOf "{\"\\377\"}"
  , bytesOf "{,a}"
  ]

def zstrArrVectors : List StringArrVector :=
  curatedZStrRaw.flatMap (fun r => [mkZStringVec r false, mkZStringVec r true])

def curatedDateTimeRaw : List (List UInt8) :=
  [ bytesOf "{}"
  , bytesOf "{2026-11-28}"
  , bytesOf "{2026-11-28 09:31:57}"
  , bytesOf "{1969-12-31 23:59:59.5,2026-11-28T09:31:57.125}"
  , bytesOf "{\"2026-11-28 09:31:57\",NULL}"
  , bytesOf "{2026-02-29}"
  , bytesOf "{bad}"
  , bytesOf "{2026-11-28,NULL}"
  ]

def dtArrVectors : List LongArrVector :=
  curatedDateTimeRaw.flatMap (fun r => [mkDateTimeVec r false, mkDateTimeVec r true])

def curatedTzDateTimeRaw : List (List UInt8) :=
  [ bytesOf "{}"
  , bytesOf "{2026-11-28 09:31:57Z,2026-11-28 09:31:57+02:00}"
  , bytesOf "{1969-12-31 23:59:59.5-03:00}"
  , bytesOf "{\"2026-11-28 09:31:57-03:30\",NULL}"
  , bytesOf "{2026-11-28 09:31:57Z+02:00}"
  , bytesOf "{bad}"
  ]

def tzdtArrVectors : List LongArrVector :=
  curatedTzDateTimeRaw.flatMap (fun r => [mkTzDateTimeVec r false, mkTzDateTimeVec r true])

def doubleArrVectors : List DoubleArrVector :=
  [ { raw := bytesOf "{}", lenient := false, expected := some [] }
  , { raw := bytesOf "{}", lenient := true, expected := some [] }
  , { raw := bytesOf "{0.0}", lenient := false, expected := some ["0.0"] }
  , { raw := bytesOf "{1.5,-2.25}", lenient := false, expected := some ["1.5", "-2.25"] }
  , { raw := bytesOf "{1.5,-2.25}", lenient := true, expected := some ["1.5", "-2.25"] }
  , { raw := bytesOf "{0.5,NULL,-0.125}", lenient := false, expected := none }
  , { raw := bytesOf "{0.5,NULL,-0.125}", lenient := true, expected := some ["0.5", "0.0", "-0.125"] }
  , { raw := bytesOf "{\"1.5\",\"-2.25\"}", lenient := false, expected := some ["1.5", "-2.25"] }
  , { raw := bytesOf "{1.5,\"bad\"}", lenient := false, expected := none }
  , { raw := bytesOf "{1.5,\"bad\"}", lenient := true, expected := none }
  , { raw := bytesOf "{bad}", lenient := false, expected := none }
  , { raw := bytesOf "{1,,2}", lenient := true, expected := none }
  ]

def stringArrVectors : List StringArrVector :=
  let bothModes (r : List UInt8) := [mkStringVec r false, mkStringVec r true]
  let curated := curatedStringRaw.flatMap bothModes
  let ex12 := wordsUpTo [97, 44, 32, 34, 92, 123] 2
  let ex3 := wordsOfLen [97, 44, 34] 3
  let ex := (ex12 ++ ex3).flatMap (fun b => bothModes (wrapBraces b))
  curated ++ ex

-- ============================================================================
-- 6. C3 Conformance Test Emitter
-- ============================================================================

private def c3ArrayBlock (header : String) (rows : List String) (footer : String) : String :=
  if rows.isEmpty then
    header ++ "\n" ++ footer
  else
    header ++ "\n\t" ++ String.intercalate ",\n\t" rows ++ "\n" ++ footer

private def formatSkipRow (v : SkipVector) : String :=
  "{ " ++ SqlSpec.Emit.c3Bytes v.s ++ ", " ++ toString v.start ++ ", " ++ toString v.expected ++ " }"

private def formatFindRow (v : FindVector) : String :=
  match v.expected with
  | none =>
    "{ " ++ SqlSpec.Emit.c3Bytes v.s ++ ", " ++ toString v.atPos ++ ", false, 0, 0, false }"
  | some e =>
    "{ " ++ SqlSpec.Emit.c3Bytes v.s ++ ", " ++ toString v.atPos ++ ", true, " ++
      toString e.start ++ ", " ++ toString e.endPos ++ ", " ++ SqlSpec.Emit.c3Bool e.quoted ++ " }"

private def formatUnescRow (v : UnescVector) : String :=
  "{ " ++ SqlSpec.Emit.c3Bytes v.text ++ ", " ++ SqlSpec.Emit.c3Bytes v.expected ++ " }"

private def flattenLongAux (vecs : List LongArrVector) (offset : Nat)
    (rowsAcc : List String) (itemsAcc : List Int) : List String × List Int :=
  match vecs with
  | [] => (rowsAcc.reverse, itemsAcc.reverse)
  | v :: vs =>
    match v.expected with
    | none =>
      let row := "{ " ++ SqlSpec.Emit.c3Bytes v.raw ++ ", " ++
        SqlSpec.Emit.c3Bool v.lenient ++ ", false, 0, 0 }"
      flattenLongAux vs offset (row :: rowsAcc) itemsAcc
    | some items =>
      let len := items.length
      let row := "{ " ++ SqlSpec.Emit.c3Bytes v.raw ++ ", " ++
        SqlSpec.Emit.c3Bool v.lenient ++ ", true, " ++
        toString offset ++ ", " ++ toString len ++ " }"
      flattenLongAux vs (offset + len) (row :: rowsAcc) (items.reverse ++ itemsAcc)

private def flattenStringAux (vecs : List StringArrVector) (offset : Nat)
    (rowsAcc : List String) (itemsAcc : List (List UInt8)) : List String × List (List UInt8) :=
  match vecs with
  | [] => (rowsAcc.reverse, itemsAcc.reverse)
  | v :: vs =>
    match v.expected with
    | none =>
      let row := "{ " ++ SqlSpec.Emit.c3Bytes v.raw ++ ", " ++
        SqlSpec.Emit.c3Bool v.lenient ++ ", false, 0, 0 }"
      flattenStringAux vs offset (row :: rowsAcc) itemsAcc
    | some items =>
      let len := items.length
      let row := "{ " ++ SqlSpec.Emit.c3Bytes v.raw ++ ", " ++
        SqlSpec.Emit.c3Bool v.lenient ++ ", true, " ++
        toString offset ++ ", " ++ toString len ++ " }"
      flattenStringAux vs (offset + len) (row :: rowsAcc) (items.reverse ++ itemsAcc)

private def c3Int (i : Int) : String :=
  if i == -2147483648 then "(-2147483647 - 1)" else toString i

private def flattenBoolAux (vecs : List BoolArrVector) (offset : Nat)
    (rowsAcc : List String) (itemsAcc : List Bool) : List String × List Bool :=
  match vecs with
  | [] => (rowsAcc.reverse, itemsAcc.reverse)
  | v :: vs =>
    match v.expected with
    | none =>
      let row := "{ " ++ SqlSpec.Emit.c3Bytes v.raw ++ ", " ++
        SqlSpec.Emit.c3Bool v.lenient ++ ", false, 0, 0 }"
      flattenBoolAux vs offset (row :: rowsAcc) itemsAcc
    | some items =>
      let len := items.length
      let row := "{ " ++ SqlSpec.Emit.c3Bytes v.raw ++ ", " ++
        SqlSpec.Emit.c3Bool v.lenient ++ ", true, " ++
        toString offset ++ ", " ++ toString len ++ " }"
      flattenBoolAux vs (offset + len) (row :: rowsAcc) (items.reverse ++ itemsAcc)

private def flattenDoubleAux (vecs : List DoubleArrVector) (offset : Nat)
    (rowsAcc : List String) (itemsAcc : List String) : List String × List String :=
  match vecs with
  | [] => (rowsAcc.reverse, itemsAcc.reverse)
  | v :: vs =>
    match v.expected with
    | none =>
      let row := "{ " ++ SqlSpec.Emit.c3Bytes v.raw ++ ", " ++
        SqlSpec.Emit.c3Bool v.lenient ++ ", false, 0, 0 }"
      flattenDoubleAux vs offset (row :: rowsAcc) itemsAcc
    | some items =>
      let len := items.length
      let row := "{ " ++ SqlSpec.Emit.c3Bytes v.raw ++ ", " ++
        SqlSpec.Emit.c3Bool v.lenient ++ ", true, " ++
        toString offset ++ ", " ++ toString len ++ " }"
      flattenDoubleAux vs (offset + len) (row :: rowsAcc) (items.reverse ++ itemsAcc)

private def c3HeaderAndTypes : List String :=
  [ "module sql;"
  , ""
  , "import std::time;"
  , ""
  , "struct LeanArraysSkipVec"
  , "{"
  , "\tString s;"
  , "\tsz start;"
  , "\tsz expected;"
  , "}"
  , ""
  , "struct LeanArraysFindVec"
  , "{"
  , "\tString s;"
  , "\tsz at_pos;"
  , "\tbool ok;"
  , "\tsz start;"
  , "\tsz end_pos;"
  , "\tbool quoted;"
  , "}"
  , ""
  , "struct LeanArraysUnescVec"
  , "{"
  , "\tString text;"
  , "\tString expected;"
  , "}"
  , ""
  , "struct LeanArraysSliceVec"
  , "{"
  , "\tString raw;"
  , "\tbool lenient;"
  , "\tbool ok;"
  , "\tsz offset;"
  , "\tsz len;"
  , "}"
  ]

private def c3TestFunctions : List String :=
  [ "fn void check_lean_arrays_skip(sz idx, LeanArraysSkipVec vec)"
  , "{"
  , "\tsz actual = skip_blanks{String}(vec.s, vec.start);"
  , "\tassert(actual == vec.expected, \"lean_arrays skip_blanks mismatch at vector %d\", idx);"
  , "}"
  , ""
  , "fn void check_lean_arrays_find(sz idx, LeanArraysFindVec vec)"
  , "{"
  , "\tArrayElement? res = find_array_element{String}(vec.s, vec.at_pos);"
  , "\tif (try actual = res)"
  , "\t{"
  , "\t\tassert(vec.ok, \"lean_arrays find_array_element expected error at vector %d\", idx);"
  , "\t\tassert(actual.start == vec.start, \"lean_arrays find_array_element start mismatch at vector %d\", idx);"
  , "\t\tassert(actual.end == vec.end_pos, \"lean_arrays find_array_element end mismatch at vector %d\", idx);"
  , "\t\tassert(actual.quoted == vec.quoted, \"lean_arrays find_array_element quoted mismatch at vector %d\", idx);"
  , "\t}"
  , "\telse"
  , "\t{"
  , "\t\tassert(!vec.ok, \"lean_arrays find_array_element unexpected error at vector %d\", idx);"
  , "\t}"
  , "}"
  , ""
  , "fn void check_lean_arrays_unescape(sz idx, LeanArraysUnescVec vec)"
  , "{"
  , "\tsz len_only = unescape_element{String}(vec.text, {});"
  , "\tassert(len_only == vec.expected.len, \"lean_arrays unescape_element len mismatch at vector %d\", idx);"
  , "\tif (len_only > 0)"
  , "\t{"
  , "\t\tchar[] buf = alloc::new_array(mem, char, len_only);"
  , "\t\tdefer mem::free(buf.ptr);"
  , "\t\tsz written = unescape_element{String}(vec.text, buf);"
  , "\t\tassert(written == vec.expected.len, \"lean_arrays unescape_element written mismatch at vector %d\", idx);"
  , "\t\tassert((String)buf[:written] == vec.expected, \"lean_arrays unescape_element content mismatch at vector %d\", idx);"
  , "\t}"
  , "}"
  , ""
  , "fn void free_lean_arrays_long(long[] items)"
  , "{"
  , "\tif (items.ptr != null)"
  , "\t{"
  , "\t\tmem::free(items.ptr);"
  , "\t}"
  , "}"
  , ""
  , "fn void free_lean_arrays_string(String[] items)"
  , "{"
  , "\tforeach (item : items)"
  , "\t{"
  , "\t\tif (item.ptr != null)"
  , "\t\t{"
  , "\t\t\tmem::free(item.ptr);"
  , "\t\t}"
  , "\t}"
  , "\tif (items.ptr != null)"
  , "\t{"
  , "\t\tmem::free(items.ptr);"
  , "\t}"
  , "}"
  , ""
  , "fn void free_lean_arrays_zstring(ZString[] items)"
  , "{"
  , "\tforeach (item : items)"
  , "\t{"
  , "\t\tif (item != null)"
  , "\t\t{"
  , "\t\t\tmem::free(item);"
  , "\t\t}"
  , "\t}"
  , "\tif (items.ptr != null)"
  , "\t{"
  , "\t\tmem::free(items.ptr);"
  , "\t}"
  , "}"
  , ""
  , "fn void check_lean_arrays_long(sz idx, LeanArraysSliceVec vec)"
  , "{"
  , "\tlong[]? res = PARSE_ERROR~;"
  , "\tif (vec.lenient)"
  , "\t{"
  , "\t\tres = parse_array_lenient{long}(vec.raw);"
  , "\t}"
  , "\telse"
  , "\t{"
  , "\t\tres = parse_array{long}(vec.raw);"
  , "\t}"
  , "\tif (try actual = res)"
  , "\t{"
  , "\t\tdefer free_lean_arrays_long(actual);"
  , "\t\tassert(vec.ok, \"lean_arrays parse_array long expected error at vector %d\", idx);"
  , "\t\tassert(actual.len == vec.len, \"lean_arrays parse_array long length mismatch at vector %d\", idx);"
  , "\t\tforeach (k, val : actual)"
  , "\t\t{"
  , "\t\t\tassert(val == LEAN_ARRAYS_LONG_ITEMS[vec.offset + k], \"lean_arrays parse_array long item mismatch at vector %d\", idx);"
  , "\t\t}"
  , "\t}"
  , "\telse"
  , "\t{"
  , "\t\tassert(!vec.ok, \"lean_arrays parse_array long unexpected error at vector %d\", idx);"
  , "\t}"
  , "}"
  , ""
  , "fn void check_lean_arrays_string(sz idx, LeanArraysSliceVec vec)"
  , "{"
  , "\tString[]? res = PARSE_ERROR~;"
  , "\tif (vec.lenient)"
  , "\t{"
  , "\t\tres = parse_array_lenient{String}(vec.raw);"
  , "\t}"
  , "\telse"
  , "\t{"
  , "\t\tres = parse_array{String}(vec.raw);"
  , "\t}"
  , "\tif (try actual = res)"
  , "\t{"
  , "\t\tdefer free_lean_arrays_string(actual);"
  , "\t\tassert(vec.ok, \"lean_arrays parse_array string expected error at vector %d\", idx);"
  , "\t\tassert(actual.len == vec.len, \"lean_arrays parse_array string length mismatch at vector %d\", idx);"
  , "\t\tforeach (k, item : actual)"
  , "\t\t{"
  , "\t\t\tassert(item == LEAN_ARRAYS_STRING_ITEMS[vec.offset + k], \"lean_arrays parse_array string item mismatch at vector %d\", idx);"
  , "\t\t}"
  , "\t}"
  , "\telse"
  , "\t{"
  , "\t\tassert(!vec.ok, \"lean_arrays parse_array string unexpected error at vector %d\", idx);"
  , "\t}"
  , "}"
  , ""
  , "fn void check_lean_arrays_int(sz idx, LeanArraysSliceVec vec)"
  , "{"
  , "\tint[]? res = PARSE_ERROR~;"
  , "\tif (vec.lenient)"
  , "\t{"
  , "\t\tres = parse_array_lenient{int}(vec.raw);"
  , "\t}"
  , "\telse"
  , "\t{"
  , "\t\tres = parse_array{int}(vec.raw);"
  , "\t}"
  , "\tif (try actual = res)"
  , "\t{"
  , "\t\tdefer if (actual.ptr != null) { mem::free(actual.ptr); }"
  , "\t\tassert(vec.ok, \"lean_arrays parse_array int expected error at vector %d\", idx);"
  , "\t\tassert(actual.len == vec.len, \"lean_arrays parse_array int length mismatch at vector %d\", idx);"
  , "\t\tforeach (k, val : actual)"
  , "\t\t{"
  , "\t\t\tassert(val == LEAN_ARRAYS_INT_ITEMS[vec.offset + k], \"lean_arrays parse_array int item mismatch at vector %d\", idx);"
  , "\t\t}"
  , "\t}"
  , "\telse"
  , "\t{"
  , "\t\tassert(!vec.ok, \"lean_arrays parse_array int unexpected error at vector %d\", idx);"
  , "\t}"
  , "}"
  , ""
  , "fn void check_lean_arrays_bool(sz idx, LeanArraysSliceVec vec)"
  , "{"
  , "\tbool[]? res = PARSE_ERROR~;"
  , "\tif (vec.lenient)"
  , "\t{"
  , "\t\tres = parse_array_lenient{bool}(vec.raw);"
  , "\t}"
  , "\telse"
  , "\t{"
  , "\t\tres = parse_array{bool}(vec.raw);"
  , "\t}"
  , "\tif (try actual = res)"
  , "\t{"
  , "\t\tdefer if (actual.ptr != null) { mem::free(actual.ptr); }"
  , "\t\tassert(vec.ok, \"lean_arrays parse_array bool expected error at vector %d\", idx);"
  , "\t\tassert(actual.len == vec.len, \"lean_arrays parse_array bool length mismatch at vector %d\", idx);"
  , "\t\tforeach (k, val : actual)"
  , "\t\t{"
  , "\t\t\tassert(val == LEAN_ARRAYS_BOOL_ITEMS[vec.offset + k], \"lean_arrays parse_array bool item mismatch at vector %d\", idx);"
  , "\t\t}"
  , "\t}"
  , "\telse"
  , "\t{"
  , "\t\tassert(!vec.ok, \"lean_arrays parse_array bool unexpected error at vector %d\", idx);"
  , "\t}"
  , "}"
  , ""
  , "fn void check_lean_arrays_zstring(sz idx, LeanArraysSliceVec vec)"
  , "{"
  , "\tZString[]? res = PARSE_ERROR~;"
  , "\tif (vec.lenient)"
  , "\t{"
  , "\t\tres = parse_array_lenient{ZString}(vec.raw);"
  , "\t}"
  , "\telse"
  , "\t{"
  , "\t\tres = parse_array{ZString}(vec.raw);"
  , "\t}"
  , "\tif (try actual = res)"
  , "\t{"
  , "\t\tdefer free_lean_arrays_zstring(actual);"
  , "\t\tassert(vec.ok, \"lean_arrays parse_array zstring expected error at vector %d\", idx);"
  , "\t\tassert(actual.len == vec.len, \"lean_arrays parse_array zstring length mismatch at vector %d\", idx);"
  , "\t\tforeach (k, item : actual)"
  , "\t\t{"
  , "\t\t\tString expected = LEAN_ARRAYS_ZSTR_ITEMS[vec.offset + k];"
  , "\t\t\tif (item == null)"
  , "\t\t\t{"
  , "\t\t\t\tassert(expected == \"\", \"lean_arrays parse_array zstring null mismatch at vector %d\", idx);"
  , "\t\t\t}"
  , "\t\t\telse"
  , "\t\t\t{"
  , "\t\t\t\tassert((String)item.str_view() == expected, \"lean_arrays parse_array zstring item mismatch at vector %d\", idx);"
  , "\t\t\t}"
  , "\t\t}"
  , "\t}"
  , "\telse"
  , "\t{"
  , "\t\tassert(!vec.ok, \"lean_arrays parse_array zstring unexpected error at vector %d\", idx);"
  , "\t}"
  , "}"
  , ""
  , "fn void check_lean_arrays_datetime(sz idx, LeanArraysSliceVec vec)"
  , "{"
  , "\tDateTime[]? res = PARSE_ERROR~;"
  , "\tif (vec.lenient)"
  , "\t{"
  , "\t\tres = parse_array_lenient{DateTime}(vec.raw);"
  , "\t}"
  , "\telse"
  , "\t{"
  , "\t\tres = parse_array{DateTime}(vec.raw);"
  , "\t}"
  , "\tif (try actual = res)"
  , "\t{"
  , "\t\tdefer if (actual.ptr != null) { mem::free(actual.ptr); }"
  , "\t\tassert(vec.ok, \"lean_arrays parse_array DateTime expected error at vector %d\", idx);"
  , "\t\tassert(actual.len == vec.len, \"lean_arrays parse_array DateTime length mismatch at vector %d\", idx);"
  , "\t\tforeach (k, val : actual)"
  , "\t\t{"
  , "\t\t\tassert((long)val.time == LEAN_ARRAYS_DT_ITEMS[vec.offset + k], \"lean_arrays parse_array DateTime item mismatch at vector %d\", idx);"
  , "\t\t}"
  , "\t}"
  , "\telse"
  , "\t{"
  , "\t\tassert(!vec.ok, \"lean_arrays parse_array DateTime unexpected error at vector %d\", idx);"
  , "\t}"
  , "}"
  , ""
  , "fn void check_lean_arrays_tzdatetime(sz idx, LeanArraysSliceVec vec)"
  , "{"
  , "\tTzDateTime[]? res = PARSE_ERROR~;"
  , "\tif (vec.lenient)"
  , "\t{"
  , "\t\tres = parse_array_lenient{TzDateTime}(vec.raw);"
  , "\t}"
  , "\telse"
  , "\t{"
  , "\t\tres = parse_array{TzDateTime}(vec.raw);"
  , "\t}"
  , "\tif (try actual = res)"
  , "\t{"
  , "\t\tdefer if (actual.ptr != null) { mem::free(actual.ptr); }"
  , "\t\tassert(vec.ok, \"lean_arrays parse_array TzDateTime expected error at vector %d\", idx);"
  , "\t\tassert(actual.len == vec.len, \"lean_arrays parse_array TzDateTime length mismatch at vector %d\", idx);"
  , "\t\tforeach (k, val : actual)"
  , "\t\t{"
  , "\t\t\tassert((long)val.time == LEAN_ARRAYS_TZDT_ITEMS[vec.offset + k], \"lean_arrays parse_array TzDateTime item mismatch at vector %d\", idx);"
  , "\t\t}"
  , "\t}"
  , "\telse"
  , "\t{"
  , "\t\tassert(!vec.ok, \"lean_arrays parse_array TzDateTime unexpected error at vector %d\", idx);"
  , "\t}"
  , "}"
  , ""
  , "fn void check_lean_arrays_double(sz idx, LeanArraysSliceVec vec)"
  , "{"
  , "\tdouble[]? res = PARSE_ERROR~;"
  , "\tif (vec.lenient)"
  , "\t{"
  , "\t\tres = parse_array_lenient{double}(vec.raw);"
  , "\t}"
  , "\telse"
  , "\t{"
  , "\t\tres = parse_array{double}(vec.raw);"
  , "\t}"
  , "\tif (try actual = res)"
  , "\t{"
  , "\t\tdefer if (actual.ptr != null) { mem::free(actual.ptr); }"
  , "\t\tassert(vec.ok, \"lean_arrays parse_array double expected error at vector %d\", idx);"
  , "\t\tassert(actual.len == vec.len, \"lean_arrays parse_array double length mismatch at vector %d\", idx);"
  , "\t\tforeach (k, val : actual)"
  , "\t\t{"
  , "\t\t\tassert(val == LEAN_ARRAYS_DOUBLE_ITEMS[vec.offset + k], \"lean_arrays parse_array double item mismatch at vector %d\", idx);"
  , "\t\t}"
  , "\t}"
  , "\telse"
  , "\t{"
  , "\t\tassert(!vec.ok, \"lean_arrays parse_array double unexpected error at vector %d\", idx);"
  , "\t}"
  , "}"
  , ""
  , "fn void test_lean_arrays_skip_blanks() @test"
  , "{"
  , "\tforeach (idx, vec : LEAN_ARRAYS_SKIP_VECTORS)"
  , "\t{"
  , "\t\tcheck_lean_arrays_skip(idx, vec);"
  , "\t}"
  , "}"
  , ""
  , "fn void test_lean_arrays_find_array_element() @test"
  , "{"
  , "\tforeach (idx, vec : LEAN_ARRAYS_FIND_VECTORS)"
  , "\t{"
  , "\t\tcheck_lean_arrays_find(idx, vec);"
  , "\t}"
  , "}"
  , ""
  , "fn void test_lean_arrays_unescape_element() @test"
  , "{"
  , "\tforeach (idx, vec : LEAN_ARRAYS_UNESC_VECTORS)"
  , "\t{"
  , "\t\tcheck_lean_arrays_unescape(idx, vec);"
  , "\t}"
  , "}"
  , ""
  , "fn void test_lean_arrays_parse_long() @test"
  , "{"
  , "\tforeach (idx, vec : LEAN_ARRAYS_LONG_VECTORS)"
  , "\t{"
  , "\t\tcheck_lean_arrays_long(idx, vec);"
  , "\t}"
  , "}"
  , ""
  , "fn void test_lean_arrays_parse_string() @test"
  , "{"
  , "\tforeach (idx, vec : LEAN_ARRAYS_STRING_VECTORS)"
  , "\t{"
  , "\t\tcheck_lean_arrays_string(idx, vec);"
  , "\t}"
  , "}"
  , ""
  , "fn void test_lean_arrays_parse_int() @test"
  , "{"
  , "\tforeach (idx, vec : LEAN_ARRAYS_INT_VECTORS)"
  , "\t{"
  , "\t\tcheck_lean_arrays_int(idx, vec);"
  , "\t}"
  , "}"
  , ""
  , "fn void test_lean_arrays_parse_bool() @test"
  , "{"
  , "\tforeach (idx, vec : LEAN_ARRAYS_BOOL_VECTORS)"
  , "\t{"
  , "\t\tcheck_lean_arrays_bool(idx, vec);"
  , "\t}"
  , "}"
  , ""
  , "fn void test_lean_arrays_parse_zstring() @test"
  , "{"
  , "\tforeach (idx, vec : LEAN_ARRAYS_ZSTR_VECTORS)"
  , "\t{"
  , "\t\tcheck_lean_arrays_zstring(idx, vec);"
  , "\t}"
  , "}"
  , ""
  , "fn void test_lean_arrays_parse_datetime() @test"
  , "{"
  , "\tforeach (idx, vec : LEAN_ARRAYS_DT_VECTORS)"
  , "\t{"
  , "\t\tcheck_lean_arrays_datetime(idx, vec);"
  , "\t}"
  , "}"
  , ""
  , "fn void test_lean_arrays_parse_tzdatetime() @test"
  , "{"
  , "\tforeach (idx, vec : LEAN_ARRAYS_TZDT_VECTORS)"
  , "\t{"
  , "\t\tcheck_lean_arrays_tzdatetime(idx, vec);"
  , "\t}"
  , "}"
  , ""
  , "fn void test_lean_arrays_parse_double() @test"
  , "{"
  , "\tforeach (idx, vec : LEAN_ARRAYS_DOUBLE_VECTORS)"
  , "\t{"
  , "\t\tcheck_lean_arrays_double(idx, vec);"
  , "\t}"
  , "}"
  ]

private def emitC3Source : String :=
  let (longRows, longItems) := flattenLongAux longArrVectors 0 [] []
  let (strRows, strItems) := flattenStringAux stringArrVectors 0 [] []
  let (intRows, intItems) := flattenLongAux intArrVectors 0 [] []
  let (boolRows, boolItems) := flattenBoolAux boolArrVectors 0 [] []
  let (zstrRows, zstrItems) := flattenStringAux zstrArrVectors 0 [] []
  let (dtRows, dtItems) := flattenLongAux dtArrVectors 0 [] []
  let (tzdtRows, tzdtItems) := flattenLongAux tzdtArrVectors 0 [] []
  let (dblRows, dblItems) := flattenDoubleAux doubleArrVectors 0 [] []
  let skipBlock := c3ArrayBlock "const LeanArraysSkipVec[] LEAN_ARRAYS_SKIP_VECTORS = {"
    (skipVectors.map formatSkipRow) "};"
  let findBlock := c3ArrayBlock "const LeanArraysFindVec[] LEAN_ARRAYS_FIND_VECTORS = {"
    (findVectors.map formatFindRow) "};"
  let unescBlock := c3ArrayBlock "const LeanArraysUnescVec[] LEAN_ARRAYS_UNESC_VECTORS = {"
    (unescVectors.map formatUnescRow) "};"
  let longItemsBlock := c3ArrayBlock "const long[] LEAN_ARRAYS_LONG_ITEMS = {"
    (longItems.map SqlSpec.Emit.c3Long) "};"
  let longVecBlock := c3ArrayBlock "const LeanArraysSliceVec[] LEAN_ARRAYS_LONG_VECTORS = {"
    longRows "};"
  let strItemsBlock := c3ArrayBlock "const String[] LEAN_ARRAYS_STRING_ITEMS = {"
    (strItems.map SqlSpec.Emit.c3Bytes) "};"
  let strVecBlock := c3ArrayBlock "const LeanArraysSliceVec[] LEAN_ARRAYS_STRING_VECTORS = {"
    strRows "};"
  let intItemsBlock := c3ArrayBlock "const int[] LEAN_ARRAYS_INT_ITEMS = {"
    (intItems.map c3Int) "};"
  let intVecBlock := c3ArrayBlock "const LeanArraysSliceVec[] LEAN_ARRAYS_INT_VECTORS = {"
    intRows "};"
  let boolItemsBlock := c3ArrayBlock "const bool[] LEAN_ARRAYS_BOOL_ITEMS = {"
    (boolItems.map SqlSpec.Emit.c3Bool) "};"
  let boolVecBlock := c3ArrayBlock "const LeanArraysSliceVec[] LEAN_ARRAYS_BOOL_VECTORS = {"
    boolRows "};"
  let zstrItemsBlock := c3ArrayBlock "const String[] LEAN_ARRAYS_ZSTR_ITEMS = {"
    (zstrItems.map SqlSpec.Emit.c3Bytes) "};"
  let zstrVecBlock := c3ArrayBlock "const LeanArraysSliceVec[] LEAN_ARRAYS_ZSTR_VECTORS = {"
    zstrRows "};"
  let dtItemsBlock := c3ArrayBlock "const long[] LEAN_ARRAYS_DT_ITEMS = {"
    (dtItems.map SqlSpec.Emit.c3Long) "};"
  let dtVecBlock := c3ArrayBlock "const LeanArraysSliceVec[] LEAN_ARRAYS_DT_VECTORS = {"
    dtRows "};"
  let tzdtItemsBlock := c3ArrayBlock "const long[] LEAN_ARRAYS_TZDT_ITEMS = {"
    (tzdtItems.map SqlSpec.Emit.c3Long) "};"
  let tzdtVecBlock := c3ArrayBlock "const LeanArraysSliceVec[] LEAN_ARRAYS_TZDT_VECTORS = {"
    tzdtRows "};"
  let dblItemsBlock := c3ArrayBlock "const double[] LEAN_ARRAYS_DOUBLE_ITEMS = {"
    dblItems "};"
  let dblVecBlock := c3ArrayBlock "const LeanArraysSliceVec[] LEAN_ARRAYS_DOUBLE_VECTORS = {"
    dblRows "};"
  String.intercalate "\n\n"
    [ String.intercalate "\n" c3HeaderAndTypes
    , skipBlock
    , findBlock
    , unescBlock
    , longItemsBlock
    , longVecBlock
    , strItemsBlock
    , strVecBlock
    , intItemsBlock
    , intVecBlock
    , boolItemsBlock
    , boolVecBlock
    , zstrItemsBlock
    , zstrVecBlock
    , dtItemsBlock
    , dtVecBlock
    , tzdtItemsBlock
    , tzdtVecBlock
    , dblItemsBlock
    , dblVecBlock
    , String.intercalate "\n" c3TestFunctions
    ] ++ "\n"

def generated : List (String × String) :=
  [("lean_arrays_conformance_test.c3", emitC3Source)]

end SqlSpec.Arrays
