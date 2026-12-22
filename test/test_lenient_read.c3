// Tests of the lenient read: the unwrap-or-default doors — the array that
// reads a bare NULL as an empty element, the number read with the semantics
// of strtoll, the scan that answers the empty value where the result has no
// answer — and the pool doors that give the connection back before they
// answer, on every exit path.
module lenienttest @feat(!NO_PQ);

import std::collections::list;
import std::time;
import sql;
import testconfig;

const Duration IDLE_TIMEOUT = 1000 * time::MS;

fn String connection_string()
{
	return testconfig::connection_string("SQL_C3_TEST_PG", "postgres://postgres@localhost/postgres");
}

struct Total
{
	long total;
}

struct Num
{
	long x;
}

// ---------------------------------------------------------------------------
// Law: strtoll saturation semantics for number reads
// ---------------------------------------------------------------------------

// The bounds of a long, spelled out: the compiler answers no long.max and
// no long.min to ask of the type.
const long TOP_OF_LONG = 9223372036854775807;
const long BOTTOM_OF_LONG = -9223372036854775807 - 1;

fn void test_to_long_saturating() @test
{
	assert(sql::to_long_saturating("42")!! == 42, "42 reads as 42");
	assert(sql::to_long_saturating("0")!! == 0, "0 reads as 0, and was read");
	assert(sql::to_long_saturating("+7")!! == 7, "A sign leads");
	assert(sql::to_long_saturating("-7")!! == -7, "A negative sign leads");
	assert(sql::to_long_saturating("12abc")!! == 12, "Leading digits only");
	assert(sql::to_long_saturating("9223372036854775807")!! == TOP_OF_LONG, "The greatest long reads as itself");

	assert(sql::to_long_saturating("9223372036854775808")!! == TOP_OF_LONG, "One past the top is clamped to the top");
	assert(sql::to_long_saturating("99999999999999999999")!! == TOP_OF_LONG, "Far past the top is clamped to the top");
	assert(sql::to_long_saturating("-9223372036854775808")!! == BOTTOM_OF_LONG, "The smallest long reads as itself");
	assert(sql::to_long_saturating("-99999999999999999999")!! == BOTTOM_OF_LONG, "Far past the bottom is clamped to the bottom");

	assert(!@ok(sql::to_long_saturating("")), "An empty text reads as nothing");
	assert(!@ok(sql::to_long_saturating("-")), "A lone sign reads as nothing");
	assert(!@ok(sql::to_long_saturating("x")), "A text without digits reads as nothing");
}

// ---------------------------------------------------------------------------
// Law: unwrap-or-default NULL policy for array columns
// ---------------------------------------------------------------------------

fn void test_lenient_array_reads_null_as_the_empty_element() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		String[]? made = sql::parse_array_lenient{String}(`{NULL,"b",NULL}`);
		if (catch err = made)
		{
			assert(false, "A NULL element should not refuse the array, but did: %s", err);
		}
		String[] strings = made;
		assert(strings.len == 3, "The array keeps one element for the NULL, found %d", strings.len);
		assert(strings[0].len == 0, "The bare NULL reads as an empty element, and was '%s'", strings[0]);
		assert(strings[1] == "b", "The element after the NULL is read as always");
		assert(strings[2].len == 0, "The second NULL reads as an empty element, and was '%s'", strings[2]);
		foreach (&text : strings) mem::free(text.ptr);
		mem::free(strings.ptr);

		int[] numbers = sql::parse_array_lenient{int}(`{NULL,5,NULL}`)!!;
		assert(numbers.len == 3, "The array of numbers keeps one for the NULL");
		assert(numbers[0] == 0 && numbers[2] == 0, "The NULL reads as zero");
		assert(numbers[1] == 5, "The number after the NULL reads as always");
		mem::free(numbers.ptr);

		bool[] flags = sql::parse_array_lenient{bool}(`{NULL,t}`)!!;
		assert(flags.len == 2 && !flags[0] && flags[1], "The NULL of a bool reads as false");
		mem::free(flags.ptr);

		double[] prices = sql::parse_array_lenient{double}(`{NULL,1.5}`)!!;
		assert(prices.len == 2 && prices[0] == 0.0 && prices[1] == 1.5, "The NULL of a double reads as zero");
		mem::free(prices.ptr);
	};
}

fn void test_lenient_array_keeps_the_parser_of_the_strict_one() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		// Quoted commas, escapes, and an empty array, exactly as the strict
		// parser reads them: only the NULL policy parts.
		String[]? made = sql::parse_array_lenient{String}(`{"a","b,c"}`);
		String[] strings = made!!;
		assert(strings.len == 2 && strings[1] == "b,c", "A quoted comma is kept, and was '%s'", strings[1]);
		foreach (&text : strings) mem::free(text.ptr);
		mem::free(strings.ptr);

		String[]? escaped = sql::parse_array_lenient{String}(`{"a\"b"}`);
		String[] quotes = escaped!!;
		assert(quotes.len == 1 && quotes[0] == "a\"b", "An escaped quote is resolved, and was '%s'", quotes[0]);
		foreach (&text : quotes) mem::free(text.ptr);
		mem::free(quotes.ptr);

		// A quoted NULL is the text NULL, and not the bare word: it reads as
		// itself, as it does in the strict parser.
		String[]? word = sql::parse_array_lenient{String}(`{"NULL"}`);
		String[] text_null = word!!;
		assert(text_null.len == 1 && text_null[0] == "NULL", "A quoted NULL is text, and was '%s'", text_null[0]);
		foreach (&t : text_null) mem::free(t.ptr);
		mem::free(text_null.ptr);

		String[]? empty = sql::parse_array_lenient{String}(`{}`);
		assert(empty!!.len == 0, "An empty array reads as an empty array");
		mem::free(empty!!.ptr);
	};
}

fn void test_lenient_array_still_refuses_a_damaged_text() @test
{
	// The lenient policy unbends the NULL, and nothing else: a text that is
	// not a one-dimensional array of the element type refuses, in both
	// policies.
	String[] damaged = { "", "{", "{1,x}", "{1,,2}", "{1,}", "{{1},{2}}", "{a\\b}" };
	foreach (text : damaged)
	{
		if (catch err = sql::parse_array_lenient{int}(text))
		{
			assert(err == sql::PARSE_ERROR, "Expected PARSE_ERROR for '%s', got %s", text, err);
			continue;
		}
		assert(false, "'%s' should have refused the lenient read", text);
	}

	// The strict policy keeps its identity: a bare NULL is refused there.
	if (catch err = sql::parse_array{String}(`{NULL}`))
	{
		assert(err == sql::PARSE_ERROR, "Expected PARSE_ERROR, got %s", err);
	}
	else
	{
		assert(false, "The strict parser should still refuse a NULL element");
	}
}

// ---------------------------------------------------------------------------
// Law: unwrap-or-default answers where the result has no answer
// ---------------------------------------------------------------------------

fn void test_scan_field_or_default_answers_the_empty_value() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();

		Result res = conn.query(`SELECT NULL::int AS n, 'x'::text AS t`)!!;
		defer res.close();
		assert(res.next(), "Expected one row");

		int n = 99;
		res.@scan_field_or_default(0, &n)!!;
		assert(n == 0, "A NULL column reads as zero, and was %d", n);

		String t;
		res.@scan_field_or_default(1, &t)!!;
		assert(t == "x", "A column with a value reads as always, and was '%s'", t);
		mem::free(t.ptr);

		// A column the result does not have: the empty value, and no fault.
		int absent_number = 7;
		res.@scan_field_or_default(99, &absent_number)!!;
		assert(absent_number == 0, "A missed column reads as zero, and was %d", absent_number);

		String absent_text;
		res.@scan_field_or_default(99, &absent_text)!!;
		assert(absent_text.len == 0, "A missed column reads as an empty text");
		if (absent_text.ptr != null) mem::free(absent_text.ptr);

		// The strict door next to it: the same read refuses there.
		int strict;
		if (catch err = res.scan_field(99, any_make(&strict, int::typeid)))
		{
			assert(err == sql::ILLEGAL_COLUMN_ACCESS, "Expected ILLEGAL_COLUMN_ACCESS, got %s", err);
		}
		else
		{
			assert(false, "scan_field should refuse a column the result does not have");
		}
	};
}

fn void test_scan_field_or_default_before_the_first_row() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();

		Result res = conn.query(`SELECT 5 AS v`)!!;
		defer res.close();

		// Before the first row there is no answer: the empty value.
		int early = 3;
		res.@scan_field_or_default(0, &early)!!;
		assert(early == 0, "A read before the first row reads as zero, and was %d", early);

		assert(res.next(), "Expected one row");
		res.@scan_field_or_default(0, &early)!!;
		assert(early == 5, "On the row, the value is the value");
	};
}

// ---------------------------------------------------------------------------
// Law: release-before-response as an API shape
// ---------------------------------------------------------------------------

// A scope body that runs one command and leaves: the give-back is the
// door's, and not this body's to remember.
fn void? run_select_body(void* context, sql::Connection conn)
{
	conn.exec(`SELECT 1`)!;
}

// The transaction body that writes and never commits: whatever it wrote is
// rolled back when the scope ends, because the release reads the open flag
// of the connection itself.
fn void? insert_without_committing_body(void* context, sql::Connection conn)
{
	conn.exec(`INSERT INTO sql_c3_parity VALUES (7)`)!;
	// No commit here.
}

// The transaction body that commits: the commit is proven by the tag inside
// tx_commit, and the release finds no transaction open.
fn void? insert_and_commit_body(void* context, sql::Connection conn)
{
	conn.exec(`INSERT INTO sql_c3_parity VALUES (9)`)!;
	conn.tx_commit()!;
}

// Makes the table the pool doors of this file run against, on a connection
// of its own, and hands the pool back: one connection, idle when idle. The
// table is dropped again by `drop_parity_table` at the end of the test that
// made it.
fn sql::Pool*? make_parity_pool()
{
	sql::Connection setup = sql::open("postgres", connection_string())!!;
	defer setup.close();
	setup.exec(`DROP TABLE IF EXISTS sql_c3_parity`)!!;
	setup.exec(`CREATE TABLE sql_c3_parity (x int)`)!!;
	return sql::create_pool_with_wait("postgres", connection_string(), 1, IDLE_TIMEOUT, IDLE_TIMEOUT);
}

fn void drop_parity_table()
{
	sql::Connection cleanup = sql::open("postgres", connection_string())!!;
	defer cleanup.close();
	cleanup.exec(`DROP TABLE IF EXISTS sql_c3_parity`)!!;
}

fn void test_pool_doors_give_back_before_they_answer() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Pool* pool = make_parity_pool()!!;

		// One command, one checkout: the write goes through a connection that
		// is given back before the count is answered.
		sz written = sql::pool_exec(pool, `INSERT INTO sql_c3_parity VALUES (1), (2), (3)`)!!;
		assert(written == 3, "The INSERT wrote 3 rows, and wrote %d", written);
		assert(pool.conns_inuse.len() == 0, "pool_exec should have given the connection back before it answered");

		Total total = sql::pool_query_row{Total}(pool, `SELECT count(*) AS total FROM sql_c3_parity`)!!;
		assert(total.total == 3, "The read sees what the write wrote, and saw %d", total.total);
		assert(pool.conns_inuse.len() == 0, "pool_query_row should have given the connection back before it answered");

		List{Num}? rows_made = sql::pool_query_rows{Num}(pool, `SELECT x FROM sql_c3_parity ORDER BY x`);
		if (catch err = rows_made)
		{
			assert(false, "pool_query_rows failed: %s", err);
		}
		List{Num} rows = rows_made;
		defer rows.free();
		assert(rows.len() == 3, "pool_query_rows read 3 rows, and read %d", rows.len());
		assert(rows[0].x == 1 && rows[2].x == 3, "The rows are in order");
		assert(pool.conns_inuse.len() == 0, "pool_query_rows should have given the connection back before it answered");

		sql::Rows{Num}? block_made = sql::pool_collect_rows{Num}(pool, `SELECT x FROM sql_c3_parity ORDER BY x`);
		if (catch err = block_made)
		{
			assert(false, "pool_collect_rows failed: %s", err);
		}
		sql::Rows{Num} block = block_made;
		defer block.free();
		assert(block.len() == 3, "pool_collect_rows read 3 rows, and read %d", block.len());
		assert(pool.conns_inuse.len() == 0, "pool_collect_rows should have given the connection back before it answered");

		// The arena doors read the same rows into the allocator they are
		// given, and give the connection back the same way.
		@pool()
		{
			Total in_arena = sql::pool_query_row_in{Total}(tmem, pool, `SELECT count(*) AS total FROM sql_c3_parity`)!!;
			assert(in_arena.total == 3, "pool_query_row_in read the row, and read %d", in_arena.total);
			assert(pool.conns_inuse.len() == 0, "pool_query_row_in should have given the connection back before it answered");

			List{Num}? in_rows_made = sql::pool_query_rows_in{Num}(tmem, pool, `SELECT x FROM sql_c3_parity ORDER BY x`);
			if (catch err = in_rows_made)
			{
				assert(false, "pool_query_rows_in failed: %s", err);
			}
			List{Num} in_rows = in_rows_made;
			assert(in_rows.allocator.ptr == tmem.ptr, "pool_query_rows_in should take the rows from the given allocator");
			assert(in_rows.len() == 3, "pool_query_rows_in read 3 rows, and read %d", in_rows.len());
			assert(in_rows[0].x == 1 && in_rows[2].x == 3, "The rows are in order");
			assert(pool.conns_inuse.len() == 0, "pool_query_rows_in should have given the connection back before it answered");

			if (try Num none = sql::pool_query_row_in{Num}(tmem, pool, `SELECT x FROM sql_c3_parity WHERE x > 10`))
			{
				assert(false, "pool_query_row_in should answer NOT_FOUND for an empty result");
			}
			assert(pool.conns_inuse.len() == 0, "pool_query_row_in should give the connection back when nothing is found");
		};

		// The connection is idle in the pool, ready for the next checkout.
		assert(pool.conns_unused.len() == 1, "The connection should be idle in the pool");

		pool.free()!!;
		drop_parity_table();
	};
}

fn void test_pool_exec_in_uses_the_request_arena() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Pool*? made_pool = make_parity_pool();
		if (catch err = made_pool)
		{
			assert(false, "making the pool failed: %s", err);
		}
		sql::Pool* pool = made_pool;

		@pool()
		{
			sz? written = sql::pool_exec_in(tmem, pool,
				`INSERT INTO sql_c3_parity VALUES ($1)`, (long)4);
			if (catch err = written) { assert(false, "pool_exec_in failed: %s", err); }
			sz affected = written;
			assert(affected == 1, "pool_exec_in should affect one row, got %d", affected);
			assert(pool.conns_inuse.len() == 0, "pool_exec_in should give the connection back");

			sz? selected = sql::pool_exec_in(tmem, pool,
				`SELECT x FROM sql_c3_parity WHERE x = $1`, (long)4);
			if (catch err = selected) { assert(false, "pool_exec_in SELECT failed: %s", err); }
			sz ignored = selected;
			assert(ignored == 0, "A SELECT should affect zero rows, got %d", ignored);
			assert(pool.conns_inuse.len() == 0, "pool_exec_in should give the connection back after a SELECT");
		};

		if (catch err = pool.free()) { assert(false, "freeing the pool failed: %s", err); }
		drop_parity_table();
	};
}

fn void test_with_connection_gives_back_on_the_return() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Pool* pool = make_parity_pool()!!;

		// The scope body runs its command without a release of its own: the
		// give-back is the door's.
		pool.with_connection(&run_select_body, null)!!;
		assert(pool.conns_inuse.len() == 0, "The connection should be back in the pool when the scope ended");
		assert(pool.conns_unused.len() == 1, "The connection should be idle, not closed");

		pool.free()!!;
		drop_parity_table();
	};
}

fn void test_in_transaction_rolls_back_the_exit_that_skips_the_commit() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Pool* pool = make_parity_pool()!!;

		// The scope wrote a row and skipped the commit: the release rolled
		// the transaction back, since the open flag of the connection itself
		// is what the release reads. Nothing was written.
		pool.in_transaction(&insert_without_committing_body, null)!!;
		assert(pool.conns_inuse.len() == 0, "The connection should be back in the pool after the uncommitted exit");

		Total after_rollback = sql::pool_query_row{Total}(pool, `SELECT count(*) AS total FROM sql_c3_parity`)!!;
		assert(after_rollback.total == 0, "An exit that skips the commit writes nothing, and wrote %d", after_rollback.total);

		// The scope that commits: the row is there, and the connection is
		// back in the pool.
		pool.in_transaction(&insert_and_commit_body, null)!!;
		assert(pool.conns_inuse.len() == 0, "The connection should be back in the pool after the commit");

		Total after_commit = sql::pool_query_row{Total}(pool, `SELECT count(*) AS total FROM sql_c3_parity`)!!;
		assert(after_commit.total == 1, "The committed row is the one that stayed, and %d stayed", after_commit.total);

		pool.free()!!;
		drop_parity_table();
	};
}
