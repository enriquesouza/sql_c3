// Tests of what the PostgreSQL driver answers: a commit that says whether
// anything was written, the SQLSTATE of a failure, a connection whose backend
// is gone, and statements that are prepared once and run by name.
module pqdrivertest @feat(!NO_PQ);

import std::collections::list;
import sql;
import sql_pq;
import pq;
import testconfig;

fn String connection_string()
{
	return testconfig::connection_string("SQL_C3_TEST_PG", "postgres://postgres@localhost/postgres");
}

struct Row
{
	long id;
	String name;
}

struct Total
{
	long total;
}

// A statement is registered by the address of its text, so it is a literal,
// and it is run by passing that same literal.
const String SELECT_ROW = `SELECT $1::bigint AS id, $2::text AS name`;

// The same text at another address: the generic path.
const String SELECT_ROW_UNREGISTERED = `SELECT $1::bigint AS id,  $2::text AS name`;

// A command whose parameters leave a gap: the server cannot infer the type of
// $2, so the three types are declared.
const String SELECT_THIRD = `SELECT $3::bigint AS id`;

// A command with a syntax error: the server refuses to prepare it, and
// refuses to run it by the generic path as well.
const String BROKEN = `SELECT FROM WHERE`;
const String TWO_COMMANDS = `SELECT 1 AS a; SELECT 2 AS a`;

// The registry is filled when the program starts, before any connection, and
// lives as long as the program: the place of these calls is an @init
// function, not a test.
fn void register_statements() @init
{
	// Registering the same statement again changes nothing.
	sql_pq::register_prepared("sql_c3_select_row", SELECT_ROW)!!;
	sql_pq::register_prepared("sql_c3_select_row", SELECT_ROW)!!;
	sql_pq::register_prepared("sql_c3_select_third", SELECT_THIRD,
		{ pq::Oid.INT8OID, pq::Oid.INT4OID, pq::Oid.INT8OID })!!;
	sql_pq::register_prepared("sql_c3_broken", BROKEN)!!;
}

fn void test_commit_says_whether_something_was_written() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();
		conn.exec(`CREATE TEMPORARY TABLE sql_c3_driver (id bigint PRIMARY KEY)`)!!;

		// A transaction that commits.
		conn.tx_begin()!!;
		conn.exec(`INSERT INTO sql_c3_driver VALUES (1)`)!!;
		conn.tx_commit()!!;
		assert(!conn.tx_in_progress(), "After a commit no transaction is in progress");

		// A statement fails inside the next transaction, which the server then
		// holds as aborted. The commit of that transaction answers COMMAND_OK
		// with the tag ROLLBACK, having written nothing.
		conn.tx_begin()!!;
		if (catch err = conn.exec(`INSERT INTO sql_c3_driver VALUES (1)`))
		{
			assert(err == sql::COMMAND_FAILED, "Expected COMMAND_FAILED, got %s", err);
		}
		if (catch err = conn.tx_commit())
		{
			assert(err == sql::TX_ROLLED_BACK, "Expected TX_ROLLED_BACK, got %s", err);
		}
		else
		{
			assert(false, "The commit of an aborted transaction should not report success");
		}
		assert(!conn.tx_in_progress(), "After a rolled back commit no transaction is in progress");

		// Only the first insert was written, and the connection still works.
		Total counted = sql::query_row{Total}(conn, `SELECT count(*) AS total FROM sql_c3_driver`)!!;
		assert(counted.total == 1, "Only the first insert should have been written, found %d", counted.total);
	};
}

fn void test_last_sqlstate() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();

		assert(conn.last_sqlstate().len == 0, "A new connection has no SQLSTATE, and had '%s'", conn.last_sqlstate());
		conn.exec(`CREATE TEMPORARY TABLE sql_c3_state (id bigint PRIMARY KEY)`)!!;
		assert(conn.last_sqlstate().len == 0, "A command that succeeds leaves no SQLSTATE, and left '%s'", conn.last_sqlstate());

		if (catch err = conn.exec(`INSERT INTO sql_c3_state VALUES (1), (1)`))
		{
			assert(err == sql::COMMAND_FAILED, "Expected COMMAND_FAILED, got %s", err);
			assert(conn.last_sqlstate() == "23505", "A duplicate key is 23505, and was '%s'", conn.last_sqlstate());
		}
		else
		{
			assert(false, "A duplicate key should fail");
		}
		if (catch err = conn.exec(`UPDATE sql_c3_no_such_table SET id = 1`))
		{
			assert(err == sql::COMMAND_FAILED, "Expected COMMAND_FAILED, got %s", err);
			assert(conn.last_sqlstate() == "42P01", "An undefined table is 42P01, and was '%s'", conn.last_sqlstate());
		}
		else
		{
			assert(false, "An undefined table should fail");
		}
	};
}

fn void test_is_dead() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();
		assert(!conn.is_dead(), "A connection that works is not dead");

		// The server ends the backend of this connection. Whether the answer
		// to that command arrives or not, the next command finds the socket
		// closed; a few may slip through before the backend is gone.
		(void)conn.query(`SELECT pg_terminate_backend(pg_backend_pid())`);
		sz attempts = 0;
		while (!conn.is_dead() && attempts < 20)
		{
			(void)conn.exec(`SELECT 1`);
			attempts++;
		}
		assert(conn.is_dead(), "The backend was terminated, so the connection should be dead");
		assert(!conn.tx_in_progress(), "A dead connection has no transaction in progress");
	};
}

fn void test_prepared_statement() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{

		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();

		// Run by name, and by the generic path: the same rows, with the same
		// parameters, quotes and all.
		for (int round = 0; round < 3; round++)
		{
			List{Row} by_name = sql::query_rows{Row}(conn, SELECT_ROW, (long)7, "sete ' ; --")!!;
			List{Row} by_text = sql::query_rows{Row}(conn, SELECT_ROW_UNREGISTERED, (long)7, "sete ' ; --")!!;
			assert(by_name.len() == 1 && by_text.len() == 1, "Each path should answer one row");

			Row named = by_name[0];
			Row textual = by_text[0];
			assert(named.id == 7 && named.name == "sete ' ; --", "By name: %d, '%s'", named.id, named.name);
			assert(textual.id == 7 && textual.name == "sete ' ; --", "By text: %d, '%s'", textual.id, textual.name);

			foreach (&row : by_name) sql::@free_scanned(row);
			foreach (&row : by_text) sql::@free_scanned(row);
			by_name.free();
			by_text.free();
		}

		// NULL parameters go through the prepared path as NULL.
		Row absent = sql::query_row{Row}(conn, SELECT_ROW, (long*)null, (String*)null)!!;
		assert(absent.id == 0 && absent.name.len == 0, "NULL parameters should give the zero values, got %d", absent.id);

		// Declared types make the gapped numbering legal: $2 is never used,
		// and still has to be passed.
		Row third = sql::query_row{Row}(conn, SELECT_THIRD, (long)1, (int)2, (long)42)!!;
		assert(third.id == 42, "The third parameter should be 42, was %d", third.id);

		// Prepared once on this connection, however many times it ran.
		Total statements = sql::query_row{Total}(conn,
			`SELECT count(*) AS total FROM pg_prepared_statements WHERE name = 'sql_c3_select_row'`)!!;
		assert(statements.total == 1, "The statement should be prepared once on the connection, found %d", statements.total);

		// A command the server refuses to prepare goes by the generic path, then
		// and every time after, without trying to prepare it again.
		for (int round = 0; round < 2; round++)
		{
			if (catch err = conn.query(BROKEN))
			{
				assert(err == sql::COMMAND_FAILED, "Expected COMMAND_FAILED, got %s", err);
				assert(conn.last_sqlstate() == "42601", "A syntax error is 42601, and was '%s'", conn.last_sqlstate());
			}
			else
			{
				assert(false, "A command with a syntax error should fail");
			}
		}
		Total refused = sql::query_row{Total}(conn,
			`SELECT count(*) AS total FROM pg_prepared_statements WHERE name = 'sql_c3_broken'`)!!;
		assert(refused.total == 0, "A command the server refuses to prepare should not be prepared, found %d", refused.total);
	};
}
