// Tests of making a PostgreSQL connection with a deadline, and with session
// settings given when the program starts.
module pgconnecttest @feat(!NO_PQ);

import std::os::env;
import std::time;
import sql;
import sql_pq;
import pq;
import testconfig;

// How long a test lets a connect take at the very most.
const long OUTER_BOUND_MS = 3000;

fn String connection_string()
{
	return testconfig::connection_string("SQL_C3_TEST_PG", "postgres://postgres@localhost/postgres");
}

fn void default_settings()
{
	sql_pq::ConnectSettings* settings = sql_pq::connect_settings();
	settings.connect_timeout = sql_pq::DEFAULT_CONNECT_TIMEOUT;
	settings.statement_timeout_ms = 0;
	settings.idle_in_transaction_timeout_ms = 0;
	settings.timezone = "";
}

// The text of the first column of the first row, or "" when there is none.
// The text belongs to the result, so it is copied out of it before the result
// is freed.
fn String first_value(PGconn conn, String command)
{
	PGresult res = pq::exec(conn, command.zstr_tcopy());
	defer pq::clear(res);
	if (pq::result_status(res) != pq::ExecStatusType.TUPLES_OK || pq::ntuples(res) < 1) return "";
	return pq::getvalue(res, 0, 0).str_view().tcopy();
}

fn void test_connect_with_a_deadline() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		default_settings();

		// An address that never answers (TEST-NET-1, where packets are
		// dropped), given 300 ms: the blocking connect would wait for the
		// server's own timeout, which may be a minute.
		sql_pq::connect_settings().connect_timeout = 300 * time::MS;
		Clock started = time::clock::now();

		if (catch err = sql_pq::open_pg_connection("postgres://postgres@192.0.2.1:5432/postgres"))
		{
			long elapsed = started.to_now().to_ms();
			// A network may refuse to route the address at once: that is a
			// failure too, and a fast one.
			assert(err == sql_pq::CONNECT_TIMED_OUT || err == sql::CONNECTION_FAILURE,
				"Expected CONNECT_TIMED_OUT or CONNECTION_FAILURE, got %s", err);
			assert(elapsed < OUTER_BOUND_MS, "The connect to an address that never answers took %d ms", elapsed);
			assert(sql_pq::last_connect_error().len > 0, "The reason of the failure should be kept for the log");
		}
		else
		{
			assert(false, "192.0.2.1 never answers: the connect should have been given up");
		}
		long elapsed = started.to_now().to_ms();
		assert(elapsed >= 250, "The connect was given up before its deadline: %d ms", elapsed);
	};
}

fn void test_connect_refused_at_once() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		default_settings();

		// Nothing listens on port 1: the server refuses, and the connect
		// fails right away instead of waiting for the deadline.
		Clock started = time::clock::now();
		if (catch err = sql_pq::open_pg_connection("postgres://postgres@127.0.0.1:1/postgres"))
		{
			assert(err == sql::CONNECTION_FAILURE, "Expected CONNECTION_FAILURE, got %s", err);
			long elapsed = started.to_now().to_ms();
			assert(elapsed < OUTER_BOUND_MS, "A refused connect took %d ms", elapsed);
			assert(sql_pq::last_connect_error().len > 0, "The message of the server should be kept: '%s'", sql_pq::last_connect_error());
		}
		else
		{
			assert(false, "Nothing listens on port 1, so the connect should have been refused");
		}
	};
}

fn void test_connect_works() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		default_settings();

		PGconn? made = sql_pq::open_pg_connection(connection_string());
		if (catch err = made)
		{
			assert(false, "The connect failed: %s (%s)", err, sql_pq::last_connect_error());
		}
		PGconn conn = made;
		defer pq::finish(conn);

		assert(first_value(conn, "SELECT 1") == "1", "The connection should run a statement");
		assert(sql_pq::last_connect_error().len == 0, "After a connect that worked there is no failure to tell: '%s'", sql_pq::last_connect_error());

		// With the settings left at their defaults, the server keeps its own.
		assert(first_value(conn, "SHOW statement_timeout") == "0", "statement_timeout should be the server's default, and is '%s'", first_value(conn, "SHOW statement_timeout"));
	};
}

fn void test_settings_by_uri() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		default_settings();
		defer default_settings();

		sql_pq::ConnectSettings* settings = sql_pq::connect_settings();
		settings.statement_timeout_ms = 1234;
		settings.idle_in_transaction_timeout_ms = 5678;
		settings.timezone = "UTC";

		// A URI, as a program gets it from its configuration.
		PGconn? made = sql_pq::open_pg_connection(connection_string());
		if (catch err = made)
		{
			assert(false, "The connect failed: %s (%s)", err, sql_pq::last_connect_error());
		}
		PGconn conn = made;
		defer pq::finish(conn);

		assert(first_value(conn, "SHOW statement_timeout") == "1234ms", "statement_timeout should be 1234ms, and is '%s'", first_value(conn, "SHOW statement_timeout"));
		assert(first_value(conn, "SHOW idle_in_transaction_session_timeout") == "5678ms",
			"idle_in_transaction_session_timeout should be 5678ms, and is '%s'", first_value(conn, "SHOW idle_in_transaction_session_timeout"));
		assert(first_value(conn, "SHOW TimeZone") == "UTC", "TimeZone should be UTC, and is '%s'", first_value(conn, "SHOW TimeZone"));

		// The settings hold for the statements, and not only for SHOW: one
		// that runs longer than the timeout is cancelled by the server.
		PGresult res = pq::exec(conn, "SELECT pg_sleep(3)");
		defer pq::clear(res);
		assert(pq::result_status(res) == pq::ExecStatusType.FATAL_ERROR, "A statement longer than statement_timeout should be cancelled");
	};
}

fn void test_settings_by_keywords() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		// The keyword/value form is checked on the default database only.
		if (@ok(env::tget_var("SQL_C3_TEST_PG"))) return;
		default_settings();
		defer default_settings();

		sql_pq::connect_settings().statement_timeout_ms = 4321;
		sql_pq::connect_settings().timezone = "UTC";

		// A keyword/value list: it goes in libpq's dbname parameter, expanded.
		PGconn? made = sql_pq::open_pg_connection("host=localhost dbname=postgres user=postgres");
		if (catch err = made)
		{
			assert(false, "The connect failed: %s (%s)", err, sql_pq::last_connect_error());
		}
		PGconn conn = made;
		defer pq::finish(conn);

		assert(first_value(conn, "SHOW statement_timeout") == "4321ms", "statement_timeout should be 4321ms, and is '%s'", first_value(conn, "SHOW statement_timeout"));
		assert(first_value(conn, "SHOW TimeZone") == "UTC", "TimeZone should be UTC, and is '%s'", first_value(conn, "SHOW TimeZone"));
		assert(first_value(conn, "SELECT current_database()") == "postgres", "The keyword/value form should reach the database postgres");
	};
}
