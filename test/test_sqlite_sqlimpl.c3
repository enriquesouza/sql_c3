// Tests of the SQLite driver.
//
// Set SQL_C3_TEST_SQLITE to use another database than the default one. The
// tests create and drop a table named sql_c3_test there.
module sqlite_test @feat(!NO_SQLITE);

import std::io;
import sql;
import testconfig;

fn String connection_string()
{
	return testconfig::connection_string("SQL_C3_TEST_SQLITE", "sql_c3_test.sqlite");
}

fn void test_sqlite_success() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("sqlite", connection_string())!!;
		defer conn.close();

		conn.ping()!!;
	};
}

fn void test_sqlite_query() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("sqlite", connection_string())!!;
		defer conn.close();

		String cmd = `SELECT 1 as an_int, 'hello' as a_string, TRUE as a_bool, null as a_null
			UNION ALL
			SELECT 2 as an_int, 'world' as a_string, FALSE as a_bool, null as a_null`;
		Result res = conn.query(cmd)!!;
		defer res.close();

		sz count = 0;
		while (res.next())
		{
			count++;
			int a_num;
			String a_string;
			bool a_bool;
			int* a_null;
			res.scan(a_num, a_string, a_bool, a_null)!!;
			if (count == 1)
			{
				assert(a_num == 1, "a_num should be 1");
				assert(a_string == "hello", "a_string should be 'hello', was '%s'", a_string);
				assert(a_bool, "a_bool should be true");
			}
			if (count == 2)
			{
				assert(a_num == 2, "a_num should be 2");
				assert(a_string == "world", "a_string should be 'world', was '%s'", a_string);
				assert(!a_bool, "a_bool should be false");
			}
			assert(a_null == null, "a_null should be null");

			// Scanned strings are copies on the heap: the test owns them.
			mem::free(a_string.ptr);
		}

		assert(count == 2, "Should have fetched two rows, got %d", count);
	};
}

fn void test_sqlite_fail() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		// No such directory: SQLite cannot create the database file.
		String connection_string = "no_such_directory/sql_c3_test.sqlite";

		if (catch err = sql::open("sqlite", connection_string))
		{
			assert(err == sql::CONNECTION_FAILURE, "Expected CONNECTION_FAILURE, got %s", err);
			return;
		}

		assert(false, "Opening a database in a directory that does not exist should have failed");
	};
}

fn void test_sqlite_exec() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("sqlite", connection_string())!!;
		defer conn.close();

		// Without parameters, a command may hold several statements.
		sz affected_rows = conn.exec(`DROP TABLE IF EXISTS sql_c3_test; CREATE TABLE sql_c3_test (x INT)`)!!;
		assert(affected_rows == 0, "Creating a table should not affect any rows");

		affected_rows = conn.exec(`INSERT INTO sql_c3_test VALUES (1), (2)`)!!;
		assert(affected_rows == 2, "The INSERT should affect 2 rows, but did %d", affected_rows);

		// With parameters, the command goes through a prepared statement.
		affected_rows = conn.exec(`INSERT INTO sql_c3_test VALUES (?)`, 3)!!;
		assert(affected_rows == 1, "The INSERT with a parameter should affect 1 row, but did %d", affected_rows);

		// A command that returns rows reports no affected rows.
		affected_rows = conn.exec(`SELECT * FROM sql_c3_test`)!!;
		assert(affected_rows == 0, "A command that returns rows should affect none, but did %d", affected_rows);

		// Leave the database as it was.
		conn.exec(`DROP TABLE IF EXISTS sql_c3_test`)!!;
	};
}

fn void test_sqlite_malformed_query() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("sqlite", connection_string())!!;
		defer conn.close();

		String cmd = `SELECT * FR OM what?`;
		if (catch err = conn.query(cmd))
		{
			assert(err == sql::COMMAND_FAILED, "Expected COMMAND_FAILED, got %s", err);
			assert(conn.last_error().contains("syntax error"), "Expected a syntax error, got '%s'", conn.last_error());
			return;
		}

		assert(false, "The query should have failed");
	};
}

fn void test_sqlite_parameterized_query() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("sqlite", connection_string())!!;
		defer conn.close();

		// SQLite accepts ?, ?NNN, :VVV, @VVV and $VVV as a parameter.
		String expect = "abcd";
		String expect2 = "efgh";
		String cmd = `SELECT $1 as a_param, $2 as b_param`;
		Result res = conn.query(cmd, expect, expect2)!!;
		defer res.close();
		assert(res.next(), "Expected at least one row, got none");

		String a_param;
		String b_param;
		res.scan(a_param, b_param)!!;

		assert(a_param == expect, "a_param should be '%s', was '%s'", expect, a_param);
		assert(b_param == expect2, "b_param should be '%s', was '%s'", expect2, b_param);

		mem::free(a_param.ptr);
		mem::free(b_param.ptr);
	};
}

fn void test_sqlite_bind_null_parameter() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("sqlite", connection_string())!!;
		defer conn.close();

		// A null pointer is bound as SQL NULL.
		Result res = conn.query(`SELECT ? IS NULL AS is_null`, (int*)null)!!;
		defer res.close();
		assert(res.next(), "Expected at least one row, got none");

		bool is_null;
		res.scan(is_null)!!;
		assert(is_null, "A null pointer should be bound as SQL NULL");
	};
}

fn void test_sqlite_transaction_success() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("sqlite", connection_string())!!;
		defer conn.close();

		String cmd = `DROP TABLE IF EXISTS sql_c3_test`;
		conn.exec(cmd)!!;

		conn.tx_begin()!!;
		// Leave the transaction, however the test ends.
		defer
		{
			if (conn.tx_in_progress()) (void)conn.tx_rollback();
		}

		assert(conn.tx_in_progress(), "The transaction should be in progress");

		cmd = `CREATE TABLE sql_c3_test (x INT)`;
		sz affected_rows = conn.exec(cmd)!!;

		cmd = `INSERT INTO sql_c3_test VALUES (1)`;
		affected_rows = conn.exec(cmd)!!;
		assert(affected_rows == 1, "The INSERT should affect 1 row, but did %d", affected_rows);

		conn.tx_commit()!!;
		assert(!conn.tx_in_progress(), "The transaction should not be in progress anymore");

		// The transaction was committed, so the row has to exist.
		cmd = `SELECT * FROM sql_c3_test`;
		Result res = conn.query(cmd)!!;
		assert(res.next(), "Expected at least one row, got none");

		int x;
		res.scan(x)!!;
		res.close();
		assert(x == 1, "x should be 1");

		// Leave the database as it was.
		cmd = `DROP TABLE IF EXISTS sql_c3_test`;
		conn.exec(cmd)!!;
	};
}

fn void test_sqlite_transaction_rollback() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("sqlite", connection_string())!!;
		defer conn.close();

		// The table is created outside of the transaction, so that its
		// disappearance on rollback says nothing about the row.
		String cmd = `DROP TABLE IF EXISTS sql_c3_test`;
		conn.exec(cmd)!!;

		cmd = `CREATE TABLE sql_c3_test (x INT)`;
		sz affected_rows = conn.exec(cmd)!!;

		conn.tx_begin()!!;
		defer
		{
			if (conn.tx_in_progress()) (void)conn.tx_rollback();
		}

		assert(conn.tx_in_progress(), "The transaction should be in progress");

		cmd = `INSERT INTO sql_c3_test VALUES (1)`;
		affected_rows = conn.exec(cmd)!!;
		assert(affected_rows == 1, "The INSERT should affect 1 row, but did %d", affected_rows);

		conn.tx_rollback()!!;
		assert(!conn.tx_in_progress(), "The transaction should not be in progress anymore");

		// The row was rolled back: it has to be gone.
		cmd = `SELECT * FROM sql_c3_test`;
		Result res = conn.query(cmd)!!;
		assert(!res.next(), "Expected no rows, got one");
		res.close();

		// Leave the database as it was.
		cmd = `DROP TABLE IF EXISTS sql_c3_test`;
		conn.exec(cmd)!!;
	};
}

fn void test_sqlite_double_transaction() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("sqlite", connection_string())!!;
		defer conn.close();

		conn.tx_begin()!!;
		defer
		{
			if (conn.tx_in_progress()) (void)conn.tx_rollback();
		}

		if (catch err = conn.tx_begin())
		{
			assert(err == sql::TX_ALREADY_IN_PROGRESS, "Expected TX_ALREADY_IN_PROGRESS, got %s", err);
		}
		else
		{
			assert(false, "Beginning a second transaction should have failed");
		}
	};
}
