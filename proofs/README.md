# Formal Verification of `sql_c3` (`SqlSpec`, Lean 4 `v4.36.0`)

Because C3 has no Aeneas translator, `SqlSpec` verifies the pure parsers, text converters, scanner store rules, and calendar arithmetic of `sql_c3` using **core Lean 4 (`v4.36.0`) only** (no Mathlib, and zero `sorry`, `admit`, `axiom`, `native_decide`, `unsafe`, or `partial def`):

1. **Executable model**: each C3 rule in `src/sql/text.c3` and `src/sql/scanner.c3` gets a structurally/well-founded recursive Lean model mirroring byte-level control flow, cursors, bounds, and signed/unsigned arithmetic.
2. **Declarative spec & proofs**: an independent loop-free specification captures the intended mathematical semantics (`evalDigits`, positional sums, proleptic Gregorian calendar, `DateTime`/`TzDateTime` epoch microseconds, array token grammar, 10 integer widths, `store` destination rules), and Lean theorems prove soundness, completeness, bounds, attack-class rejections, non-mutation on errors, and cross-module equivalences.
3. **Conformance vector emission**: `lake exe gen_vectors` generates C3 test suites (`../test/lean_*_conformance_test.c3`) combining curated adversarial cases and bounded exhaustive word generation.
4. **Differential execution**: `c3c test` compiles and runs all generated vector suites alongside the existing C3 test suite.

## Modules

| Module | Functions / Rules Modeled | Theorems (`public` / `total`) | Vectors | Key Guarantees |
| --- | --- | --- | --- | --- |
| `SqlSpec.Integers` | `read_int`, `is_decimal_integer`, `to_long_saturating` | 56 / 56 | 2,165 | Soundness/completeness against positional decimal specs; `int32` / `int64` overflow safety; saturation bounds & sign negation; rejection of `0x`/`0b`/`0o` radix prefixes, blanks, NUL, signs (when unsigned), and negative cursors; cursor non-mutation on `PARSE_ERROR`; canonical decimal injectivity. |
| `SqlSpec.Timestamps` | `days_in_month`, `is_leap_year`, `days_from_civil`, `build_datetime`, `with_gmt_offset`, `parse_timestamp`, `set_time` floor div | 70 / 75 | 917 | Proleptic Gregorian leap-year/century rules & `int32` safety; sound/complete timestamp grammar; `T`/`' '` & `Z`/`z`/`+00:00` equivalence; sub-second zero-padding & >6-digit truncation; mutual exclusion of `Z` and `+/-` offsets; timezone range (`[-43200, 50400]`, `m,s < 60`); exact UTC microsecond epoch (`DateTime` & `TzDateTime`) incl. pre-1970 sub-seconds kept exact; canonical round-trip incl. negative years. |
| `SqlSpec.Arrays` | `skip_blanks`, `find_array_element`, `unescape_element`, `parse_array`, `parse_array_lenient`, 2-pass policy (`check_array_element` / `count_and_check` + `read_array_element`), `parse_long`, `parse_int32`, `convert_bool`, `zstr_prefix`, `DateTime` / `TzDateTime` / `double` array conformance | 70 / 123 | 1,014 | Signed cursor rejection (`at < 0`); unique token decomposition (`bodyTokens_unique`); `unescape_len` = output length ≤ input length & 2-pass buffer equivalence; octal mod-256 wrap & NUL-smuggling `ZString` truncation; arbitrary-position rejection of unquoted `{`, `}`, `"`, `\`, trailing junk, and strict quoted `"NULL"` in numeric arrays; strict ⊆ lenient monotonicity; pass-1/pass-2 equivalence on unquoted elements + documented pass-1 quoted skip; typed array conformance (`long`, `String`, `int`, `bool`, `ZString`, `DateTime`, `TzDateTime`, `double`). |
| `SqlSpec.OtherText` | `is_decimal_integer`, `to_long_saturating`, `read_int`, `skip_blanks`, `convert_value`, `convert_number` (all 10 C3 int widths), `store` | 37 / 64 | 1,457 | Cross-module equivalences (`Integers.readIntSigned`, `Integers.toLongSaturatingModel`, `Arrays.skipBlanksSigned`, `Arrays.parseLong`); leading-zero invariance in `to_long_saturating`; negative cursor & `PARSE_ERROR` non-mutation; `read_int` overflow/sign/radix proofs; `convertBool` exact true-set & silent-`false` theorem; all 10 int widths (including unsigned `-0` rejection); `store` ptr vs value allocation/nullification, `TYPE_MISMATCH`, `UNSUPPORTED_SCAN_TYPE`, and destination non-mutation on `PARSE_ERROR`. |
| **Total** | | **233 / 318** | **5,553** | Zero `sorry` / `admit` / `axiom` / `native_decide` / `unsafe` / `partial`. |

## C3 Bugs Found and Fixed

1. **`src/sql/text.c3` — `parse_timestamp` mutual exclusion (`Z`/`z` followed by `+/-` offset)**:
   Two sequential `if` blocks previously allowed inputs like `"2026-11-28 09:31:57Z+02:00"` and `"2026-11-28T09:31:57z-03"`, silently overwriting `tz_seconds` instead of returning `PARSE_ERROR~`. Changed to `else if`.
2. **`src/sql/text.c3` — `parse_timestamp` timezone minute/second bounds**:
   `tz_m` and `tz_s` were read as 2 digits without checking `tz_m > 59 || tz_s > 59`, accepting inputs like `"2026-11-28 09:31:57+00:99:99"`. Added `if (tz_m > 59 || tz_s > 59) return PARSE_ERROR~;`.
3. **`src/sql/text.c3` — `parse_timestamp` negative year lower bound**:
   Read up to 6 digits and checked `year > 9999` without checking `year < -9999`, accepting `"-10000-01-01"` down to `"-999999-01-01"`. Fixed to `if (year < -9999 || year > 9999) return PARSE_ERROR~;`.
4. **`src/sql/text.c3` — `days_in_month` out-of-range `month` guard**:
   Called `Month::from_ordinal(month - 1)` unconditionally; added `if (month < 1 || month > 12) return 0;`.
5. **`src/sql/text.c3` — pre-1970 sub-second wall-clock corruption (`build_datetime`) & stdlib `DateTime.set_time`**:
   `datetime::at` (`DateTime.set` -> `DateTime.set_time`) in the C3 standard library (`lib/std/time/datetime.c3`) previously used `Time.to_seconds()` (truncation toward zero) before `gmtime_r` and remainder subtraction, shifting pre-1970 timestamps with `usec > 0` (e.g. `"1969-12-31 23:59:59.5"`) forward by 1 second with negative `usec = -500000`. Fixed `DateTime.set_time` to use exact 64-bit integer Euclidean floor division by `(long)time::SEC`, and replaced `datetime::at` in `src/sql/text.c3` with pure-integer `days_from_civil` + `build_datetime`.
6. **`src/sql/text.c3` — negative `sz` cursor/index guards in `read_int`, `skip_blanks`, and `find_array_element`**:
   Added `start < 0` check in `read_int` (returning `PARSE_ERROR~` without mutating `*i`) and `i < 0` / `at < 0` bounds guards in `skip_blanks` and `find_array_element` to prevent negative slice panics.

### Documented Intentional / Preserved C3 Behaviors

- **Empty unquoted array slots**: `find_array_element` leaves `end == start` when `skip_blanks` lands on `,`, so `parse_array{String}` accepts `"{,a,,b}"` as `["", "a", "", "b"]` (explicitly pinned by `test/test_reflect.c3`), whereas numeric `parse_array{long}` / `parse_array{int}` reject empty elements as `PARSE_ERROR~`.
- **Two-pass `parse_array` quoted skip**: pass 1 (`check_array_element`) skips `convert_element` for quoted items (and `String`/`ZString`/`Scannable`), so `"{1,\"bad\"}"` fails only in pass 2 during allocation (cleaned up by `release_array` for `String`/`ZString`).
- **Permissive `bool` conversion**: `convert_element{bool}` and `convert_value_in` (`bool`) accept only `"1"`, `"t"`, and `"true"` as `true` and map all other non-NULL strings (`"false"`, `"2"`, `"TRUE"`, `"yes"`, etc.) to `false` without error.

## Reproducible Commands

From the repository root, with `lake` from an [elan](https://github.com/leanprover/elan) install on the `PATH`:

```sh
cd proofs
lake build
lake exe gen_vectors
grep -rnE '\b(sorry|admit|axiom|native_decide|unsafe|partial)\b' SqlSpec
cd .. && c3c test
```

`lake exe gen_vectors` rewrites `../test/lean_*_conformance_test.c3`; a second run leaves them unchanged.
