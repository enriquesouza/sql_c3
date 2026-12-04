// Tests of the PostgreSQL driver, against a live server.
//
// Set SQL_C3_TEST_PG to use another database than the default one. These
// tests create and drop a table named sql_c3_test there.
module pg_test @feat(!NO_PQ);

import std::io;
import sql;
import testconfig;

fn String connection_string()
{
	return testconfig::connection_string("SQL_C3_TEST_PG", "postgres://postgres@localhost/postgres");
}

fn void test_pg_success() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		conn.ping()!!;
		conn.close();
	};
}

fn void test_pg_fail() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		// The .invalid top level domain is guaranteed to resolve to nothing.
		if (catch err = sql::open("postgres", "postgres://postgres@no_such_host.invalid/postgres"))
		{
			assert(err == sql::CONNECTION_FAILURE, "Expected CONNECTION_FAILURE, got %s", err);
			return;
		}
		assert(false, "Opening a connection to a host that does not exist should have failed");
	};
}

fn void test_pg_query() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();

		String cmd = `SELECT * FROM (VALUES
			(1, 'hello', true, null),
			(2, 'world', false, null))
		AS t(a_num, a_string, a_bool, a_null)`;
		Result res = conn.query(cmd)!!;
		defer res.close();

		sz count = 0;
		while (res.next())
		{
			count++;
			int a_num;
			String a_string;
			String a_bool;
			int* a_null;
			res.scan(a_num, a_string, a_bool, a_null)!!;
			if (count == 1)
			{
				assert(a_num == 1, "a_num should be 1");
				assert(a_string == "hello", "a_string should be 'hello'");
				assert(a_bool == "t", "a_bool should be 't'");
			}
			if (count == 2)
			{
				assert(a_num == 2, "a_num should be 2");
				assert(a_string == "world", "a_string should be 'world'");
				assert(a_bool == "f", "a_bool should be 'f'");
			}
			assert(a_null == null, "a_null should be null");

			// Scanned strings are copies on the heap: the test owns them.
			mem::free(a_string.ptr);
			mem::free(a_bool.ptr);
		}

		assert(count == 2, "The query should have returned 2 rows, got %d", count);
	};
}

fn void test_pg_malformed_query() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();

		String cmd = `SELECT * FR OM what?`;
		if (catch err = conn.query(cmd))
		{
			assert(err == sql::COMMAND_FAILED, "Expected COMMAND_FAILED, got %s", err);
			assert(conn.last_error().contains("syntax error"), "Expected a syntax error, got: %s", conn.last_error());
			return;
		}
		assert(false, "The query should have failed");
	};
}

fn void test_pg_exec() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();

		String cmd = `CREATE TEMPORARY TABLE sql_c3_test (col INT)`;
		if (catch err = conn.exec(cmd))
		{
			assert(false, "The command failed: %s", conn.last_error());
		}

		cmd = `INSERT INTO sql_c3_test VALUES (1), (2), (3)`;
		sz affected_rows = conn.exec(cmd)!!;
		assert(affected_rows == 3, "The command affected %d rows instead of 3", affected_rows);

		// A command that returns rows reports no affected rows.
		affected_rows = conn.exec(`SELECT * FROM sql_c3_test`)!!;
		assert(affected_rows == 0, "A command that returns rows should affect none, but reported %d", affected_rows);
	};
}

fn void test_pg_parameterized_query() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();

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

fn void test_pg_parameter_types() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();

		// The type of each parameter is inferred by the server, from how the
		// parameter is compared in the command. None is forced to be text.
		Result res = conn.query(`SELECT $1::int + 1 AS next, length($2) AS letters, $3::int IS NULL AS is_null`,
			(long)41, "abcd", (int*)null)!!;
		defer res.close();
		assert(res.next(), "Expected at least one row, got none");

		long next;
		int letters;
		bool is_null;
		res.scan(next, letters, is_null)!!;

		assert(next == 42, "41 + 1 should be 42, was %d", next);
		assert(letters == 4, "'abcd' has 4 letters, was %d", letters);
		assert(is_null, "A null pointer should be bound as SQL NULL");
	};
}

fn void test_pg_transaction_success() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();

		String cmd = `DROP TABLE IF EXISTS sql_c3_test`;
		if (catch err = conn.exec(cmd))
		{
			assert(false, "The command failed: %s", conn.last_error());
		}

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
		assert(affected_rows == 1, "The INSERT should have affected 1 row, but did %d", affected_rows);

		conn.tx_commit()!!;
		assert(!conn.tx_in_progress(), "The transaction should not be in progress anymore");

		// The table was committed, so the row has to exist.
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

fn void test_pg_transaction_rollback() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();

		// In PostgreSQL a DDL statement is part of the transaction. The table
		// is therefore created outside of it, or its disappearance on rollback
		// would prove nothing about the row.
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
		assert(affected_rows == 1, "The INSERT should have affected 1 row, but did %d", affected_rows);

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

fn void test_pg_double_transaction() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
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

fn void test_pg_last_error() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();

		// A fresh connection has no error.
		assert(conn.last_error().len == 0, "A fresh connection should have no error");

		// A failed command leaves its message on the connection. The text is a
		// copy, and stays readable after the failed result is gone.
		if (catch conn.query(`SELECT * FROM sql_c3_no_such_table`))
		{
			String message = conn.last_error();
			assert(message.contains("sql_c3_no_such_table"), "The message should name the missing table, but is: %s", message);
			return;
		}
		assert(false, "The query should have failed");
	};
}
