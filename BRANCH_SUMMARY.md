# BRANCH_SUMMARY.md — the parity-laws branch of enriquesouza/sql_c3

Branch: `parity-laws`, local only. NOTHING is pushed; `main` is untouched.
For the owner's review. Companion docs (in the alugue tree):
`SQL_C3_CONTRIBUTION_BACKLOG.md` (the eleven laws) and
`SQL_C3_ALIGNMENT.md` (the surface comparison).

## What is on this branch

| Commit | What |
|---|---|
| `f963ff4` | Snapshot of the owner's uncommitted local work on main, taken when the branch was created. Unchanged — it is what the patches below diff against. |
| `c39b0a0` | Laws 4 + 5 — the lenient read (`parse_array_lenient[_in]`, `@scan_field_or_default`, `to_long_saturating`). |
| `23be28a` | Law 2 — release-before-response as an API shape (`pool_exec`, `pool_query_row`, `pool_query_rows`, `pool_collect_rows`, `Pool.with_connection`, `Pool.in_transaction`). |
| `acfc9ef` | Laws 6 + 10 — the bounded revive (`reset_start`/`reset_poll`, `revive_pg_connection`, `PostgresConnection.revive[_within]`) and PQfnumber quoted-name semantics in `column_index`. |
| `c50e3bd` | Tests — `test/test_lenient_read.c3` (laws 2, 4, 5), `test/test_pq_parity.c3` (laws 3 pinned as-is, 6, 7, 10, 11). |

Every law below was checked against the actual sources of the fork before
anything was written. The strict doors of the fork are its identity: where
the backlog's laws wanted lenient behavior, they landed as ADDITIVE doors,
and no existing door changed behavior (one accidental exception was caught
by the fork's own tests and reverted before commit — see "Review notes").

## The eleven laws, law by law

| # | Law | Status | Where |
|---|---|---|---|
| 1 | Checked COMMIT | **VERIFIED PRESENT** | `PostgresConnection.tx_commit` (src/pq/sql_impl.c3) checks status AND `PQcmdStatus == "COMMIT"`; answers `TX_ROLLED_BACK` on the ROLLBACK tag, `COMMAND_FAILED` on a rejected commit; `defer self._tx_in_progress = false` closes the transaction on every exit — never a silent true. Already pinned by `test_commit_says_whether_something_was_written` (test/test_pq_driver.c3), which this branch did not touch. |
| 2 | Release-before-response as API shape | **IMPLEMENTED** `23be28a` | One-checkout doors (`pool_exec`, `pool_query_row`, `pool_query_rows`, `pool_collect_rows`) give the connection back before they answer; `Pool.with_connection` / `Pool.in_transaction` hold the checkout through a body and give back on every exit path, with the release-time auto-rollback as the self-defending close. The self-defending law itself (the connection's own open flag is the only truth) was already in `Pool.release` and is tested here end to end. |
| 3 | Command-tag row-count precedence | **VERIFIED PRESENT for the stated concern; fold = NEEDS OWNER DECISION** | `exec` reads `PQcmdTuples` (src/pq/sql_impl.c3) — INSERT/UPDATE/DELETE without RETURNING never read as "no rows written"; `query` results carry `PQntuples`. The single `cmdTuples ?: ntuples` fold does NOT exist, and cannot be added inside `exec` without breaking the fork's documented contract that a row-returning command affects none — pinned by `test_pg_exec` and now by `test_exec_reports_the_command_tag`. If the fold is wanted, the additive shape is a `rows_affected()` door on the `Result` interface (touches all three drivers; third-party driver implementors would have to follow). |
| 4 | Unwrap-or-default NULL policy | **IMPLEMENTED** `c39b0a0` | `parse_array_lenient[_in]` — the PG array-literal byte parser kept (quoted commas, `\"`/`\\` and octal escapes, two-pass walk), bare NULL → empty element, multi-dimensional still refused. `Result.@scan_field_or_default` — missed column / out-of-range / before the first row → empty value. The strict doors (`parse_array`, `scan_field`) are unchanged and their refusal is pinned by tests. |
| 5 | `strtoll` saturation semantics | **IMPLEMENTED** `c39b0a0` | `to_long_saturating(String, bool*)` — optional sign, leading digits only, locale-free, clamped at the long bounds. The strict number reads (`is_decimal_integer` + `string::to_integer`) are unchanged. |
| 6 | Bounded proactive revive | **IMPLEMENTED** `acfc9ef` | `reset_start`/`reset_poll` bindings + `revive_pg_connection(PGconn, Duration)` + `PostgresConnection.revive[_within]` — non-blocking `PQresetStart`/`PQresetPoll` against the deadline, never `PQreset`; session marks cleared on revive. The other halves were verified present: dead-slot re-connect at `acquire` (dead idle connections are closed and replaced), and the empty-slot boot degradation (`warm_up` / `create_pool_fixed`: failed connect = empty slot, retried per request). The blocking doors are nowhere in the driver. |
| 7 | statement_timeout / idle_in_transaction config | **VERIFIED PRESENT; defaults = NEEDS OWNER DECISION** | `ConnectSettings.statement_timeout_ms` / `idle_in_transaction_timeout_ms` / `timezone` travel in libpq's startup `options` (src/pq/connect.c3 `startup_options`), so they hold from the first statement. Test `test_session_settings_travel_in_the_startup_message` reads them back from `pg_settings`. The fork's shape is a global `connect_settings()` struct, not per-pool configuration, and its defaults are 0 (server default), not 15 s / 30 s — making the alugue defaults the fork's defaults, or making the settings per-pool, is a behavior decision left to the owner. |
| 8 | Text-only params + typed OID memo | **VERIFIED PRESENT** | `bind_parameters_and_exec` binds every parameter as text (format 0), a null pointer binds as SQL NULL, an embedded zero byte refuses with `PARAM_BINDING_FAILED`; `register_prepared(name, command, parameter_type_oids)` declares OIDs making gapped `$n` legal — the four OIDs of the backlog (float8 701, int8 20, int4[] 1007, text[] 1009) are all in the `pq` binding (`lib/pq.c3l`); `PreparedMark` per connection is the prepare-once memo. Pinned by `test_pq_driver.c3` (unchanged). One difference from the backlog's wording: the fork's memo is keyed on the text POINTER, not the text content (documented trade-off: one pointer compare per query vs. content walk). |
| 9 | SQLSTATE carriage | **VERIFIED PRESENT** | `set_last_error` copies message AND `PG_DIAG_SQLSTATE` ('C' field) onto the connection; `last_sqlstate` carries the five chars until the next failed command. Pinned by `test_last_sqlstate` (23505, 42P01, 42601). The per-RESULT carriage of the backlog (alugue's `sqlstateText` on the answer) is the materialized-result shape the fork does not model. |
| 10 | PQfnumber column-name semantics | **IMPLEMENTED** `acfc9ef` | `column_index` now takes a quoted name (double quote anywhere in it) as quoted: quotes stripped, exact comparison; unquoted stays case-insensitive; leftmost wins in both. Before the patch a quoted name could never match (column names carry no quotes), so the change only turns a -1 into a match — no existing caller's answer changed. |
| 11 | Honest zero-row/zero-column answers | **VERIFIED PRESENT** | `num_columns`, `column_name`, `next`, `scan_field` are honest and bounds-checked (`ILLEGAL_COLUMN_ACCESS` instead of a crash or a made-up value); `unread_columns` frees the array when nothing is unread; the one `PQclear` site is `PostgresResult.close` (failed results are cleared at once by `checked_result`); `collect_rows` of an empty answer is an empty block that owns only its arena. Pinned by `test_zero_rows_answer_honestly`. No one-slot floor exists in the fork (the List capacity hint of `scan_result_in` shows no slot). |

## Test results

```
c3c build   → build/sql_c3.c3l created
c3c test    → 163 tests run — 163 passed, 0 failed (run twice)
```

Baseline for comparison: the snapshot commit `f963ff4` alone builds and
passes 148/148 (verified in a throwaway worktree before the patches were
judged). The 15 new tests are the ones of `test_lenient_read.c3` and
`test_pq_parity.c3`. The PostgreSQL half of the suite (and these two new
modules) need a live PostgreSQL: `SQL_C3_TEST_PG` overrides
`postgres://postgres@localhost/postgres`, per the fork's own project.json
(libpq from Homebrew at `/opt/homebrew/opt/libpq/lib`).

## Review notes for the owner

1. **Accidental regression, caught and reverted before commit.** While
   adding the pool doors, an edit briefly replaced the body of
   `Pool.conns_available` (it answered slots TAKEN instead of slots FREE).
   The fork's own pool tests caught it; the committed diff for
   src/sql/pool.c3 is purely additive, which `git diff f963ff4 -- src/sql/pool.c3`
   shows (no `-` lines outside the section comment).
2. **c3c 0.8.6 semantics discovered on the way.** A `defer` inside a macro
   body fires at the END of the macro expansion, not at the scope of the
   caller. A scope macro that registered the release itself gives the
   connection back before the caller's statements run — this was tried,
   is wrong, and is why laws-2 scopes are body (function-pointer) doors.
   The commit message of `23be28a` records it.
3. **Generic methods.** c3c 0.8.6 refuses generic methods (`fn ... <Row>`
   on a struct method), which is why the one-checkout doors are free
   generic functions (`pool_query_row{Row}(pool, ...)`) and not
   `Pool.query_row` — same spelling the free `query_row` family already
   uses.
4. **Type bounds.** `long.max` / `long.min` do not exist in c3c 0.8.6;
   the bounds are spelled out as constants (`LONG_MAX_VALUE` /
   `LONG_MIN_VALUE` in text.c3, `TOP_OF_LONG` / `BOTTOM_OF_LONG` in the
   test).
5. **C3 slices are end-INCLUSIVE.** `name[start : end]` includes `end`;
   the quoted-name comparison slices `name[start : end - 1]`.
6. **Open decisions (need owner's call, no code changed for them):**
   - Law 3: add a `rows_affected()` door to the `Result` interface (the
     `PQcmdTuples ?: PQntuples` fold), or keep exec's contract as is.
   - Law 6: expose the revive through the `sql::Connection` interface (a
     new interface method breaks third-party driver implementors), or
     keep it at the driver level as it is here.
   - Law 7: adopt the 15 s / 30 s defaults in `ConnectSettings`, and/or a
     per-pool settings shape.
   - Law 8: content-keyed prepared lookup as an alternative door (the
     fork keys on the text pointer by documented design).
7. **Docs.** README.md was not touched (the owner's local work has large
   uncommitted-then-snapshotted edits there); the new doors are documented
   in their doc comments. A README pass over the new doors is wanted
   before any release.

## Added after the eleven laws: native parameter binding (c444579)

A twelfth law, from the application's side: a timestamp, a real number and
an array are bound in the binary format of PostgreSQL, and no caller
formats a date or a number into text to reach the database.

| what is passed | what the server receives |
|---|---|
| `DateTime`, `TzDateTime` | `timestamptz` — the microseconds intact (text bound dropped them) |
| `double`, `float` | `float8` — the exact value (text bound kept six decimals) |
| `T[]`, `List{T}` of `long`, `int`, `double`, `bool`, `String` | the array type of the element (text bound sent `[1, 2, 3]`, which is not an array literal) |
| `long`, `int`, `bool`, `String` | text, as before |
| a null pointer | SQL NULL, as before |

Files: `src/pq/native_params.c3` (new), one dispatch line in
`bind_parameters_and_exec`, `test/test_pq_native_params.c3` and
`test/test_pq_native_bytes.c3`. 173 of 173 tests pass.

Review notes on it:

1. **A command with a native parameter does not run as a prepared
   statement**: it goes through `PQexecParams` with a format per parameter.
   Mixing binary parameters with `PQexecPrepared` is possible (it takes the
   same arrays) and was left out to keep this change to one dispatch point.
2. **Two defects were caught by reading values back, not lengths.** The
   first array header named the Oid of the array type where the element type
   belongs; the first elements were copied in the machine's byte order. Both
   passed a length-only assertion and both would have corrupted every stored
   array. The round-trip tests now compare the values.
3. **A `timestamptz` read into a `DateTime` is the wall clock of the
   session**, not the instant: on a session at `-03` the same column read
   into a `TzDateTime` answers the instant, and into a `DateTime` answers
   it three hours off. That is the fork's existing read behaviour, not a
   change of this commit — and it is why an application that reads
   timestamps into `DateTime` must pin the session to UTC
   (`connect_settings().timezone = "UTC"`). The application does; the new
   tests do. Worth a decision of its own: should `DateTime` be the instant?
4. **`c3c build` of a `source-lib` target does not type-check the sources.**
   It answers `created` for a package holding sources that do not compile,
   and does not re-emit the package when only a test changed. `c3c test` is
   the only gate here; a consumer of `build/sql_c3.c3l` runs whatever the
   last `build` emitted, stale or not — delete `build/` before trusting it.

## Added after the native binding: a pointer parameter is the value it points to

A thirteenth law, found by the application's booking stories: a parameter
that is a **non-null pointer** was bound as the **text of its address**
(`0x16b8…`), in all three drivers. The suite had only ever passed null
pointers, so it never showed. A `String*` thumbnail / note, a `double*`
amount, a `long*` dedup id would all have been written as addresses.

The fix is one generic door, `sql::param_value(any)`, beside `param_is_null`:
it follows a pointer to the value it points to (and through a pointer to a
pointer), leaves a null pointer for `param_is_null` to tell apart, and leaves
a `char*` (a zero-ended text) untouched. Each driver's bind loop now formats
`param_value(val)` instead of `val`. A non-null `double*`/`DateTime*` is thus
bound in the binary format of its element, exactly like the bare value.

| c3c 0.8.6 fact | consequence |
|---|---|
| `any` cannot be written (no non-empty initializer, no field assignment) | build the followed value with the `any_make(ptr, typeid)` builtin |
| a direct call to an `any` parameter derefs `&x` and turns a `ZString` into a slice | the unit tests pass every argument through a varargs list, the way a driver receives it |

Files: `src/sql/scanner.c3` (`param_value`), one bind-loop line in each of
`src/pq/sql_impl.c3`, `src/pq/native_params.c3`, `src/sqlite/sql_impl.c3`,
`src/mysql/sql_impl.c3`; tests `test_param_value.c3`,
`test_pq_pointer_params.c3`, `test_sqlite_pointer_params.c3`, and native
comparison/forward/pool cases in `test_pq_native_params.c3`. **187 of 187**
pass. The MySQL driver compiles with `-D MYSQL` but cannot be linked on this
machine (no `libmysqlclient`), so its one-line change is type-checked, not run.

Review notes on it:

1. **The native write/comparison of a `DateTime` depends on the session time
   zone.** A `DateTime` parameter is typed `timestamptz`; into a `timestamp
   without time zone` column the server converts by the session zone, and
   `$2 < check_out_date` converts the column by it too. The old text path
   (untyped parameter) let the server infer the column's type and did not
   depend on the zone. The application's schema is mixed (69 `timestamptz` /
   45 `timestamp` columns), so no single typing is zone-independent; the
   session must be UTC. The application now pins it once at the composition
   root (`main`), not in a domain. Measured: in a `-03` session, inserting
   `TIMESTAMPTZ '2040-09-01 09:00+00'` into a `timestamp` column stores
   `2040-09-01 06:00:00`.
2. **A consumer bug the typed reads exposed (fixed in the application, not
   here):** an unaliased `SELECT EXISTS(...)` answers a column named
   `?column?`; a row struct must carry `@SqlName("?column?")` to read it, or
   the field stays at its zero value. The fork matches columns by name.
3. **Dependency resolution is last-path-wins, not first.** When the same
   `.c3l` name exists in several `dependency-search-paths`, c3c 0.8.6 uses
   the LAST one. A consumer that vendores a patched package in `lib/` but
   also lists the fork's `build/` later will compile the fork's build, not
   the vendored copy. Keep the vendored path last, or vendor every dep.
