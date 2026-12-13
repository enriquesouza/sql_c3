# sql_c3

Unified SQL interface, connection pool, and compile-time struct scanner for [C3](https://c3-lang.org) (`0.8.x`) supporting PostgreSQL, SQLite 3, and MySQL 8+, with Lean 4 formal proofs ([`proofs/`](./proofs/README.md)).

- **Unified driver interface**: Swap between `"postgres"`, `"sqlite"`, and `"mysql"` using the same `sql::Connection`, `sql::Pool`, and `sql::Result` APIs.
- **Compile-time struct mapping**: `sql::query_rows_in{Row}`, `sql::query_row_in{Row}`, and `sql::scan_row_in{Row}` map columns by name into typed C3 structs (including `DateTime`, `TzDateTime`, `Maybe{T}`, nested structs, and arrays).
- **Arena-friendly**: `_in` query variants allocate row buffers and scanned strings directly in your request arena (`tmem` / custom `Allocator`).
- **Thread-safe connection pool**: Mutex-guarded idle queue outside blocking `connect()` calls, rollback on release, dead-socket replacement, and bounded waiter queue.
- **Lean 4 formally verified**: Strict integer, array, and timestamp parsers backed by 233 public (318 total) Lean 4 theorems and 5,553 conformance vectors.

## Table of Contents

- [Supported Databases](#supported-databases)
- [Download & Install](#download--install)
- [Quick Start](#quick-start)
- [Implementation Examples](#implementation-examples)
- [Connection Pool](#connection-pool)
- [API, Scanning & Reflection](#api)
- [Drivers](#drivers)
- [Benchmarks](#benchmarks)
- [Formal Verification](#formal-verification)
- [License](#license)

## Supported Databases

| Database | Driver ID | C Library | Status |
| --- | --- | --- | --- |
| PostgreSQL | `"postgres"` | `libpq` | Ported to C3 `0.8.x` and covered by live & mock tests |
| SQLite 3 | `"sqlite"` | `sqlite3` | Ported to C3 `0.8.x` and covered by live & `:memory:` tests |
| MySQL 8+ | `"mysql"` | `mysql-client` | Ported to C3 `0.8.x` (`-D MYSQL`; not tested against a live server on this version) |

*(Originally forked from [louis77/sql_c3](https://github.com/louis77/sql_c3) under the MIT license and upgraded from C3 0.6 to C3 0.8.x with compile-time reflection, leak-checked test suites, and Lean 4 proofs.)*

---

## Download & Install

### 1. System C Libraries

Install the C client libraries for the database drivers you plan to use:

- **macOS (Homebrew)**: `brew install libpq sqlite` *(add `mysql-client` for MySQL)*
- **Ubuntu / Debian**: `sudo apt install libpq-dev libsqlite3-dev` *(add `libmysqlclient-dev` for MySQL)*
- **Fedora / RHEL**: `sudo dnf install postgresql-devel sqlite-devel`

### 2. Option A — Add to your C3 project (prebuilt `.c3l` packages)

In your application directory, fetch the vendor bindings (`pq`, `sqlite3`) and download [`sql_c3.c3l`](https://github.com/enriquesouza/sql_c3/releases/download/v0.3.0/sql_c3.c3l), [`json_c3.c3l`](https://github.com/enriquesouza/json_c3/releases/download/v0.1.0/json_c3.c3l), and [`maybe_c3.c3l`](https://github.com/enriquesouza/maybe_c3/releases/download/v0.1.0/maybe_c3.c3l) into `lib/`:

```sh
mkdir -p lib
(cd lib && c3c vendor-fetch pq sqlite3)
curl -fSL https://github.com/enriquesouza/sql_c3/releases/download/v0.3.0/sql_c3.c3l -o lib/sql_c3.c3l
curl -fSL https://github.com/enriquesouza/json_c3/releases/download/v0.1.0/json_c3.c3l -o lib/json_c3.c3l
curl -fSL https://github.com/enriquesouza/maybe_c3/releases/download/v0.1.0/maybe_c3.c3l -o lib/maybe_c3.c3l
```

Register the dependencies in your `project.json`:

```json
{
  "dependency-search-paths": [ "lib" ],
  "dependencies": [ "sql_c3", "pq", "sqlite3", "json_c3", "maybe_c3" ],
  "linker-search-paths": [
    "/opt/homebrew/opt/libpq/lib",
    "/opt/homebrew/opt/sqlite/lib"
  ]
}
```

> On macOS Intel use `/usr/local/opt/...`. On Linux, `libpq` and `libsqlite3` live in standard linker directories so `linker-search-paths` can usually be omitted.

### 2. Option B — Build & test from source

```sh
git clone https://github.com/enriquesouza/sql_c3
cd sql_c3
mkdir -p lib

(cd lib && c3c vendor-fetch pq sqlite3)
curl -fSL https://github.com/enriquesouza/json_c3/releases/download/v0.1.0/json_c3.c3l -o lib/json_c3.c3l
curl -fSL https://github.com/enriquesouza/maybe_c3/releases/download/v0.1.0/maybe_c3.c3l -o lib/maybe_c3.c3l

c3c build            # Outputs build/sql_c3.c3l
c3c test             # PostgreSQL tests use postgres://postgres@localhost/postgres by default
c3c test -D MEMCHECK # Report heap allocations / leaks per test
c3c benchmark bench  # Run -O3 native benchmarks (self-contained using :memory: SQLite)
```

#### Test environment variables & driver feature flags

| Variable | Default |
| --- | --- |
| `SQL_C3_TEST_PG` | `postgres://postgres@localhost/postgres` |
| `SQL_C3_TEST_SQLITE` | `sql_c3_test.sqlite` |

- Leave out PostgreSQL or SQLite at compile time with `-D NO_PQ` or `-D NO_SQLITE`.
- Enable MySQL 8+ by running `(cd lib && c3c vendor-fetch mysql8)`, then `cd with-mysql && c3c test` (or pass `-D MYSQL` with `mysql8` in `dependencies`).

---

## Quick Start

```c3
module example;

import sql;
import std::collections::list;
import std::io;

struct Item
{
	long id;
	String name;
	double price;
	bool active;
}

fn void? run_demo()
{
	sql::Connection conn = sql::open("sqlite", ":memory:")!;
	defer conn.close();

	conn.exec("CREATE TABLE items (id INTEGER PRIMARY KEY, name TEXT NOT NULL, price REAL NOT NULL, active INTEGER NOT NULL)")!;
	conn.exec("INSERT INTO items (id, name, price, active) VALUES (?, ?, ?, ?)", 1L, "Starter Kit", 49.90, 1)!;

	@pool()
	{
		// Read one row directly into a struct allocated inside tmem
		Item found = sql::query_row_in{Item}(tmem, conn, "SELECT id, name, price, active FROM items WHERE id = ?", 1L)!;
		io::printfn("Item #%d: %s ($%.2f)", found.id, found.name, found.price);
	};
}
```

---

## Implementation Examples

### 1. Connection pool + nullable `Maybe{T}` fields (PostgreSQL)

Use `sql::create_pool_with_wait` at startup, acquire connections per request, map nullable columns into `Maybe{T}` struct fields, and bind nullable parameters with `maybe_c3::bind_the_value`:

```c3
import maybe_c3;
import sql;
import std::collections::list;
import std::collections::maybe;
import std::time;

struct AccountRow
{
	long id;
	String email;
	Maybe{String} display_name;
	DateTime created_at;
}

fn void? fetch_recent_accounts(sql::Pool* pool, Allocator arena, String filter_email)
{
	sql::Connection conn = pool.acquire()!;
	defer (void)pool.release(conn);

	List{AccountRow} rows = sql::query_rows_in{AccountRow}(
		arena,
		conn,
		"SELECT id, email, display_name, created_at FROM accounts ORDER BY created_at DESC LIMIT $1",
		20L
	)!;

	// Bind a Maybe{T} parameter cleanly as value or SQL NULL
	Maybe{String} nickname = {};
	maybe_c3::set_the_value(&nickname, "Starter");
	conn.exec("UPDATE accounts SET display_name = $1 WHERE email = $2", maybe_c3::bind_the_value(&nickname), filter_email)!;
	(void)rows;
}
```

### 2. Transactions with explicit rollback on failure

```c3
fn void? transfer_inventory(sql::Connection conn, long from_id, long to_id, int qty)
{
	conn.tx_begin()!;
	if (catch err = conn.exec("UPDATE stock SET qty = qty - ? WHERE id = ?", qty, from_id))
	{
		(void)conn.tx_rollback();
		return err~;
	}
	if (catch err = conn.exec("UPDATE stock SET qty = qty + ? WHERE id = ?", qty, to_id))
	{
		(void)conn.tx_rollback();
		return err~;
	}
	conn.tx_commit()!;
}
```

### 3. Row-by-row streaming scan

```c3
fn void? stream_rows(sql::Connection conn)
{
	Result res = conn.query("SELECT 1 AS a_num, 'hello' AS a_string, NULL AS a_null")!;
	defer res.close();

	while (res.next())
	{
		int num;
		String text;
		int* optional_num = null;
		res.scan(num, text, optional_num)!;
		mem::free(text.ptr); // Manual `scan` strings are heap-copied; `_in` struct queries avoid manual free
	}
	res.finished()!;
}
```

## Connection Pool

There is a connection pool available. Connections are opened lazily, up to the maximum given to the pool, and a released connection is reused by the next `acquire`.

```c3
import sql;
import std::time;

fn void? run()
{
	// Instead of a connection, create a pool. You pass the greatest number of
	// connections it opens, how long a released connection may stay unused,
	// and how long a caller waits for a connection when the pool is full.
	sql::Pool*? made = sql::create_pool_with_wait("postgres", "postgres://postgres@localhost/postgres",
		16,                   // maximum open connections
		1000 * time::MS,      // idle timeout
		30 * time::SEC        // wait for a free connection up to this long
	);
	if (catch err = made) { return err~; }
	sql::Pool* pool = made;
	defer (void)pool.free();

	// Open eight connections now, before the first request needs one, so that
	// no request waits for a connect. A connect that fails is not an error:
	// its slot stays empty, and the acquire that needs it connects again.
	pool.warm_up(8);

	// Take a connection. When the pool is full, this waits for one to be
	// released, up to the wait given above, and then answers POOL_EXHAUSTED.
	sql::Connection? taken = pool.acquire();
	if (catch err = taken) { return err~; }
	sql::Connection conn = taken;
	defer (void)pool.release(conn);

	// [... do some work ...]
}
```

`create_pool` takes the first four arguments only, and does not wait: a full pool answers `POOL_EXHAUSTED` at once, as it always did.

`warm_up(count)` opens connections ahead of time, so that the next `acquire` does not have to: it opens up to `count` connections and leaves them idle in the pool, ready to be taken. Call it right after creating a pool, when the program starts. `count` says how many to open, not how many the pool must hold: connections it already has are left alone, and only free slots are filled, so `warm_up` never makes the pool exceed its maximum. The connects run one after the other, on the calling thread, so the call takes as long as they take together. A connect that fails is not an error, and does not stop the ones after it: each slot gets one attempt, and the slot of a failed connect stays empty. The answer says how many were opened, which may be less than `count`, and a connection opened now is an idle connection like any other: it is closed once it has been idle for the idle timeout, so a pool that is warmed up and then left alone is cold again by then. With a zero idle timeout nothing is kept idle, and `warm_up` opens nothing.

`create_pool_fixed` takes the same five arguments as `create_pool_with_wait`, plus `open_at_start`: it answers a pool with that many connections already open, warmed up before it is returned, so its first requests find their connections open. More than the maximum opens the maximum; a connect that fails leaves its slot empty, so the pool comes up with the connections it could open, and the acquire that needs the rest connects again.

Take a connection and release it in the same scope, `defer` makes that easy, so that the pool does not run out. A `defer` cannot rethrow, hence the `(void)` on the two calls above: a failure to free is not reported there.

The pool may be shared by threads. One mutex guards its lists, and nothing slow is done while it is held:

- A connection is opened **outside** the mutex, on the thread that asked for it. Its slot is reserved first, so the pool never opens more than it may. A database that is slow to answer does not hold up the other threads.
- A caller that waits for a free connection sleeps on a condition variable, with a deadline. Every event that frees a slot wakes one waiter.
- A connection is **never handed out with a transaction open**. `release` rolls back an open transaction before pooling the connection. If the rollback fails, the connection is closed instead, and `release` answers the fault of the rollback.
- A connection whose socket is gone (`Connection.is_dead()`) is closed when it is found, on `acquire` or on `release`, and a new one takes its place. Nothing is sent to find out: a connection whose socket died quietly is found out by its next command failing.

The drivers use `mem` only, never the temp allocator, so a connection can be opened and used from any thread without enabling a temp allocator there. Memory that a thread allocated has to be released by that same thread: acquire, use and release a connection on one thread.

A connection that stays idle for longer than the idle timeout is closed. The pool has no thread of its own for that: it closes expired connections as part of the next `acquire` or `release`, on the thread that uses the pool. An idle pool keeps its connections until it is used again, or until `free` is called. Call `free` only after every user of the pool is done.

An idle timeout of zero closes every connection as soon as it is released. `conns_closed` counts the connections the pool has closed, by expiry or because they were broken. `conns_pooled` and `conns_available` take the mutex, so they are exact while threads share the pool.

## API

```c3
// The driver_id is registered by the respective driver module.
// See the drivers section for how to register a custom driver.

interface Connection
{
	fn void         close();
	fn void?        ping();
	fn Result?      query(String command, args...);

	// Runs a command and answers how many rows it affected. A command that
	// returns rows affects none: use `query` for those.
	fn sz?          exec(String command, args...);

	fn String       last_error();

	// The SQLSTATE of the last failed command on this connection: five
	// characters, such as 23505 for a duplicate key. It is empty when there
	// was no failed command, or when the driver has no such code. Like
	// `last_error`, it stays until another command fails.
	fn String       last_sqlstate();

	// True when the connection is known to be broken, without a round trip.
	// False only means that nothing has shown it broken so far: a connection
	// whose socket died quietly is found out by its next command failing.
	fn bool         is_dead();

	// Optionally, start, commit or rollback transactions
	fn void?        tx_begin();
	// Commits the transaction. A statement that failed in it has aborted it:
	// the server then rolls the transaction back instead of committing it,
	// and nothing is written. tx_commit answers TX_ROLLED_BACK for that,
	// instead of reporting a commit of which nothing remains.
	fn void?        tx_commit();
	fn void?        tx_rollback();
	fn bool         tx_in_progress();
}

// Opens a connection.
// UNKNOWN_DRIVER: no driver is registered under driver_id.
fn Connection? open(String driver_id, String connection_string);

interface Result
{
	fn sz          num_columns();

	// Name of a column, by its zero-based position. The name is only valid until `close`.
	fn String?     column_name(sz fieldnum);
	// Position of the column with a name, or NOT_FOUND~ if there is none.
	fn sz?         column_index(String name);

	// Moves to the next row, the first one included, and answers whether there
	// is a row to read. It answers false when there are no more rows, and just
	// the same when the driver fails: `finished`, after the loop, tells which.
	fn bool         next();
	fn void?        scan(dests...);
	fn void?        scan_field(sz fieldnum, any dest);

	// The text of a column of the current row, as a view into the memory of
	// the result and not a copy. The view is valid until the next `next`, and
	// until `close`: copy it to keep it. Empty `Maybe` when the column is NULL;
	// `ILLEGAL_COLUMN_ACCESS~` when there is no current row or no such column.
	fn Maybe{String}? column_text(sz fieldnum);

	// Whether the column of the current row is NULL. `ILLEGAL_COLUMN_ACCESS~`
	// when the result has no such column or there is no current row.
	fn bool?        column_is_null(sz fieldnum);

	fn void         close();

	// Call it after the loop over `next()`: it answers COMMAND_FAILED when
	// the result ended because the driver failed while producing its rows,
	// with the rows read being only a part of the answer, and nothing when
	// the result ended because there were no more rows. Call it once, before
	// `close`; calling it before the end answers nothing.
	fn void?        finished();

	// The size of the answer, when the driver knows it before any row is
	// read: rows and the sum of the text of every column of every row.
	// `NOT_IMPLEMENTED~` when the driver cannot tell — a result that is not
	// whole in the client yet cannot be sized. `collect_rows` makes one block
	// of it; otherwise its arena grows a page at a time.
	fn AnswerSize?  answer_size();
}

interface Scannable
{
	fn void?        decode(String raw_value);
}

struct Pool {}

fn Pool*?        create_pool(String driver_id, String connection_string, sz max_open_conns, Duration max_idle_timeout);
fn Pool*?        create_pool_with_wait(String driver_id, String connection_string, sz max_open_conns, Duration max_idle_timeout, Duration wait_timeout);
fn Pool*?        create_pool_fixed(String driver_id, String connection_string, sz max_open_conns, Duration max_idle_timeout, Duration wait_timeout, sz open_at_start);
fn void?         Pool.free();
fn Connection?   Pool.acquire();
fn void?         Pool.release(Connection conn);
// Opens up to `count` connections and leaves them idle in the pool. Answers
// how many were opened.
fn sz            Pool.warm_up(sz count);
fn sz            Pool.conns_pooled();
fn sz            Pool.conns_available();

// The faults that the functions above may answer
excuse CONNECTION_FAILURE, NOT_IMPLEMENTED, COMMAND_FAILED, PARAM_BINDING_FAILED,
	UNSUPPORTED_SCAN_TYPE, UNSUPPORTED_BIND_TYPE, ILLEGAL_COLUMN_ACCESS, PREPARE_FAILED,
	UNKNOWN_ERROR, TX_ALREADY_IN_PROGRESS, UNKNOWN_DRIVER, POOL_EXHAUSTED, TYPE_MISMATCH,
	// The text of a column is not a value of the type it is scanned into
	PARSE_ERROR,
	// A transaction was not committed: a statement had failed in it, which
	// aborted it, so the server rolled it back on tx_commit instead
	TX_ROLLED_BACK;
```

Every function above that may fail answers an optional. A fault is written as `sql::COMMAND_FAILED`, and `last_error()` has the message of the database for the last command that failed on the connection.

### Query arguments

All drivers bind the arguments to the parameters of the command. Nothing is ever interpolated into the command text. Any value whose type has a `%s` format can be bound, and it is sent to the database as text. The driver of PostgreSQL lets the server infer the type of each parameter from where it is used in the command.

A parameter passed as a null pointer is bound as SQL `NULL`:

```c3
int* none = null;
Result? made = conn.query("SELECT $1::int IS NULL AS is_null", none);
if (catch err = made) { return err~; }
Result res = made;
```

The SQL syntax of a parameter is the database's own, and is never rewritten. PostgreSQL uses `$1`, `$2` and so on. MySQL uses `?`. SQLite accepts `?`, `?N`, `:N`, `@N` and `$N`, where `N` is the number of the parameter, starting at 1.

> [!WARNING]
> A `?` sent to PostgreSQL is a syntax error. `?` is the spelling of MySQL and SQLite; on PostgreSQL write `$1`, `$2`, ... instead.

### Scanning results

The following types are supported as scanning destinations:

```
String
ZString
bool
int int128 long short ichar
uint uint128 ulong ushort char
double
float
DateTime
TzDateTime
long[] int[] double[] bool[] String[]

String*
ZString*
bool*
int* int128* long* short* ichar*
uint* uint128* ulong* ushort* char*
double*
float*
DateTime*
TzDateTime*
long[]* int[]* double[]* bool[]* String[]*
```

A `DateTime` is read from the text of a date or of a timestamp: its calendar fields are the ones written, and `time` is the instant they mean, counted from the UTC epoch. A `TzDateTime` also keeps the offset written in the text, in seconds east of UTC, or zero when the text has none. Microseconds are kept, and a date or a time that does not exist, such as February 30, is refused with `PARSE_ERROR`.

Call `close` on a result **once**, when you are done with it, and before the connection is closed: `close` releases the result itself, so a result used after its `close`, or closed twice, is a use-after-free. A string that was scanned out of it stays valid.

Use `Result.scan()` to scan into any of these types:

- A destination that is a pointer is set to `null` when the column is SQL `NULL`. Otherwise it receives the value, and the pointer is allocated when it was `null`.
- A destination that is not a pointer receives the zero value of its type when the column is SQL `NULL`.

A string is a copy on the heap, so it stays valid after the result is closed. The caller owns it, and releases it with `mem::free` on the `ptr` of the `String`, or on the `ZString` itself. Release a pointer destination as well: the value it points to, then the pointer.

An array is read from the text of a PostgreSQL array column: `{1,2,3}` or `{"a b","c\"d"}`. An element that is `NULL` is refused, since a slice has no place for it. When a struct is read (see below), the element type may be any type on this list, also as a `List`.

Other types answer `UNSUPPORTED_SCAN_TYPE`, unless they implement `Scannable`, see below.

### A result that ended by failing

`next()` answers false at the end of the rows, and just the same when the driver fails while producing them: a statement that fails on its hundredth row ends the loop as an empty result would, and the rows read so far are a truncated answer, not the result. `finished()` tells the two apart. Call it after the loop, once, before `close`; before the end it answers nothing.

```c3
	while (res.next())
	{
		// [... read the rows ...]
	}

	if (catch err = res.finished())
	{
		// The rows read are only a part of the answer. `last_error` says why.
		io::printfn("The answer was cut short: %s", conn.last_error());
	}
```

The PostgreSQL driver answers nothing, whatever happened: it receives a whole command before it answers a result, so a result of its ends by running out of rows and in no other way. SQLite and MySQL produce their rows one at a time, and answer `COMMAND_FAILED` here when the statement failed on the way. `query_rows`, `query_row` and their arena versions below ask `finished()` for you: a command that fails mid-result answers its fault, with the rows read so far released, instead of a short list.

### Reading a column as text

`column_text(fieldnum)` answers a `Maybe{String}` with the text of a column of the current row (empty `Maybe` when the column is SQL `NULL`), and `column_is_null(fieldnum)` answers whether that column is SQL `NULL`. Both answer `ILLEGAL_COLUMN_ACCESS` when there is no current row or no such column. The text is a view into the memory of the result, and not a copy: it is valid until the next `next()`, and until `close()`. Copy it to keep it.

```c3
	while (res.next())
	{
		if (res.column_is_null(1) ?? false)
		{
			// The note is NULL: there is no text to read.
			continue;
		}

		// A view: valid until the next `next`, and until `close`.
		Maybe{String}? maybe_note = res.column_text(1);
		if (catch err = maybe_note) { return err~; }
		String note = maybe_note.get() ?? "";

		// A copy of it, which stays valid and is the caller's to release.
		String kept = note.copy(mem);
		defer mem::free(kept.ptr);

		// [... use kept ...]
	}
```

A value that is scanned is copied through this view, once, into the destination it is given: `scan_row_in` below takes its allocator there.

### Scanning into structs

The convenience macro `Result.@scan_struct()` scans the whole row into a struct. Each field is matched to the column with the same name, or with the name given by `@SqlName`. The order of the columns in the result does not matter, and a field without a column is left as it is. Two attributes modify the scanning:

```c3
struct AccessKey {
	String group    @SqlName("grp");
	String key      @SqlOmit;
	String ts       @SqlName("updated_at");
	String name;
	String type;
}

fn void? run(sql::Connection conn)
{
	String cmd = `SELECT 'vt' as grp, '1234' as key, 'now' as updated_at, 'John' as name, 'person' as type`;
	Result? made = conn.query(cmd);
	if (catch err = made) { return err~; }
	Result res = made;
	defer res.close();

	if (res.next())
	{
		AccessKey ak;
		if (catch err = res.@scan_struct(ak)) { return err~; }

		// [... use ak ...]

		// Release the strings that were scanned into ak
		sql::@free_scanned(ak);
	}
}
```

- `@SqlName(columnname)` is the name of the column that maps to this field. The default is the name of the struct field.
- `@SqlOmit` leaves this field untouched.

`@scan_struct` reads a row by the rules of `scan_row`, which follow.

### Scanning a whole row at compile time

`query_rows` reads the fields of the struct at compile time, with `$Type::members`, and calls `scan_field` once for every field that matches a column. There is no table of members to look up at runtime, and a field that cannot be a column costs nothing. `query_row` answers the first row, or the fault `NOT_FOUND` when there is none.

```c3
struct Item
{
	long id;
	String title;
	String* description;   // nullable column: null is SQL NULL
	DateTime created_at;
	TzDateTime updated_at;
	int[] filters;
	String[] images;
	List{String}* tags;    // a list, by value or by pointer, is read as an array

	int page;              // not a column: left untouched
}

fn void? items(sql::Connection conn)
{
	String cmd = `SELECT * FROM item WHERE owner_id = $1`;
	List{Item}? made = sql::query_rows{Item}(conn, cmd, (long)42);
	if (catch err = made) { return err~; }
	List{Item} rows = made;

	foreach (&row : rows)
	{
		// [... use row ...]
	}

	// The strings and the arrays of the rows are copies on the heap. Release
	// each row, then the list.
	foreach (&row : rows) sql::@free_scanned(row);
	rows.free();
}
```

The rules of `scan_row`, of `query_rows`, of `query_row` and of `@scan_struct`:

- A field is matched to the column with the same name, or to the column named by `@SqlName`. The order of the columns does not matter.
- A field that is a struct is entered, and its fields are matched the same way, to any depth: a struct may be composed of other structs, as the mirror of a table that is composed of a public and a protected part. A pointer to a struct is never entered.
- A field that is an array is read when its element type can be read, as `T[]`, as `List{T}`, or as a pointer to either of them. A `NULL` column gives an empty array, an empty list, or a null pointer.
- A field whose type cannot be read is skipped without an error: a struct may hold the parameters of a search, or the result of a join, next to its columns. A field tagged `@SqlOmit` and a field without a column are left untouched as well.
- A field is matched by name alone. When two fields ask for the same name, both get the value: the struct that was meant to hold the result of a join gets the columns of the row itself. Tag such a field with `@SqlOmit`.

The strings and the arrays of the rows are on the heap, so they stay valid after the connection goes back to a pool. The caller owns them: release every row with `@free_scanned`, by value or by pointer, then the list with `free`. Do not release a struct that was never read, or whose fields were assigned literals: its fields may hold strings that something else owns. What the `decode` of a custom type allocated is for that type to release.

### Reading rows into an arena

`collect_rows` is the arena without the ceremony: the library asks the result for the size of the answer — PostgreSQL knows it, for its results are whole in the client by then — makes **one block** for it, reads the whole answer into it, and hands the list back with the arena it lives in. A driver that cannot tell (SQLite, MySQL) gets an arena that grows a page at a time. Either way: one call to `free` releases the rows, their strings and arrays, the list, and the arena — no `@free_scanned` per row, no allocator to name:

```c3
sql::Rows{Item}? made = sql::collect_rows{Item}(conn, `SELECT * FROM item WHERE owner_id = $1`, (long)42);
if (catch err = made)
{
	// A command that fails answers its fault here; nothing is kept.
	return err~;
}
sql::Rows{Item} rows = made;
foreach (&row : rows.items)
{
	// [... use row ...]
}
// One call releases the rows, their strings, the list and the arena's pages.
rows.free();
```

The rows stay valid until that call, wherever they are taken: the arena is not tied to a scope. Nothing in it may be given to `@free_scanned` or `mem::free`.

To choose the allocator yourself — a scope, a budget, an arena of your own — `query_rows_in` and `query_row_in` take the allocator the answer is read into, as their first argument:

```c3
fn List{Row}? query_rows_in(Allocator allocator, sql::Connection conn, String command, args...) <Row>
fn Row?        query_row_in(Allocator allocator, sql::Connection conn, String command, args...) <Row>
```

A repository that reads one query at a time does not need to hold a connection for that: `pool_query_rows_in` and `pool_query_row_in` are the one-query-one-checkout doors of the pool with the allocator first, so a read is a few lines and its rows go with the arena of the request:

```c3
if (try Item item = sql::pool_query_row_in{Item}(arena, pool, cmd, item_id))
{
	*out = item;
	return true;
}
return false;
```

With an arena, the whole answer is one piece of memory, which the arena frees at once: nothing in it is released a row at a time, and a fault halfway releases what was read. The idiomatic arena is the temp allocator, in a pool the size of the answer:

```c3
import sql;
import std::collections::list;

fn void? items(sql::Connection conn)
{
	String cmd = `SELECT * FROM item WHERE owner_id = $1`;

	// The whole answer is one piece of memory, which the arena frees at once.
	mem::@pool_init(mem, 8 * mem::MB)
	{
		List{Item}? made = sql::query_rows_in{Item}(tmem, conn, cmd, (long)42);
		if (catch err = made)
		{
			// A command that fails, before its first row or after any of
			// them, answers its fault here. The rows read so far went with
			// the pool: nothing is left to release by hand.
			return err~;
		}
		List{Item} rows = made;

		foreach (&row : rows)
		{
			// [... use row ...]
		}

		// A single row, read into the same pool: the first row, or
		// NOT_FOUND when there is none, and the fault of a command that
		// failed before it.
		Item? one = sql::query_row_in{Item}(tmem, conn, cmd, (long)42);
		if (catch err = one) { return err~; }

		// [... use one ...]
	};
	// Here the pool is gone, and the rows with it.
}
```

Do not call `@free_scanned`, nor `mem::free`, on a row of such a list: they would hand the arena's memory to the heap. The rows stay valid only as long as their allocator lives: a row must not outlive the pool it was read into, nor escape the scope of `@pool_init`.

The pool is one block of the size given to `@pool_init`; what no longer fits in it is taken from the allocator behind the pool, one allocation each, as with `mem`. So size the pool for the answer: one that is too large only reserves memory, and one that is too small spends it. For an arena you keep, take the `DynamicArenaAllocator` of the standard library, whose pages beyond the first keep the arena's one-piece behaviour. The `BackedArenaAllocator` suits a different job — save points with `mark` and `reset` — and for a whole answer it is the wrong one: past its first block it asks its backing allocator once per value. An arena of your own, read into by hand:

```c3
fn void? items_in_an_arena(sql::Connection conn)
{
	allocators::BackedArenaAllocator*? made = allocators::new_backed_allocator(mem::MB, mem);
	if (catch err = made) { return err~; }
	allocators::BackedArenaAllocator* arena = made;

	String cmd = `SELECT * FROM item WHERE owner_id = $1`;
	List{Item}? read = sql::query_rows_in{Item}((Allocator)arena, conn, cmd, (long)42);
	if (catch err = read) { arena.destroy(); return err~; }
	List{Item} rows = read;

	// [... use rows ...]

	// One call releases the rows, their strings and the arena's pages.
	arena.destroy();
}
```

A result can also be read a row at a time into an arena, with `scan_row_in(allocator, res, &row)`, which matches fields to columns as `query_rows_in` does, for a result positioned on a row by `next()`. It asks the result for the column of every field on every row; `row_columns` finds those once for a result, and `scan_row_at` reads each row by them:

```c3
	sql::RowColumns{Item} columns = sql::row_columns{Item}(res);
	while (res.next())
	{
		Item item;
		if (catch err = sql::scan_row_at{Item}(columns, tmem, res, &item))
		{
			// [... handle the fault ...]
		}
		// [... use item ...]
	}
```

What the `decode` of a custom type keeps is the one exception, in an arena as outside of one: it comes from whichever allocator that `decode` uses, and is for its type to release. A struct that was read with `mem` is released with `@free_scanned`; one that was read with another allocator, with `@free_scanned_in(allocator, value)`, which for an arena is allowed and pointless: its memory goes when the arena does.

For a struct that is meant to mirror a table, two functions tell whether it still does, which makes a good test:

```c3
Result? made = conn.query(`SELECT * FROM item`);
if (catch err = made) { return err~; }
Result res = made;

// The columns that no field reads: one is missing from the struct, or has a
// type that cannot be read yet.
String[] unread = sql::unread_columns{Item}(res);

// The columns that more than one field would read.
String[] repeated = sql::repeated_fields{Item}();
```

Both answer copies on the heap: release each name with `mem::free` on its `ptr`, and the array the same way.

### Scanning into custom types

You can use your own types as scanning destinations by implementing the `decode()` function of the `Scannable` interface. This makes it possible to scan times, arrays or JSON fields, for instance.

```c3
struct MyScanner (Scannable)
{
	int  int_value;
	bool valid;
}

fn void? MyScanner.decode(&self, String raw_value) @dynamic
{
	int? value = raw_value.to_int();
	if (catch err = value) { return err~; }
	self.int_value = value;
	self.valid = true;
}
```

When the column is SQL `NULL`, `decode()` is not called and the destination is left as it is, so lay out your type accordingly. A type with a `decode` method can also be the element type of an array field, and a field that is a pointer to it is allocated before `decode` runs.

A `switch` on a typeid does not tell such a type from the type it inlines: a struct with an `inline DateTime` is matched by `case DateTime::typeid`. Compare typeids with `==` when the type has to be the one you wrote.

## Drivers

The drivers are implemented as `sql::Driver` objects. They are registered with the `sql` module and can be used with the `sql::open` function.

A driver registers itself with the `sql` module when the program starts:

```c3
struct MyDriver (sql::Driver)
{
	int _x; // C3 has no empty structs
}

fn void register_my_driver() @init @private
{
	sql::register_driver("mydb", mem::new(MyDriver));
}
```

A driver must implement the `sql::Driver` interface, which contains a `free` method that is called when the driver is unregistered on shutdown. The driver modules provide ample examples of how to implement a custom driver.

### The PostgreSQL driver

- **A commit says whether anything was written.** The server answers `COMMAND_OK` to the commit of a transaction that a failed statement aborted, with the tag `ROLLBACK`. `tx_commit` answers `TX_ROLLED_BACK` for it, instead of reporting a commit of which nothing remains.
- **`last_sqlstate()`** is the five characters of the SQLSTATE of the last failed command, such as `23505` for a duplicate key, next to `last_error()`.
- **`is_dead()`** is true once libpq knows the connection is gone. Nothing is sent: a connection whose socket died quietly answers false until one of its commands fails.
- **A connect that does not answer is given up.** libpq's blocking connect waits for the server as long as the server makes it, while its accept queue is full or after it stopped answering. The driver starts the connect without waiting and drives it, step by step, with every wait on the socket bounded by one deadline: a database that does not answer within `ConnectSettings.connect_timeout`, 15 seconds by default, costs one bounded attempt, answered as `CONNECTION_FAILURE`.
- **Session settings travel in the startup message.** Every connection is made with the settings of `sql_pq::connect_settings()`, which the program sets once, at its start, before any connection is opened:

```c3
import sql_pq;

fn void? start()
{
	sql_pq::ConnectSettings* settings = sql_pq::connect_settings();

	settings.statement_timeout_ms = 15000;              // the server cancels a statement that runs longer
	settings.idle_in_transaction_timeout_ms = 30000;   // the server ends a transaction that sits idle longer
	settings.timezone = "UTC";                          // the zone the server counts its timestamps in

	// [... open connections ...]
}
```

  `statement_timeout_ms` is how long any one statement may run; `idle_in_transaction_timeout_ms` is how long a transaction may sit idle, so that one left open by a bug does not hold its locks and its connection forever; `timezone` is the zone of the offsets the server writes in its timestamps, and of what its clock-reading functions answer. Zero, or empty, leaves the server's default for each of them. They travel in the startup message of every connection, so they cost no round trip and hold from its first statement.
- **`sql_pq::last_connect_error()`** keeps why the last connect failed, for the log: "the database did not answer within 300 ms", or the message of a server that refused the connection. It is empty after a connect that worked, and stays valid until the next connect.
- **Prepared statements.** The server parses and plans a command every time it is sent. A command that is registered is prepared once on every connection, under its name, and then run by that name:

```c3
import sql;
import sql_pq;
import pq;

const String VISITS_OF = `SELECT count(*) FROM visit WHERE site = $1 AND hour = $2`;

fn void? start()
{
	// Once, before any connection. The command is found by the address of its
	// text, so it is always the same literal. The types are for a statement
	// whose parameters leave a gap: the server cannot infer the type of an
	// unused parameter.
	if (catch err = sql_pq::register_prepared("visits_of", VISITS_OF, { (int)pq::Oid.TEXTOID, (int)pq::Oid.INT4OID }))
	{
		return err~;
	}

	sql::Connection? opened = sql::open("postgres", "postgres://postgres@localhost/app");
	if (catch err = opened) { return err~; }
	sql::Connection conn = opened;
	defer conn.close();

	// Prepared on this connection here, and run by name from now on.
	Result? made = conn.query(VISITS_OF, "example.com", (int)12);
	if (catch err = made) { return err~; }
	Result res = made;
	defer res.close();

	// [... read the answer ...]
}
```

  `register_prepared(name, command, parameter_type_oids)` answers `PREPARED_INVALID_NAME` for an empty name, `PREPARED_ALREADY_REGISTERED` when the name, or the command under another name or with other parameter types, is taken, and `PREPARED_REGISTRY_FULL` when the registry has no more room.

A command that the server refuses to prepare runs by the generic path, then and every time after.

### The MySQL driver

The driver is only compiled with the `MYSQL` feature, see [MySQL](#mysql), and is not tested against a server on this version.

- **A connection string is a URL, with percent-decoding.** `mysql://user:password@host:port/database`: the user, the password, the host and the database are decoded as in any URL, so `p%40ss` is `p@ss`. The first `:` ends the user and the first `@` ends the password, so a password with either in it has to be encoded; an IPv6 address goes between brackets. The port is 3306 when the string has none, and a `?` or a `#` ends the database. The string is read by the driver itself, and not by the URL parser of the standard library, which needs the temp allocator: that is main-thread only, and a pool opens its connections from the threads that use it.
- **A zero byte in any parameter is refused.** Each part of a connection string, and each command parameter, reaches the client library as a zero-ended C string, where a zero byte would cut it short without anyone noticing. A connection string with one, or with an escape that stands for one, answers `CONNECTION_FAILURE`; a command parameter with one answers `PARAM_BINDING_FAILED`.
- **Results are buffered in the client.** The whole result is brought to the client at once, as the other drivers bring theirs, and its rows are then read from the client library, and not from the server: a result that is still open holds nothing on the connection, and the connection takes the next command while it is being read.
- **A view of `column_text` lives until the next column is read.** One column is fetched at a time, into one buffer that the view looks into: read a view, or copy it, before asking for another column.
- **Long values are read in chunks.** The size of a column is not known upfront, so it is fetched in chunks, most of them into a buffer on the stack, for which no allocation is made at all.
- **The driver never uses the temporary allocator**, which only the main thread has: a connection can be opened, and every command run, from any thread.

### The SQLite driver

- **A command with parameters is a single statement.** SQLite would run the first statement of a text and ignore the rest, without anyone noticing. A parameterized command that holds a second statement is refused with `COMMAND_FAILED`, before anything ran; one that is only blanks and comments is refused as well, for there is no statement to bind the parameters to. A command without parameters is not affected: it goes through `sqlite3_exec`, which runs a script of several statements.
- **A connection is safe to close while its results are still open.** The driver closes with `sqlite3_close_v2`, which defers the actual close until every statement is finalized: the plain `sqlite3_close` would answer `SQLITE_BUSY` on an unfinalized statement and leave the connection open, with nothing left to free it. With `close_v2`, closing the connection first and its results after is safe — each result finalizes its statement as usual, and the connection is freed when the last one is gone. Closing a result before its connection, as everywhere else, is still the order to prefer.
- **`last_sqlstate()`** answers the SQLSTATE that a result code of SQLite maps to, so that a command refused for the same reason answers the same code here as on a server that has them: `23505` for a duplicate key, above all. SQLite has no SQLSTATE of its own; where no result code maps to one, the answer is empty, since a guess would be worse than nothing.

## Development

```
src/sql/       interface, driver registry, scanning and the connection pool
src/pq/        the PostgreSQL driver
src/mysql/     the MySQL driver, only compiled with the MYSQL feature
src/sqlite/    the SQLite driver
test/          the tests, see test_config.c3 for the databases they use
with-mysql/    the same project with the three drivers
lib/           the bindings, installed by c3c vendor-fetch and not committed
```

## Changes since 0.2

Version 0.2 was written for c3c 0.6. This version needs c3c 0.8, whose language changed in a few places, and it fixes a number of defects:

- Faults are optional results. `sql::Connection!` is `sql::Connection?`, and `sql::Error.COMMAND_FAILED` is `sql::COMMAND_FAILED`.
- Sizes are `sz`, as in the standard library, instead of `usz`.
- The driver modules are `sql_pq`, `sql_mysql` and `sql_sqlite`. They no longer add to the modules of the bindings.
- The MySQL driver is opt-in, with the `MYSQL` feature.
- `exec` answers 0 for a command that returns rows, on every driver.
- A string that is scanned is a copy that outlives the result. It used to point into memory that went away. `@free_scanned` releases the copies made by `@scan_struct`.
- `@scan_struct` matches fields to columns by name. It used to rely on the position of the column, and ignored `@SqlName`.
- A pointer destination is allocated when it was `null`. It used to be written through without being allocated.
- A parameter passed as a null pointer is bound as SQL `NULL`. It used to be bound as text.
- The connection pool has no manager thread anymore. That thread released memory from another thread, and it closed the connections that had just been released instead of the ones that were idle.
- `create_pool` has no allocator parameter. The pool uses `mem`.
- Drivers release what they allocate when a command fails: results, statements and connection handles.
- `tx_commit` answers `TX_ROLLED_BACK` when the server rolled the transaction back. It used to report a commit.
- A text parameter with a zero byte in it is refused with `PARAM_BINDING_FAILED`. It used to be cut at the zero byte, without anyone noticing.
- A read before the first row, past the last one, or on a column the result does not have is refused with `ILLEGAL_COLUMN_ACCESS`. It used to read whatever libpq handed out, which was nothing.
- The PostgreSQL driver answers the SQLSTATE of a failure, tells whether a connection is dead, and runs prepared statements.
- `query_row` answers `NOT_FOUND` when there is no row.
- The pool opens connections outside its mutex, waits for a free connection up to a deadline (`create_pool_with_wait`), rolls back an open transaction before pooling a connection, and closes a connection that is dead instead of handing it out again.
- The drivers use `mem` instead of the temp allocator, so they work on any thread.
- A read before the first row or past the last one is refused on SQLite as well, a parameter with a zero byte is refused on SQLite, and `column_name` answers an empty string for a column the result does not have.
- The MySQL driver's checks of `mysql_stmt_bind_param` and `mysql_stmt_bind_result` were inverted, and refused every command. The driver is still not tested against a server.
- A text of SQLite that contains a zero byte is read whole, with the length SQLite gives. It used to be cut at the zero byte.

## Project status

The library is work in progress and is still missing a lot of features. Ultimately the plan is to make it fully usable for all your SQL needs.

Currently supported:

- [x] Connecting to a database
- [x] Execution of queries and statements
- [x] Scanning of result values into all native C3 types
- [x] Scanning of dates and timestamps, with microseconds and time zone
- [x] Scanning into arbitrary custom types
- [x] Scanning into structs, at compile time, into nested structs and arrays
- [x] Prepared statements on PostgreSQL
- [x] Parameterized queries
- [x] Transactions
- [x] Connection pooling

In progress:

- [ ] Test the MySQL driver against a server
- [ ] Support binding custom types
- [ ] Bind custom types as parameters
- [ ] Read the elements of an array that are `NULL`
- [ ] Use the binary format for parameters and results

Not planned, because the supported databases do not offer these features:

- [ ] Multiple result sets
- [ ] Named parameters, as used by MS SQL Server

## Benchmarks

Measured on Apple M3 Max (16 cores, macOS arm64), `c3c 0.8.6` (LLVM 23.1.2), `-O3` (`c3c benchmark bench --benchmark-csv-report`):

| Benchmark | Iterations | Avg Latency | StdDev | Throughput |
| --- | ---: | ---: | ---: | ---: |
| `parse_timestamp_tz` | 100,000 | 100 ns | 671 ns | ~10.0M ops/s |
| `parse_pg_long_array_16` | 50,000 | 784 ns | 434 ns | ~1.28M ops/s |
| `parse_pg_string_array_8` | 50,000 | 436 ns | 279 ns | ~2.29M ops/s |
| `sqlite_mem_point_select` | 10,000 | 2.40 us | 1.58 us | ~416k ops/s |
| `sqlite_mem_scan_50_rows` | 2,000 | 23.52 us | 4.20 us | ~42.5k queries/s (~2.13M rows/s) |

## Formal Verification

Calendar bounds, integer parsing, timestamp formatting/parsing, and PostgreSQL array tokenization/quoting are formally proven in Lean 4 (`v4.36.0`, core Lean only, `0 sorry` / `0 axiom`) with **233 public (318 total) theorems** and **5,553 conformance vectors** in [`proofs/`](./proofs/README.md):

```sh
cd proofs && lake build && lake exe gen_vectors
```

## LICENSE

MIT. See [LICENSE](LICENSE).
