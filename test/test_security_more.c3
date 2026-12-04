// More attacks on the library, next to the ones in test_security.c3: a large
// parameter, texts of every encoding, calls in the wrong order or on a result
// that is gone, a NULL in every shape of destination, many rows, a pool after a
// failed statement, and the injection attacks through SQLite.
//
// Each test fails on the first call that crashes, leaks, hangs, truncates
// silently or answers a wrong value. The calls that crash the binary are kept
// below, commented out, with a note on what each one did.
module moresectest @feat(!NO_PQ);

import std::io;
import std::time;
import std::collections::list;
import sql;
import testconfig;

// An idle connection of the pool is closed after this long.
const Duration IDLE_TIMEOUT = 1000 * time::MS;

// The SQLite database of these tests: a file of its own, under the build directory.
const String SQLITE_FILE = "build/sectest_more.sqlite";

// A statement with one parameter, whose answer is the parameter itself.
const String ECHO = `SELECT $1::text AS value`;

fn String connection_string()
{
	return testconfig::connection_string("SQL_C3_TEST_PG", "postgres://postgres@localhost/postgres");
}

// A SQLite connection to an empty database under the build directory.
fn sql::Connection open_sqlite()
{
	(void)io::file::delete(SQLITE_FILE);
	return sql::open("sqlite", SQLITE_FILE)!!;
}

// A text of `length` characters without a zero byte, changing at every character.
fn String megabyte(sz length)
{
	char[] buffer = mem::new_array(char, length);
	for (sz i = 0; i < length; i++)
	{
		buffer[i] = (char)('!' + (i * 7) % 90);
	}
	return (String)buffer[..];
}

struct Id
{
	long id;
}

struct Value
{
	String value;
}

// A type with its own `decode`, which holds a number and nothing on the heap.
struct Counter
{
	long count;
	bool decoded;
}

fn void? Counter.decode(&self, ZString raw_value) @dynamic
{
	self.count = raw_value.str_view().to_long()!;
	self.decoded = true;
}

// Every shape a destination can have.
struct Shapes
{
	long by_value;
	long* by_pointer;
	String text;
	String* text_pointer;
	int[] nums;
	int[]* nums_pointer;
	List{long} numbers;
	List{long}* numbers_pointer;
	Counter counter;
	Counter* counter_pointer;
}

// ---------------------------------------------------------------------------
// A large parameter, and texts of every encoding
// ---------------------------------------------------------------------------

fn void test_one_megabyte_parameter_round_trips() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();

		String big = megabyte(1024 * 1024);
		defer mem::free(big.ptr);

		// Bound as a parameter, and read back.
		Time started = time::now();
		Value echoed = sql::query_row{Value}(conn, ECHO, big)!!;
		Duration spent = time::now() - started;
		io::printfn("1 MB parameter: %d bytes there and back in %d us", echoed.value.len, (long)spent);
		assert(echoed.value.len == big.len, "The megabyte came back with %d bytes, was %d", echoed.value.len, big.len);
		assert(echoed.value == big, "The megabyte came back changed");
		assert((long)spent < 5 * (long)time::SEC, "A megabyte as a parameter took %d us", (long)spent);
		sql::@free_scanned(echoed);

		// The same text as a column.
		started = time::now();
		Value column = sql::query_row{Value}(conn, `SELECT repeat('x', 1048576) AS value`)!!;
		spent = time::now() - started;
		io::printfn("1 MB column: %d bytes read in %d us", column.value.len, (long)spent);
		assert(column.value.len == 1024 * 1024, "The column came back with %d bytes", column.value.len);
		for (sz i = 0; i < column.value.len; i++)
		{
			assert(column.value[i] == 'x', "The column changed at %d", i);
		}
		assert((long)spent < 5 * (long)time::SEC, "A megabyte column took %d us", (long)spent);
		sql::@free_scanned(column);
	};
}

fn void test_utf8_round_trips() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();

		String[] texts = {
			"acentos: áéíóú àèìòù âêîôû ãõñ ç ü ä ë ï ö ß ø æ å",
			"CJK: 日本語テキスト 中文文本 한국어 텍스트",
			"emoji: 😀 🇧🇷 👨‍👩‍👧‍👦 👍🏽 🏳️‍🌈",
			"combining marks: e\u0301 n\u0303 a\u0308 o\u0302\u0323 z\u0327\u0301",
			"quotas e barras: \" ' \\ \\\\ \"a\\\"b\" \"a\\\\b\"",
			"controls: \t\n\r\x1b\x7f\x01",
			"",
		};
		foreach (text : texts)
		{
			Value echoed = sql::query_row{Value}(conn, ECHO, text)!!;
			assert(echoed.value.len == text.len, "'%s' went in with %d bytes and came back with %d", text, text.len, echoed.value.len);
			assert(echoed.value == text, "'%s' came back as '%s'", text, echoed.value);
			sql::@free_scanned(echoed);

			// What the server itself counted.
			Id octets = sql::query_row{Id}(conn, `SELECT octet_length($1) AS id`, text)!!;
			assert(octets.id == (long)text.len, "The server read %d bytes out of %d", octets.id, (long)text.len);
		}

		// Bytes that are not UTF-8, from the server: with another client
		// encoding, the server writes characters as single bytes. They are
		// copied as they came, without anyone validating them.
		conn.exec(`SET client_encoding TO 'LATIN1'`)!!;
		Value raw = sql::query_row{Value}(conn, `SELECT chr(255) || chr(254) || chr(128) || 'ab' AS value`)!!;
		conn.exec(`SET client_encoding TO 'UTF8'`)!!;
		io::printfn("latin1 bytes from the server: %d bytes", raw.value.len);
		assert(raw.value.len == 5, "Five single bytes came back as %d bytes", raw.value.len);
		assert((uint)raw.value[0] == 0xFF && (uint)raw.value[1] == 0xFE && (uint)raw.value[2] == 0x80
			&& raw.value[3] == 'a' && raw.value[4] == 'b',
			"The bytes came back changed: %x %x %x %x %x", (uint)raw.value[0], (uint)raw.value[1], (uint)raw.value[2], (uint)raw.value[3], (uint)raw.value[4]);
		sql::@free_scanned(raw);

		// Bytes that are not UTF-8, into the server: the server refuses them.
		char[] bad = mem::new_array(char, 3);
		bad[0] = 'a';
		bad[1] = (char)0xFF;
		bad[2] = 'b';
		if (catch err = conn.query(ECHO, (String)bad[..]))
		{
			assert(err == sql::COMMAND_FAILED, "Expected COMMAND_FAILED, got %s", err);
			assert(conn.last_error().contains("invalid byte sequence"), "Unexpected message: %s", conn.last_error());
		}
		else
		{
			assert(false, "A parameter that is not UTF-8 should be refused by the server");
		}
		mem::free(bad.ptr);
	};
}

// ---------------------------------------------------------------------------
// Scanning and closing in the wrong order
// ---------------------------------------------------------------------------

fn void test_scan_with_more_destinations_than_columns() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();
		Result res = conn.query(`SELECT 'one' AS only_column`)!!;
		defer res.close();
		assert(res.next(), "Expected a row");

		String first = {};
		String* second = null;
		if (catch err = res.scan(first, second))
		{
			assert(err == sql::ILLEGAL_COLUMN_ACCESS, "Expected ILLEGAL_COLUMN_ACCESS, got %s", err);
			assert(second == null, "A destination past the last column was written through");
		}
		else
		{
			assert(false, "Scanning two destinations out of one column should be refused");
		}
		mem::free(first.ptr);
	};
}

fn void test_sqlite_scan_with_more_destinations_than_columns() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = open_sqlite();
		defer conn.close();
		Result res = conn.query(`SELECT 'one' AS only_column`)!!;
		defer res.close();
		assert(res.next(), "Expected a row");

		String first = {};
		String* second = null;
		if (catch err = res.scan(first, second))
		{
			assert(err == sql::ILLEGAL_COLUMN_ACCESS, "Expected ILLEGAL_COLUMN_ACCESS, got %s", err);
			assert(second == null, "A destination past the last column was written through");
		}
		else
		{
			assert(false, "Scanning two destinations out of one column should be refused");
		}
		mem::free(first.ptr);
	};
}

// ---------------------------------------------------------------------------
// Every method of a Result after close()
//
// Forbidden by the documentation, which says a result owns its resources until
// `close`. Each call below was run on its own, with --test-filter, on a result
// of `SELECT 1 AS a` that was closed standing on its row. `close` releases the
// object itself, so every one of them works on freed memory. What came of it,
// each one on its own:
//
//   PostgreSQL          SQLite
//   num_columns()       0, not 1: freed memory        3, not 1: freed memory
//   column_name(0)      '' in one run, a SEGFAULT     SEGFAULT in sqlite3_column_name
//                       in PQfname in another
//   column_index("a")   SEGFAULT in PQfnumber          SEGFAULT in sqlite3_column_name
//   next()              false: freed memory            SEGFAULT in sqlite3_step
//   scan(value)         ILLEGAL_COLUMN_ACCESS          ILLEGAL_COLUMN_ACCESS in one run,
//                                                     a SEGFAULT in sqlite3_column_type in another
//   scan_field(0, ...)  ILLEGAL_COLUMN_ACCESS          the same as scan
//   close()             SEGFAULT in PQclear            SEGFAULT in sqlite3_finalize
//
// What did not crash only read, or wrote, memory that was released already:
// the outcome is the allocator's, not the library's, and it changed from one
// build of the library to the next. The tests stay here, commented out, so
// that the rest of the file runs.
//
// // A result of one row and one column, standing on its row, already closed.
// fn Result closed_result(sql::Connection conn, String command)
// {
// 	Result res = conn.query(command)!!;
// 	assert(res.next(), "Expected a row");
// 	res.close();
// 	return res;
// }
//
// // CRASHES: no, it answers 0 instead of 1.
// fn void test_after_close_pg_num_columns() @test
// {
// 	sql::Connection conn = sql::open("postgres", connection_string())!!;
// 	defer conn.close();
// 	Result res = closed_result(conn, `SELECT 1::bigint AS a`);
// 	io::printfn("num_columns after close: %d", res.num_columns());
// }
//
// // CRASHES: a SEGFAULT in PQfname in one run, an empty name in another.
// fn void test_after_close_pg_column_name() @test
// {
// 	sql::Connection conn = sql::open("postgres", connection_string())!!;
// 	defer conn.close();
// 	Result res = closed_result(conn, `SELECT 1::bigint AS a`);
// 	io::printfn("column_name after close: '%s'", res.column_name(0));
// }
//
// // CRASHES: segmentation fault in PQfnumber.
// fn void test_after_close_pg_column_index() @test
// {
// 	sql::Connection conn = sql::open("postgres", connection_string())!!;
// 	defer conn.close();
// 	Result res = closed_result(conn, `SELECT 1::bigint AS a`);
// 	io::printfn("column_index after close: %d", res.column_index("a"));
// }
//
// // CRASHES: no, it answers false.
// fn void test_after_close_pg_next() @test
// {
// 	sql::Connection conn = sql::open("postgres", connection_string())!!;
// 	defer conn.close();
// 	Result res = closed_result(conn, `SELECT 1::bigint AS a`);
// 	io::printfn("next after close: %s", (String)(res.next() ? "true" : "false"));
// }
//
// // CRASHES: no, it is refused with ILLEGAL_COLUMN_ACCESS.
// fn void test_after_close_pg_scan() @test
// {
// 	sql::Connection conn = sql::open("postgres", connection_string())!!;
// 	defer conn.close();
// 	Result res = closed_result(conn, `SELECT 1::bigint AS a`);
// 	long value = -1;
// 	res.scan(value)!!;
// 	io::printfn("scan after close: %d", value);
// }
//
// // CRASHES: no, it is refused with ILLEGAL_COLUMN_ACCESS.
// fn void test_after_close_pg_scan_field() @test
// {
// 	sql::Connection conn = sql::open("postgres", connection_string())!!;
// 	defer conn.close();
// 	Result res = closed_result(conn, `SELECT 1::bigint AS a`);
// 	long value = -1;
// 	res.scan_field(0, &value)!!;
// 	io::printfn("scan_field after close: %d", value);
// }
//
// // CRASHES: segmentation fault in PQclear, on the second release of the result.
// fn void test_after_close_pg_close() @test
// {
// 	sql::Connection conn = sql::open("postgres", connection_string())!!;
// 	defer conn.close();
// 	Result res = closed_result(conn, `SELECT 1::bigint AS a`);
// 	res.close();
// 	io::printfn("close after close: returned");
// }
//
// // CRASHES: no, it answers 3 instead of 1.
// fn void test_after_close_sqlite_num_columns() @test
// {
// 	sql::Connection conn = open_sqlite();
// 	defer conn.close();
// 	Result res = closed_result(conn, `SELECT 1 AS a`);
// 	io::printfn("num_columns after close: %d", res.num_columns());
// }
//
// // CRASHES: segmentation fault in sqlite3_column_name.
// fn void test_after_close_sqlite_column_name() @test
// {
// 	sql::Connection conn = open_sqlite();
// 	defer conn.close();
// 	Result res = closed_result(conn, `SELECT 1 AS a`);
// 	io::printfn("column_name after close: '%s'", res.column_name(0));
// }
//
// // CRASHES: segmentation fault in sqlite3_column_name.
// fn void test_after_close_sqlite_column_index() @test
// {
// 	sql::Connection conn = open_sqlite();
// 	defer conn.close();
// 	Result res = closed_result(conn, `SELECT 1 AS a`);
// 	io::printfn("column_index after close: %d", res.column_index("a"));
// }
//
// // CRASHES: segmentation fault in sqlite3_step.
// fn void test_after_close_sqlite_next() @test
// {
// 	sql::Connection conn = open_sqlite();
// 	defer conn.close();
// 	Result res = closed_result(conn, `SELECT 1 AS a`);
// 	io::printfn("next after close: %s", (String)(res.next() ? "true" : "false"));
// }
//
// // CRASHES: a SEGFAULT in sqlite3_column_type in one run, ILLEGAL_COLUMN_ACCESS in another.
// fn void test_after_close_sqlite_scan() @test
// {
// 	sql::Connection conn = open_sqlite();
// 	defer conn.close();
// 	Result res = closed_result(conn, `SELECT 1 AS a`);
// 	long value = -1;
// 	res.scan(value)!!;
// 	io::printfn("scan after close: %d", value);
// }
//
// // CRASHES: a SEGFAULT in sqlite3_column_type in one run, ILLEGAL_COLUMN_ACCESS in another.
// fn void test_after_close_sqlite_scan_field() @test
// {
// 	sql::Connection conn = open_sqlite();
// 	defer conn.close();
// 	Result res = closed_result(conn, `SELECT 1 AS a`);
// 	long value = -1;
// 	res.scan_field(0, &value)!!;
// 	io::printfn("scan_field after close: %d", value);
// }
//
// // CRASHES: segmentation fault in sqlite3_finalize, on the second release of the statement.
// fn void test_after_close_sqlite_close() @test
// {
// 	sql::Connection conn = open_sqlite();
// 	defer conn.close();
// 	Result res = closed_result(conn, `SELECT 1 AS a`);
// 	res.close();
// 	io::printfn("close after close: returned");
// }

// ---------------------------------------------------------------------------
// Rows into structs
// ---------------------------------------------------------------------------

// A row of a numbered series, and its text.
struct Numbered
{
	long n;
	String label;
}

fn void test_query_rows_over_ten_thousand_rows() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();

		Time started = time::now();
		List{Numbered} rows = sql::query_rows{Numbered}(conn,
			`SELECT n, 'row ' || n AS label FROM generate_series(1, 10000) AS n`)!!;
		Duration spent = time::now() - started;
		assert(rows.len() == 10000, "Expected 10000 rows, got %d", (long)rows.len());

		Numbered first = rows[0];
		Numbered last = rows[9999];
		assert(first.n == 1 && first.label == "row 1", "The first row is %d, '%s'", first.n, first.label);
		assert(last.n == 10000 && last.label == "row 10000", "The last row is %d, '%s'", last.n, last.label);

		// `first` and `last` are copies that share the strings of the entries:
		// every row is released once, through the list.
		foreach (&row : rows)
		{
			sql::@free_scanned(row);
		}
		rows.free();

		// A generous bound: it rules out work that grows faster than the rows,
		// not a slow machine. The leak tracker costs most of the time.
		assert((long)spent < 30 * (long)time::SEC, "10000 rows took %d us", (long)spent);
		io::printfn("10000 rows read in %d us", (long)spent);
	};
}

fn void test_query_rows_stop_on_a_row_that_does_not_scan() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();

		// The 5000th row is not a number: the rows read before it are released.
		String command = `SELECT CASE WHEN n = 5000 THEN 'not a number' ELSE n::text END AS id FROM generate_series(1, 10000) AS n`;
		if (catch err = sql::query_rows{Id}(conn, command))
		{
			assert(err == sql::PARSE_ERROR, "Expected PARSE_ERROR, got %s", err);
		}
		else
		{
			assert(false, "A row that is not a number should refuse the query");
		}
	};
}

fn void test_query_rows_with_two_columns_of_one_name() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();

		// Documented: every field that asks for the name gets the first column of it.
		List{Value} texts = sql::query_rows{Value}(conn, `SELECT 'one' AS value, 'two' AS value`)!!;
		assert(texts.len() == 1, "Expected one row, got %d", (long)texts.len());
		Value text = texts[0];
		assert(text.value == "one", "The first column of the name should be read, got '%s'", text.value);
		sql::@free_scanned(text);
		texts.free();

		List{Id} numbers = sql::query_rows{Id}(conn, `SELECT 1::bigint AS id, 2::bigint AS id`)!!;
		assert(numbers.len() == 1, "Expected one row, got %d", (long)numbers.len());
		Id number = numbers[0];
		assert(number.id == 1, "The first column of the name should be read, got %d", number.id);
		numbers.free();
	};
}

fn void test_null_into_every_shape() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();

		// A NULL of each type, then a value of each type.
		String command = `SELECT NULL::bigint AS by_value, NULL::bigint AS by_pointer, NULL::text AS text, NULL::text AS text_pointer,
			NULL::int[] AS nums, NULL::int[] AS nums_pointer, NULL::bigint[] AS numbers, NULL::bigint[] AS numbers_pointer,
			NULL::bigint AS counter, NULL::bigint AS counter_pointer
			UNION ALL SELECT 7::bigint, 8::bigint, 'nine', 'ten', '{11}'::int[], '{12}'::int[], '{13}'::bigint[], '{14}'::bigint[], 15::bigint, 16::bigint`;
		Result res = conn.query(command)!!;
		defer res.close();

		// The NULL row.
		assert(res.next(), "Expected the NULL row");
		Shapes nulls;
		sql::scan_row{Shapes}(res, &nulls)!!;
		assert(nulls.by_value == 0, "A NULL into a long should leave 0, left %d", nulls.by_value);
		assert(nulls.by_pointer == null, "A NULL into a long* should leave it null");
		assert(nulls.text.len == 0, "A NULL into a String should leave it empty, left '%s'", nulls.text);
		assert(nulls.text_pointer == null, "A NULL into a String* should leave it null");
		assert(nulls.nums.len == 0, "A NULL into an int[] should leave it empty, left %d elements", nulls.nums.len);
		assert(nulls.nums_pointer == null, "A NULL into an int[]* should leave it null");
		assert(nulls.numbers.is_initialized() && nulls.numbers.size == 0, "A NULL into a List should leave it initialized and empty");
		assert(nulls.numbers_pointer == null, "A NULL into a List* should leave it null");
		assert(nulls.counter.count == 0 && !nulls.counter.decoded, "decode should not be called for a NULL");
		assert(nulls.counter_pointer == null, "A NULL into a pointer to a custom type should leave it null");
		sql::@free_scanned(nulls);

		// The row of values: every shape is filled, and releasing it leaks nothing.
		assert(res.next(), "Expected the row of values");
		Shapes filled;
		sql::scan_row{Shapes}(res, &filled)!!;
		assert(filled.by_value == 7, "by_value should be 7, was %d", filled.by_value);
		assert(filled.by_pointer != null && *filled.by_pointer == 8, "by_pointer should be 8");
		assert(filled.text == "nine", "text is '%s'", filled.text);
		assert(filled.text_pointer != null && *filled.text_pointer == "ten", "text_pointer is wrong");
		assert(filled.nums.len == 1 && filled.nums[0] == 11, "nums is not {11}");
		assert(filled.nums_pointer != null && (*filled.nums_pointer).len == 1 && (*filled.nums_pointer)[0] == 12, "nums_pointer is not {12}");
		assert(filled.numbers.is_initialized() && filled.numbers.size == 1 && filled.numbers[0] == 13, "numbers is not [13]");
		assert(filled.numbers_pointer != null && (*filled.numbers_pointer).size == 1 && (*filled.numbers_pointer)[0] == 14, "numbers_pointer is not [14]");
		assert(filled.counter.count == 15 && filled.counter.decoded, "counter should have been decoded to 15, was %d", filled.counter.count);
		assert(filled.counter_pointer != null && (*filled.counter_pointer).count == 16, "counter_pointer should have been decoded to 16");
		sql::@free_scanned(filled);
	};
}

// ---------------------------------------------------------------------------
// Releasing what was never scanned
//
// Forbidden by the documentation: `@free_scanned` is for a struct that a read
// filled, and "not for a struct whose fields were assigned to in the meantime,
// or that was never scanned". The test below was run on its own, with
// --test-filter: releasing the String field of a struct that was assigned a
// literal answers a BUS ERROR in mem::free, since a literal is not on the heap.
// It stays here, commented out, so that the rest of the file runs.
//
// // CRASHES: bus error, the literal is released.
// fn void test_free_scanned_on_an_assigned_literal() @test
// {
// 	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
// 	{
// 		Value assigned;
// 		assigned.value = "a literal";
// 		sql::@free_scanned(assigned);
// 	};
// }

// ---------------------------------------------------------------------------
// The pool
// ---------------------------------------------------------------------------

fn void test_pool_survives_a_failed_statement() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		Pool* pool = sql::create_pool("postgres", connection_string(), 2, IDLE_TIMEOUT)!!;
		defer (void)pool.free();

		Connection first = pool.acquire()!!;
		defer (void)pool.release(first);

		// A statement that fails on it.
		if (catch err = first.query(`SELECT * FROM sec_no_such_table`))
		{
			assert(err == sql::COMMAND_FAILED, "Expected COMMAND_FAILED, got %s", err);
			assert(first.last_error().contains("sec_no_such_table"), "Unexpected message: %s", first.last_error());
		}
		else
		{
			assert(false, "A query on a table that does not exist should fail");
		}

		// The connection still works.
		Id one = sql::query_row{Id}(first, `SELECT 1::bigint AS id`)!!;
		assert(one.id == 1, "The connection stopped working after a failed statement: %d", one.id);

		// Released and taken again, it works. A second connection, opened
		// while this one is out, has no error of its own.
		pool.release(first)!!;
		Connection again = pool.acquire()!!;
		defer (void)pool.release(again);
		Id two = sql::query_row{Id}(again, `SELECT 2::bigint AS id`)!!;
		assert(two.id == 2, "The pooled connection did not work the second time");
		assert(pool.conns_pooled() == 1, "The pool should have opened one connection, has %d", pool.conns_pooled());

		Connection second = pool.acquire()!!;
		defer (void)pool.release(second);
		assert(pool.conns_pooled() == 2, "The pool should have opened two connections, has %d", pool.conns_pooled());
		assert(second.last_error().len == 0, "The error of another connection is on this one: '%s'", second.last_error());
		Id three = sql::query_row{Id}(second, `SELECT 3::bigint AS id`)!!;
		assert(three.id == 3, "The second connection does not work");
		pool.release(second)!!;
		pool.release(again)!!;
	};
}

// A statement that fails inside a transaction, and the connection goes back to
// the pool. Whoever takes a connection next should not inherit that transaction.
fn void test_pool_hands_out_no_open_transaction() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		Pool* pool = sql::create_pool("postgres", connection_string(), 1, IDLE_TIMEOUT)!!;
		defer (void)pool.free();

		Connection conn = pool.acquire()!!;
		conn.tx_begin()!!;
		if (catch err = conn.query(`SELECT 1 / 0`))
		{
			assert(err == sql::COMMAND_FAILED, "Expected COMMAND_FAILED, got %s", err);
		}
		else
		{
			assert(false, "1 / 0 should fail");
		}
		pool.release(conn)!!;

		// The next one to take a connection gets this one. What it can do with it:
		Connection next = pool.acquire()!!;
		defer (void)pool.release(next);
		String outcome = "a row";
		if (catch err = sql::query_row{Id}(next, `SELECT 1::bigint AS id`))
		{
			outcome = err.short_name();
		}
		io::printfn("out of the pool: transaction in progress %s, a plain SELECT answers %s: %s",
			(String)(next.tx_in_progress() ? "yes" : "no"), outcome, next.last_error());
		assert(!next.tx_in_progress(), "The connection came out of the pool with a transaction in progress");
		assert(outcome == "a row", "The connection came out of the pool unable to run a statement: %s, %s", outcome, next.last_error());
	};
}

// ---------------------------------------------------------------------------
// SQLite
// ---------------------------------------------------------------------------

fn void test_sqlite_parameters_cannot_inject_sql() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = open_sqlite();
		defer conn.close();
		conn.exec(`CREATE TABLE sec_lite (id INTEGER PRIMARY KEY, note TEXT)`)!!;
		conn.exec(`INSERT INTO sec_lite VALUES (1, 'kept')`)!!;

		String[] payloads = {
			`x'; DROP TABLE sec_lite; --`,
			`x'; UPDATE sec_lite SET note = 'changed'; --`,
			`x'; CREATE TABLE sec_pwned (a); --`,
			`x'; ATTACH DATABASE 'sec_attached.sqlite' AS pwned; --`,
			`?`,
			`?1`,
			`?999`,
			`$1`,
			`:name`,
			`@name`,
			"x' OR '1'='1",
			`\\`,
			`'; SELECT randomblob(1000000000); --`,
		};
		foreach (payload : payloads)
		{
			Time started = time::now();
			// Stored as a value, and echoed as a value.
			conn.exec(`INSERT INTO sec_lite VALUES ((SELECT max(id) + 1 FROM sec_lite), ?1)`, payload)!!;
			Value echoed = sql::query_row{Value}(conn, `SELECT ?1 AS value`, payload)!!;
			assert(echoed.value == payload, "The payload came back as '%s'", echoed.value);
			sql::@free_scanned(echoed);

			Id kept = sql::query_row{Id}(conn, `SELECT count(*) AS id FROM sec_lite WHERE note = 'kept'`)!!;
			assert(kept.id == 1, "The payload '%s' changed the table", payload);
			Duration spent = time::now() - started;
			assert((long)spent < 2 * (long)time::SEC, "The payload '%s' took %d us", payload, (long)spent);
		}

		// Nothing of any payload ran: one row for it and one for the first.
		Id rows = sql::query_row{Id}(conn, `SELECT count(*) AS id FROM sec_lite`)!!;
		assert(rows.id == (long)payloads.len + 1, "The table has %d rows, should have %d", rows.id, payloads.len);
		if (catch err = conn.exec(`SELECT * FROM sec_pwned LIMIT 0`))
		{
			assert(err == sql::COMMAND_FAILED, "Expected COMMAND_FAILED, got %s", err);
		}
		else
		{
			assert(false, "The table sec_pwned exists: a payload ran as SQL");
		}
		if (catch err = conn.exec(`SELECT * FROM pwned.sqlite_master LIMIT 0`))
		{
			assert(err == sql::COMMAND_FAILED, "Expected COMMAND_FAILED, got %s", err);
		}
		else
		{
			assert(false, "A database is attached: a payload ran as SQL");
		}
	};
}

fn void test_sqlite_zero_byte_in_a_parameter() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = open_sqlite();
		defer conn.close();

		// SQLite keeps a zero byte in a text. Bound whole, a parameter comes
		// back whole and is stored whole; anything else has to be a fault.
		String with_zero = "a\x00b";
		Result? q = conn.query(`SELECT ?1 AS value`, with_zero);
		if (catch err = q)
		{
			assert(err == sql::PARAM_BINDING_FAILED, "Expected PARAM_BINDING_FAILED, got %s", err);
			return;
		}
		Result res = q;
		assert(res.next(), "Expected a row");
		String echoed = {};
		res.scan_field(0, &echoed)!!;
		res.close();

		conn.exec(`CREATE TABLE sec_zero (note TEXT)`)!!;
		conn.exec(`INSERT INTO sec_zero VALUES (?1)`, with_zero)!!;
		// SQLite writes the bytes it holds.
		Value stored = sql::query_row{Value}(conn, `SELECT hex(note) AS value FROM sec_zero`)!!;

		io::printfn("SQLite: 3 bytes bound, %d came back; stored in a table as hex %s", echoed.len, stored.value);
		assert(echoed == with_zero, "A parameter of 3 bytes with a zero byte in it came back as %d bytes", echoed.len);
		assert(stored.value == "610062", "The text stored in the table is %s in hex, not 610062", stored.value);
		sql::@free_scanned(stored);
		mem::free(echoed.ptr);
	};
}

// Reads the first column of the first row of `command` as a text, and answers
// how many bytes came back.
fn sz sqlite_text_length(sql::Connection conn, String command)
{
	Value row = sql::query_row{Value}(conn, command)!!;
	sz length = row.value.len;
	mem::free(row.value.ptr);
	return length;
}

fn void test_sqlite_text_with_an_embedded_zero_byte() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = open_sqlite();
		defer conn.close();

		// char(97, 0, 98) is a text of three bytes, hex 610062.
		Value first = sql::query_row{Value}(conn, `SELECT char(97, 0, 98) AS value`)!!;
		sz chars = first.value.len;
		sql::@free_scanned(first);

		// A text with two zero bytes, one of them at the end, and a blob with one.
		sz joined = sqlite_text_length(conn, `SELECT 'ab' || char(0) || 'cd' || char(0) AS value`);
		sz blob = sqlite_text_length(conn, `SELECT x'610062' AS value`);

		io::printfn("SQLite: char(97, 0, 98) is 3 bytes, read as %d; 'ab' || char(0) || 'cd' || char(0) is 6, read as %d; x'610062' is 3, read as %d",
			chars, joined, blob);
		assert(chars == 3, "char(97, 0, 98) came back with %d bytes", chars);
		assert(joined == 6, "'ab' || char(0) || 'cd' || char(0) came back with %d bytes", joined);
		assert(blob == 3, "x'610062' came back with %d bytes", blob);
	};
}
