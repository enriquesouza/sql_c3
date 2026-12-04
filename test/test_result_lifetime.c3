// Tests of the lifetime of a result against its connection: a result is safe
// to close after the connection it came from was closed.
//
// SQLite is the driver that has to make that work. Its sqlite3_close fails
// with SQLITE_BUSY while a statement is open, so the driver closes with
// sqlite3_close_v2, which defers the real close of the handle until every
// statement is finalized. What a result has already handed over is copied,
// and stays valid whatever happens to the result or the connection.
module resultlifetest @feat(!NO_SQLITE);

import std::io;
import sql;

// The database of these tests: a file of its own, under the build directory.
const String SQLITE_FILE = "build/sql_c3_lifetime.sqlite";

// A SQLite connection to a fresh, empty database: the file of the last run is
// deleted first. The fault of `sql::open` is the caller's to report, and so
// is the command that creates the table.
fn sql::Connection? open_db()
{
	(void)io::file::delete(SQLITE_FILE);
	return sql::open("sqlite", SQLITE_FILE);
}

// ---------------------------------------------------------------------------
// A result closed after its connection
// ---------------------------------------------------------------------------

// The result of a query is closed after the connection it came from: no
// crash, and the test exits clean. This is what sqlite3_close_v2 buys: the
// plain sqlite3_close would fail with SQLITE_BUSY, and leave the handle open.
fn void test_result_closed_after_its_connection() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection? opened = open_db();
		if (catch err = opened)
		{
			assert(false, "SQLite should open %s: %s", SQLITE_FILE, err);
		}
		sql::Connection conn = opened;
		sz? created = conn.exec(`CREATE TABLE sql_c3_lifetime (text TEXT)`);
		if (catch err = created)
		{
			assert(false, "The table should have been created: %s", err);
		}
		assert(created == 0, "The CREATE TABLE should affect no row, but did %d", created);

		sz? inserted = conn.exec(`INSERT INTO sql_c3_lifetime (text) VALUES ('kept')`);
		if (catch err = inserted)
		{
			assert(false, "The insert should have run: %s", err);
		}
		assert(inserted == 1, "The INSERT should affect 1 row, but did %d", inserted);

		sql::Result? made = conn.query(`SELECT text FROM sql_c3_lifetime`);
		if (catch err = made)
		{
			assert(false, "The query should have run: %s", err);
		}
		sql::Result res = made;
		assert(res.next(), "Expected the row of the insert");

		// The connection is closed while the statement of the result is still
		// open: the driver defers the real close of the handle until the last
		// statement is finalized.
		conn.close();

		// The result is closed after its connection: no crash, nothing leaks.
		res.close();
	};
}

// ---------------------------------------------------------------------------
// Values scanned before the connection is closed
// ---------------------------------------------------------------------------

// What a result already scanned is a copy on the heap, and stays valid after
// the result and its connection are both closed.
fn void test_scanned_values_stay_valid_after_the_connection_close() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection? opened = open_db();
		if (catch err = opened)
		{
			assert(false, "SQLite should open %s: %s", SQLITE_FILE, err);
		}
		sql::Connection conn = opened;
		sz? created = conn.exec(`CREATE TABLE sql_c3_lifetime (text TEXT)`);
		if (catch err = created)
		{
			assert(false, "The table should have been created: %s", err);
		}

		sz? inserted = conn.exec(`INSERT INTO sql_c3_lifetime (text) VALUES ('outlives')`);
		if (catch err = inserted)
		{
			assert(false, "The insert should have run: %s", err);
		}

		sql::Result? made = conn.query(`SELECT text FROM sql_c3_lifetime`);
		if (catch err = made)
		{
			assert(false, "The query should have run: %s", err);
		}
		sql::Result res = made;
		assert(res.next(), "Expected the row of the insert");
		String text;
		if (catch err = res.scan(text))
		{
			assert(false, "The text should have been scanned: %s", err);
		}

		// The result first, then the connection: the order the documentation
		// asks for.
		res.close();
		conn.close();

		// The scanned text is a copy on the heap, not a view into the result:
		// it stayed valid through both closes.
		assert(text == "outlives", "The text should be 'outlives', it is '%s'", text);
		mem::free(text.ptr);
	};
}

// ---------------------------------------------------------------------------
// A result still open while another connection runs
// ---------------------------------------------------------------------------

// A result is still open, on a row, while a second connection to the same
// file runs a command of its own: the two do not disturb each other.
fn void test_result_open_while_another_connection_runs() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection? opened = open_db();
		if (catch err = opened)
		{
			assert(false, "SQLite should open %s: %s", SQLITE_FILE, err);
		}
		sql::Connection first = opened;
		sz? created = first.exec(`CREATE TABLE sql_c3_lifetime (text TEXT)`);
		if (catch err = created)
		{
			assert(false, "The table should have been created: %s", err);
		}

		sz? inserted = first.exec(`INSERT INTO sql_c3_lifetime (text) VALUES ('first')`);
		if (catch err = inserted)
		{
			assert(false, "The first insert should have run: %s", err);
		}
		sz? inserted_again = first.exec(`INSERT INTO sql_c3_lifetime (text) VALUES ('second')`);
		if (catch err = inserted_again)
		{
			assert(false, "The second insert should have run: %s", err);
		}

		// The result of the first connection, on its first row.
		sql::Result? made = first.query(`SELECT text FROM sql_c3_lifetime`);
		if (catch err = made)
		{
			assert(false, "The query should have run: %s", err);
		}
		sql::Result res = made;
		assert(res.next(), "Expected the first row");
		String text;
		if (catch err = res.scan(text))
		{
			assert(false, "The first row should have been scanned: %s", err);
		}
		assert(text == "first", "The first row should be 'first', it is '%s'", text);
		mem::free(text.ptr);

		// A second connection to the same file runs a command while the result
		// of the first is open. Reading is safe side by side.
		sql::Connection? other_opened = sql::open("sqlite", SQLITE_FILE);
		if (catch err = other_opened)
		{
			assert(false, "The second connection should have opened: %s", err);
		}
		sql::Connection second = other_opened;
		defer second.close();

		sql::Result? counted = second.query(`SELECT count(*) FROM sql_c3_lifetime`);
		if (catch err = counted)
		{
			assert(false, "The count should have run: %s", err);
		}
		sql::Result other = counted;
		defer other.close();
		assert(other.next(), "The count should have a row");
		long count;
		if (catch err = other.scan(count))
		{
			assert(false, "The count should have been scanned: %s", err);
		}
		assert(count == 2, "The second connection should see 2 rows, it saw %d", count);

		// The result of the first connection still has its rows, whole and in
		// order, while the second connection works.
		assert(res.next(), "Expected the second row after the other connection ran");
		if (catch err = res.scan(text))
		{
			assert(false, "The second row should have been scanned: %s", err);
		}
		assert(text == "second", "The second row should be 'second', it is '%s'", text);
		mem::free(text.ptr);
		assert(res.next() == false, "There should be no row after the second one");

		// And it closes after its connection, like in the first test.
		first.close();
		res.close();
	};
}