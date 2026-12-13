// Tests of the parity laws on the PostgreSQL path: a column asked for by the
// rules of PQfnumber, a connection revived within the deadline, the session
// settings that travel in the startup message, the honest answers about
// empty results, and the command tag that exec reads.
module pqparitytest @feat(!NO_PQ);

import std::time;
import std::collections::list;
import sql;
import sql_pq;
import pq;
import testconfig;

fn String connection_string()
{
	return testconfig::connection_string("SQL_C3_TEST_PG", "postgres://postgres@localhost/postgres");
}

// A statement registered for the revive test: prepared once on a session,
// gone when the session is re-established, prepared again by the next run.
const String GREET = `SELECT 'hi' AS greeting`;

// The statement is registered by the address of its text, so it is a
// literal, registered before any connection, at the start of the program.
fn void register_parity_statements() @init
{
	sql_pq::register_prepared("sql_c3_parity_greet", GREET)!!;
}

const String PREPARED_COUNT = `SELECT count(*) AS total FROM pg_prepared_statements WHERE name = 'sql_c3_parity_greet'`;

struct Prepared
{
	long total;
}

struct Num
{
	long x;
}

struct Setting
{
	String name;
	long ms;
}

// ---------------------------------------------------------------------------
// Law: PQfnumber column-name semantics — unquoted case-insensitive, quoted
// exact, leftmost wins
// ---------------------------------------------------------------------------

fn void test_column_index_by_the_pqfnumber_rules() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();

		// A quoted alias keeps its case, an unquoted one is folded by the
		// server: the columns are Alpha, beta, Beta — the same word twice, in
		// two cases, at positions 1 and 2.
		Result res = conn.query(`SELECT 1 AS "Alpha", 2 AS beta, 3 AS "Beta"`)!!;
		defer res.close();

		assert(res.column_index("alpha")!! == 0, "An unquoted name matches ignoring the case, and was %d", res.column_index("alpha")!!);
		assert(res.column_index("ALPHA")!! == 0, "An unquoted name matches ignoring the case");
		assert(res.column_index("Alpha")!! == 0, "An unquoted name matches ignoring the case");

		assert(res.column_index("beta")!! == 1, "The leftmost of the case-insensitive matches wins, and was %d", res.column_index("beta")!!);
		assert(res.column_index("BETA")!! == 1, "The leftmost of the case-insensitive matches wins");

		assert(res.column_index("\"Alpha\"")!! == 0, "A quoted name is compared exactly, and was %d", res.column_index("\"Alpha\"")!!);
		assert(!@ok(res.column_index("\"ALPHA\"")), "A quoted name is compared exactly: ALPHA is not Alpha");
		assert(res.column_index("\"beta\"")!! == 1, "A quoted name takes the one it names, not the leftmost case-folded match, and was %d", res.column_index("\"beta\"")!!);
		assert(res.column_index("\"Beta\"")!! == 2, "A quoted name takes the one it names, and was %d", res.column_index("\"Beta\"")!!);

		assert(!@ok(res.column_index("missing")), "A name of no column is NOT_FOUND");
		assert(!@ok(res.column_index("")), "An empty name is NOT_FOUND");
		assert(!@ok(res.column_index("\"\"")), "A name that is only its quotes is NOT_FOUND");
	};
}

// ---------------------------------------------------------------------------
// Law: bounded proactive revive — PQresetStart / PQresetPoll against the
// deadline, never the blocking PQreset
// ---------------------------------------------------------------------------

fn void test_revive_reestablishes_the_session() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		// The revive is a door of the concrete connection: this test holds
		// one directly, the way the pool of a caller would.
		sql_pq::PostgresConnection c = {};
		c.conn = sql_pq::open_pg_connection(connection_string())!!;
		c.reset_session();

		// The statement is prepared on this session, under its name.
		PGresult first = c.bind_parameters_and_exec(GREET)!!;
		pq::clear(first);

		sql::Connection conn = &c;
		Prepared on_session = sql::query_row{Prepared}(conn, PREPARED_COUNT)!!;
		assert(on_session.total == 1, "The statement should be prepared on the session, found %d", on_session.total);

		// The revive re-establishes the connection within the deadline: what
		// comes back is a new session, which holds nothing of the old one.
		c.revive()!!;
		Prepared after = sql::query_row{Prepared}(conn, PREPARED_COUNT)!!;
		assert(after.total == 0, "A revived session should hold no prepared statement, found %d", after.total);

		// And the statement runs again on the new session, prepared again
		// under the same name, without anyone asking.
		PGresult again = c.bind_parameters_and_exec(GREET)!!;
		pq::clear(again);
		Prepared reprepared = sql::query_row{Prepared}(conn, PREPARED_COUNT)!!;
		assert(reprepared.total == 1, "The statement should be prepared again after the revive, found %d", reprepared.total);

		pq::finish(c.conn);
	};
}

fn void test_revive_at_the_deadline_of_the_caller() @test
{
	// The bare door, on the libpq connection: re-established within the
	// deadline given, driven by poll, never parked in the blocking reset.
	PGconn conn = sql_pq::open_pg_connection(connection_string())!!;
	sql_pq::revive_pg_connection(conn, 15 * time::SEC)!!;
	assert(pq::status(conn) == pq::ConnStatusType.OK, "A revived connection should be OK");
	pq::finish(conn);
}

// ---------------------------------------------------------------------------
// Law: statement_timeout / idle_in_transaction_session_timeout as
// configuration, installed via libpq options at connect
// ---------------------------------------------------------------------------

fn void test_session_settings_travel_in_the_startup_message() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		// The settings are made once, before the connection is opened, and
		// restored after the test: they are read on every connect.
		sql_pq::ConnectSettings* current = sql_pq::connect_settings();
		sql_pq::ConnectSettings saved = *current;
		current.statement_timeout_ms = 15000;
		current.idle_in_transaction_timeout_ms = 30000;
		current.timezone = "UTC";
		defer *sql_pq::connect_settings() = saved;

		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();

		// The settings hold from the first statement of the connection, for
		// they travelled in its startup message: the server holds them, as
		// pg_settings says. In the order of their names.
		Result res = conn.query(`SELECT name, setting::bigint AS ms FROM pg_settings
			WHERE name IN ('idle_in_transaction_session_timeout', 'statement_timeout')
			ORDER BY name`)!!;
		defer res.close();

		assert(res.next(), "Expected the first setting");
		Setting first;
		res.scan(first.name, first.ms)!!;
		assert(first.name == "idle_in_transaction_session_timeout", "Expected the idle timeout first, and was '%s'", first.name);
		assert(first.ms == 30000, "The idle timeout should be 30000 ms, and was %d", first.ms);
		mem::free(first.name.ptr);

		assert(res.next(), "Expected the second setting");
		Setting second;
		res.scan(second.name, second.ms)!!;
		assert(second.name == "statement_timeout", "Expected the statement timeout second, and was '%s'", second.name);
		assert(second.ms == 15000, "The statement timeout should be 15000 ms, and was %d", second.ms);
		mem::free(second.name.ptr);

		// The zone of the session, from the startup message as well.
		Result zone = conn.query(`SELECT current_setting('TimeZone') AS zone`)!!;
		defer zone.close();
		assert(zone.next(), "Expected the zone of the session");
		String name;
		zone.scan(name)!!;
		assert(name == "UTC", "The session should be in UTC, and was in '%s'", name);
		mem::free(name.ptr);
	};
}

// ---------------------------------------------------------------------------
// Law: honest zero-row / zero-column answers
// ---------------------------------------------------------------------------

fn void test_zero_rows_answer_honestly() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();

		conn.exec(`CREATE TEMPORARY TABLE sql_c3_zero (x int)`)!!;

		Result res = conn.query(`SELECT x FROM sql_c3_zero`)!!;
		assert(!res.next(), "An empty answer says so at once");
		assert(res.num_columns() == 1, "The column is there, whatever the rows say");
		assert((res.column_name(0) ?? "") == "x", "The column is named as the query named it");
		assert((res.answer_size()!!).rows == 0, "The answer size says zero rows, and said %d", (res.answer_size()!!).rows);

		// A read on an empty result refuses: it does not read, and does not
		// answer a value made up for the missing row.
		int x;
		if (catch err = res.scan_field(0, any_make(&x, int::typeid)))
		{
			assert(err == sql::ILLEGAL_COLUMN_ACCESS, "Expected ILLEGAL_COLUMN_ACCESS, got %s", err);
		}
		else
		{
			assert(false, "A scan on an empty result should refuse");
		}

		// The postgres driver answers nothing at the end of the loop: its
		// answer is whole in the client.
		res.finished()!!;
		res.close();

		// One row asked of an empty answer: NOT_FOUND, and not a made-up row.
		if (catch err = sql::query_row{Num}(conn, `SELECT x FROM sql_c3_zero`))
		{
			assert(err == NOT_FOUND, "Expected NOT_FOUND, got %s", err);
		}
		else
		{
			assert(false, "query_row of an empty answer should answer NOT_FOUND");
		}

		// The whole answer, asked of an empty answer: an empty block, which
		// owns its arena and nothing else.
		sql::Rows{Num}? made = sql::collect_rows{Num}(conn, `SELECT x FROM sql_c3_zero`);
		if (catch err = made)
		{
			assert(false, "collect_rows of an empty answer should answer an empty block, and failed: %s", err);
		}
		sql::Rows{Num} block = made;
		assert(block.len() == 0, "An empty answer collects no row, and collected %d", block.len());
		block.free();
	};
}

// ---------------------------------------------------------------------------
// The command tag: what exec reads, the count of the rows the tag wrote
// ---------------------------------------------------------------------------

fn void test_exec_reports_the_command_tag() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();

		// A command whose tag carries no count answers zero.
		sz created = conn.exec(`CREATE TEMPORARY TABLE sql_c3_tag (x int)`)!!;
		assert(created == 0, "exec of a CREATE should report none affected, and reported %d", created);

		// A write without RETURNING: the tag of the answer says what it
		// wrote, and exec reads the tag.
		sz written = conn.exec(`INSERT INTO sql_c3_tag VALUES (1), (2), (3)`)!!;
		assert(written == 3, "The tag of the INSERT should say 3, and said %d", written);

		// A write with RETURNING is a write all the same: its tag carries the
		// rows it wrote, and exec answers the tag, not the rows of the
		// answer.
		sz returned = conn.exec(`INSERT INTO sql_c3_tag VALUES (4) RETURNING x`)!!;
		assert(returned == 1, "The tag of the INSERT with RETURNING should say 1, and said %d", returned);

		// An UPDATE with RETURNING that matched no row wrote none.
		sz updated = conn.exec(`UPDATE sql_c3_tag SET x = 99 WHERE x = -1 RETURNING x`)!!;
		assert(updated == 0, "The tag of the UPDATE that wrote none should say 0, and said %d", updated);

		// A DELETE with RETURNING counts the rows it removed, not the rows it
		// handed back: two here.
		sz removed = conn.exec(`DELETE FROM sql_c3_tag WHERE x IN (1, 2) RETURNING x`)!!;
		assert(removed == 2, "The tag of the DELETE with RETURNING should say 2, and said %d", removed);

		// A read through exec answers zero: its tag does not name a write,
		// and the rows are `query`'s to read.
		sz selected = conn.exec(`SELECT x FROM sql_c3_tag`)!!;
		assert(selected == 0, "exec of a SELECT should report none affected, and reported %d", selected);

		// The read path counts the rows of the RETURNING answer.
		Result res = conn.query(`INSERT INTO sql_c3_tag VALUES (5) RETURNING x`)!!;
		defer res.close();
		assert(res.next() && (res.answer_size()!!).rows == 1, "The RETURNING answer should hold one row");
		Num value;
		res.scan(value.x)!!;
		assert(value.x == 5, "The returned x should be 5, and was %d", value.x);
	};
}
