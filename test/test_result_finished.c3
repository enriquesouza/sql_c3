// Tests of `Result.finished`: a result that ended because the driver failed
// is told apart from one that ran out of rows.
//
// `next` answers false in both cases. The failures are produced with plain
// SQL on SQLite, which produces its rows one step at a time: abs() of the
// smallest integer overflows, and raises an error, at the moment its row is
// produced.
//
// `finished` is not called after `close`, which frees the result: that is
// forbidden by the documentation, like every other call on a closed result.
module finishtest @feat(!NO_PQ);

import std::io;
import std::collections::list;
import sql;
import testconfig;

// The SQLite database of these tests: a file of its own, under the build directory.
const String SQLITE_FILE = "build/finishtest.sqlite";

// A statement whose only row is never produced: the overflow is raised by the
// first step.
const String OVERFLOW_ON_THE_FIRST_ROW = `SELECT abs(-9223372036854775808) AS n`;

// A statement that produces its rows up to the 1000th, and fails on the
// 1001st: abs() overflows from the moment the row number passes 1000.
const String OVERFLOW_ON_ROW_1001 = `WITH RECURSIVE series(n) AS (SELECT 1 AS n UNION ALL SELECT n + 1 FROM series WHERE n < 2000)
	SELECT n, 'row ' || n AS label, abs(-9223372036854775807 - (n > 1000)) AS m FROM series`;

// The greatest value of a long, as abs() answers it for the rows before.
const long GREATEST = 9223372036854775807L;

// A row of the series: its number and its text. The text is a copy on the
// heap: a row that is read and not released would leak, which MEMCHECK
// reports.
struct Labelled
{
	long n;
	String label;
}

fn String pg_connection_string()
{
	return testconfig::connection_string("SQL_C3_TEST_PG", "postgres://postgres@localhost/postgres");
}

// A SQLite connection to an empty database under the build directory, or the
// fault of the open, for the caller to answer.
fn sql::Connection? open_sqlite()
{
	(void)io::file::delete(SQLITE_FILE);
	return sql::open("sqlite", SQLITE_FILE);
}

// ---------------------------------------------------------------------------
// SQLite: results that end because there are no more rows
// ---------------------------------------------------------------------------

fn void test_sqlite_finished_answers_nothing_at_the_end_of_the_rows() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection? made_conn = open_sqlite();
		if (catch err = made_conn)
		{
			assert(false, "open_sqlite failed: %s", err);
		}
		sql::Connection conn = made_conn;
		defer conn.close();

		// Three rows, all read.
		Result? made_res = conn.query(`SELECT 1 AS n UNION ALL SELECT 2 UNION ALL SELECT 3`);
		if (catch err = made_res)
		{
			assert(false, "conn.query failed: %s", err);
		}
		Result res = made_res;
		defer res.close();
		sz count = 0;
		while (res.next())
		{
			count++;
		}
		assert(count == 3, "Expected three rows, read %d", count);
		assert(@ok(res.finished()), "A result that ran out of rows did not fail, but finished() answered a fault");

		// A result without a row.
		Result? made_none = conn.query(`SELECT 1 AS n WHERE 0`);
		if (catch err = made_none)
		{
			assert(false, "conn.query failed: %s", err);
		}
		Result none = made_none;
		defer none.close();
		assert(!none.next(), "A result without rows answered a row");
		assert(@ok(none.finished()), "An empty result did not fail, but finished() answered a fault");

		// A loop that stops on a row: the result has not ended.
		Result? made_stopped = conn.query(`SELECT 1 AS n UNION ALL SELECT 2`);
		if (catch err = made_stopped)
		{
			assert(false, "conn.query failed: %s", err);
		}
		Result stopped = made_stopped;
		defer stopped.close();
		assert(stopped.next(), "Expected the first row");
		assert(@ok(stopped.finished()), "finished() called before the end answered a fault");
		assert(stopped.next(), "Expected the second row after finished() was asked on the first");
		assert(!stopped.next(), "Expected no row after the second");
		assert(@ok(stopped.finished()), "A result that ran out of rows did not fail, but finished() answered a fault");
	};
}

fn void test_sqlite_finished_answers_nothing_before_the_first_next() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection? made_conn = open_sqlite();
		if (catch err = made_conn)
		{
			assert(false, "open_sqlite failed: %s", err);
		}
		sql::Connection conn = made_conn;
		defer conn.close();

		// Nothing has failed yet, even for a statement whose first step will.
		Result? made = conn.query(OVERFLOW_ON_THE_FIRST_ROW);
		if (catch err = made)
		{
			assert(false, "conn.query failed: %s", err);
		}
		Result res = made;
		defer res.close();
		assert(@ok(res.finished()), "finished() answered a fault before next() was called");

		// The failure is still answered once the step was made.
		assert(!res.next(), "next() answered a row although its step fails");
		if (catch err = res.finished())
		{
			assert(err == sql::COMMAND_FAILED, "Expected COMMAND_FAILED, got %s", err);
		}
		else
		{
			assert(false, "finished() should answer the failure of the step");
		}
		assert(conn.last_error().contains("integer overflow"), "Expected 'integer overflow', got '%s'", conn.last_error());
	};
}

// ---------------------------------------------------------------------------
// SQLite: results that end because the driver failed
// ---------------------------------------------------------------------------

fn void test_sqlite_first_step_fails() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection? made_conn = open_sqlite();
		if (catch err = made_conn)
		{
			assert(false, "open_sqlite failed: %s", err);
		}
		sql::Connection conn = made_conn;
		defer conn.close();

		// The command compiles: the failure comes with the row it should produce.
		Result? made = conn.query(OVERFLOW_ON_THE_FIRST_ROW);
		if (catch err = made)
		{
			assert(false, "conn.query failed: %s", err);
		}
		Result res = made;
		defer res.close();

		assert(!res.next(), "next() answered a row although its step fails");
		if (catch err = res.finished())
		{
			assert(err == sql::COMMAND_FAILED, "Expected COMMAND_FAILED, got %s", err);
		}
		else
		{
			assert(false, "A failed first step looks like an empty result unless finished() answers it");
		}

		// The connection describes the failure.
		assert(conn.last_error().contains("integer overflow"), "Expected 'integer overflow', got '%s'", conn.last_error());
		// SQLite's generic error maps to no SQLSTATE.
		assert(conn.last_sqlstate().len == 0, "Expected no SQLSTATE, got '%s'", conn.last_sqlstate());

		// The row cannot be read, and the result does not come back to life.
		long n = 1;
		if (catch err = res.scan(n))
		{
			assert(err == sql::ILLEGAL_COLUMN_ACCESS, "Expected ILLEGAL_COLUMN_ACCESS, got %s", err);
		}
		else
		{
			assert(false, "A row that was never produced was scanned");
		}
		assert(!res.next(), "next() answered a row after the result had failed: the statement was run again");

		// The connection still works, and says why the command failed: a
		// direct exec of it is refused as before.
		if (catch err = conn.exec(OVERFLOW_ON_THE_FIRST_ROW))
		{
			assert(err == sql::COMMAND_FAILED, "Expected COMMAND_FAILED from exec, got %s", err);
			assert(conn.last_error().contains("integer overflow"), "Expected 'integer overflow' from exec, got '%s'", conn.last_error());
		}
		else
		{
			assert(false, "exec should be refused for a command whose row overflows");
		}
	};
}

fn void test_sqlite_failure_in_the_middle_of_the_rows() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection? made_conn = open_sqlite();
		if (catch err = made_conn)
		{
			assert(false, "open_sqlite failed: %s", err);
		}
		sql::Connection conn = made_conn;
		defer conn.close();

		Result? made = conn.query(OVERFLOW_ON_ROW_1001);
		if (catch err = made)
		{
			assert(false, "conn.query failed: %s", err);
		}
		Result res = made;
		defer res.close();

		// The rows before the failure are whole, and they are all there are.
		sz rows = 0;
		long last = 0;
		while (res.next())
		{
			long n;
			String label;
			long m;
			if (catch err = res.scan(n, label, m))
			{
				assert(false, "res.scan failed: %s", err);
			}
			rows++;
			last = n;
			assert(n == (long)rows, "The %dth row has n = %d", rows, n);
			assert(m == GREATEST, "abs() should answer %d before the failure, answered %d", GREATEST, m);
			mem::free(label.ptr);
		}
		assert(rows == 1000 && last == 1000, "Expected 1000 rows before the failure, read %d, the last with n = %d", rows, last);

		// `next` answered false as at the end of the rows: `finished` tells
		// that the statement failed instead.
		if (catch err = res.finished())
		{
			assert(err == sql::COMMAND_FAILED, "Expected COMMAND_FAILED, got %s", err);
		}
		else
		{
			assert(false, "The statement failed after 1000 rows, and finished() answered nothing: the result was truncated silently");
		}
		assert(conn.last_error().contains("integer overflow"), "Expected 'integer overflow', got '%s'", conn.last_error());

		// The result does not come back to life.
		assert(!res.next(), "next() answered a row after the result had failed: the statement was run again");
	};
}

// The error of a constraint, which has a SQLSTATE, met by the first step of a
// command that writes.
fn void test_sqlite_failed_command_with_a_sqlstate() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection? made_conn = open_sqlite();
		if (catch err = made_conn)
		{
			assert(false, "open_sqlite failed: %s", err);
		}
		sql::Connection conn = made_conn;
		defer conn.close();

		if (catch err = conn.exec(`CREATE TABLE fin_values (n INTEGER UNIQUE)`))
		{
			assert(false, "conn.exec failed: %s", err);
		}
		if (catch err = conn.exec(`INSERT INTO fin_values (n) VALUES (1001)`))
		{
			assert(false, "conn.exec failed: %s", err);
		}

		// The rows of a command with RETURNING come at its end, and the 1001st
		// value hits the constraint: no row comes, and the rows written before
		// are rolled back.
		Result? made = conn.query(`INSERT INTO fin_values (n)
			WITH RECURSIVE series(n) AS (SELECT 1 AS n UNION ALL SELECT n + 1 FROM series WHERE n < 2000)
			SELECT n FROM series RETURNING n`);
		if (catch err = made)
		{
			assert(false, "conn.query failed: %s", err);
		}
		Result res = made;
		defer res.close();

		assert(!res.next(), "next() answered a row although the command fails");
		if (catch err = res.finished())
		{
			assert(err == sql::COMMAND_FAILED, "Expected COMMAND_FAILED, got %s", err);
		}
		else
		{
			assert(false, "finished() should answer the failure of the command");
		}
		assert(conn.last_error().contains("UNIQUE constraint failed"), "Expected a UNIQUE constraint failure, got '%s'", conn.last_error());
		// unique_violation, as a server that has SQLSTATEs answers it.
		assert(conn.last_sqlstate() == "23505", "Expected the SQLSTATE 23505, got '%s'", conn.last_sqlstate());

		// What was written before the failure is gone.
		Labelled? made_left = sql::query_row{Labelled}(conn, `SELECT count(*) AS n, 'rows' AS label FROM fin_values`);
		if (catch err = made_left)
		{
			assert(false, "sql::query_row failed: %s", err);
		}
		Labelled left = made_left;
		assert(left.n == 1, "The failed command should have written nothing, left %d rows", left.n);
		sql::@free_scanned(left);
	};
}

// ---------------------------------------------------------------------------
// SQLite: reading rows into a struct
// ---------------------------------------------------------------------------

fn void test_sqlite_query_rows_answers_the_failure() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection? made_conn = open_sqlite();
		if (catch err = made_conn)
		{
			assert(false, "open_sqlite failed: %s", err);
		}
		sql::Connection conn = made_conn;
		defer conn.close();

		// The 1000 rows before the failure are read, then released: the
		// failure is answered, not a list of 1000 rows.
		if (catch err = sql::query_rows{Labelled}(conn, OVERFLOW_ON_ROW_1001))
		{
			assert(err == sql::COMMAND_FAILED, "Expected COMMAND_FAILED, got %s", err);
		}
		else
		{
			assert(false, "The statement failed after 1000 rows, and query_rows answered a short list");
		}
		assert(conn.last_error().contains("integer overflow"), "Expected 'integer overflow', got '%s'", conn.last_error());

		// A statement that fails before its first row.
		if (catch err = sql::query_rows{Labelled}(conn, OVERFLOW_ON_THE_FIRST_ROW))
		{
			assert(err == sql::COMMAND_FAILED, "Expected COMMAND_FAILED, got %s", err);
		}
		else
		{
			assert(false, "The statement failed before its first row, and query_rows answered an empty list");
		}

		// The rows that are produced are still read whole.
		List{Labelled}? made = sql::query_rows{Labelled}(conn,
			`WITH RECURSIVE series(n) AS (SELECT 1 AS n UNION ALL SELECT n + 1 FROM series WHERE n < 2000)
			SELECT n, 'row ' || n AS label FROM series WHERE n <= 5`);
		if (catch err = made)
		{
			assert(false, "sql::query_rows failed: %s", err);
		}
		List{Labelled} rows = made;
		assert(rows.len() == 5, "Expected five rows, got %d", rows.len());
		Labelled fifth = rows[4];
		assert(fifth.n == 5 && fifth.label == "row 5", "The fifth row is %d, '%s'", fifth.n, fifth.label);
		foreach (&scanned : rows)
		{
			sql::@free_scanned(scanned);
		}
		rows.free();
	};
}

fn void test_sqlite_query_row_answers_the_failure() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection? made_conn = open_sqlite();
		if (catch err = made_conn)
		{
			assert(false, "open_sqlite failed: %s", err);
		}
		sql::Connection conn = made_conn;
		defer conn.close();

		// A statement that fails before its first row is not an empty result.
		if (catch err = sql::query_row{Labelled}(conn, OVERFLOW_ON_THE_FIRST_ROW))
		{
			assert(err == sql::COMMAND_FAILED, "Expected COMMAND_FAILED, got %s", err);
		}
		else
		{
			assert(false, "The statement failed before its first row, and query_row answered NOT_FOUND or a row");
		}

		// One that fails after its first row answers that row.
		Labelled? made = sql::query_row{Labelled}(conn, OVERFLOW_ON_ROW_1001);
		if (catch err = made)
		{
			assert(false, "sql::query_row failed: %s", err);
		}
		Labelled first = made;
		assert(first.n == 1 && first.label == "row 1", "The first row is %d, '%s'", first.n, first.label);
		sql::@free_scanned(first);

		// A result without a row is still not a failed command.
		if (catch err = sql::query_row{Labelled}(conn, `SELECT 1 AS n, 'one' AS label WHERE 0`))
		{
			assert(err == NOT_FOUND, "Expected NOT_FOUND, got %s", err);
		}
		else
		{
			assert(false, "A query without rows should not answer a row");
		}
	};
}

// ---------------------------------------------------------------------------
// PostgreSQL
// ---------------------------------------------------------------------------

fn void test_postgres_finished_answers_nothing() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection? made_conn = sql::open("postgres", pg_connection_string());
		if (catch err = made_conn)
		{
			assert(false, "sql::open of the PostgreSQL test database failed: %s", err);
		}
		sql::Connection conn = made_conn;
		defer conn.close();

		// A driver that receives a whole result before it answers it: `next`
		// cannot fail, so there is nothing for `finished` to answer.
		Result? made_res = conn.query(`SELECT n FROM generate_series(1, 3) AS n`);
		if (catch err = made_res)
		{
			assert(false, "conn.query failed: %s", err);
		}
		Result res = made_res;
		defer res.close();
		sz count = 0;
		while (res.next())
		{
			count++;
		}
		assert(count == 3, "Expected three rows, read %d", count);
		assert(@ok(res.finished()), "finished() answered a fault after a result that ran out of rows");

		Result? made_none = conn.query(`SELECT 1::bigint AS n WHERE false`);
		if (catch err = made_none)
		{
			assert(false, "conn.query failed: %s", err);
		}
		Result none = made_none;
		defer none.close();
		assert(!none.next(), "A result without rows answered a row");
		assert(@ok(none.finished()), "finished() answered a fault after an empty result");

		// A command that fails is answered by `query`, at any row: there is
		// no result to finish.
		if (catch err = conn.query(`SELECT abs('-9223372036854775808'::bigint) AS n`))
		{
			assert(err == sql::COMMAND_FAILED, "Expected COMMAND_FAILED, got %s", err);
			assert(conn.last_error().contains("out of range"), "Expected 'out of range', got '%s'", conn.last_error());
		}
		else
		{
			assert(false, "The server should refuse abs() of the smallest bigint");
		}

		// After it, a result still ends by running out of rows.
		Result? made_after = conn.query(`SELECT 1::bigint AS n`);
		if (catch err = made_after)
		{
			assert(false, "conn.query failed: %s", err);
		}
		Result after = made_after;
		defer after.close();
		assert(after.next() && !after.next(), "Expected one row, then no more");
		assert(@ok(after.finished()), "finished() answered a fault after a result that ran out of rows");
	};
}
