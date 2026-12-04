// Tests of the `sqlite3` binding itself.
module sqlite_tests @feat(!NO_SQLITE);

import std::io;
import sqlite3;
import testconfig;

fn void test_sqlite_open() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		SqliteHandle handle;
		sqlite3::SqliteResult ret = sqlite3::open(testconfig::connection_string("SQL_C3_TEST_SQLITE", "sql_c3_test.sqlite").zstr_tcopy(), &handle);
		assert(ret == sqlite3::SqliteResult.OK, "error on open(): %s", status_string(ret));

		ret = sqlite3::close(handle);
		assert(ret == sqlite3::SqliteResult.OK, "error on close(): %s", status_string(ret));
	};
}

// Called by sqlite3_exec for every row of the query below.
fn sqlite3::SqliteResult check_row(void* context, CInt num_columns, ZString* result, ZString* col_names)
{
	assert(num_columns == 2, "incorrect number of columns returned: %d", num_columns);
	assert(col_names[0].str_view() == "world", "unexpected name of col[0]: '%s'", col_names[0]);
	assert(col_names[1].str_view() == "a_num", "unexpected name of col[1]: '%s'", col_names[1]);

	assert(result[0].str_view() == "hello", "unexpected result[0]: '%s'", result[0]);
	assert(result[1].str_view() == "1", "unexpected result[1]: '%s'", result[1]);

	return sqlite3::SqliteResult.OK;
}

fn void test_sqlite_simple_query() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		SqliteHandle handle;
		sqlite3::SqliteResult ret = sqlite3::open(testconfig::connection_string("SQL_C3_TEST_SQLITE", "sql_c3_test.sqlite").zstr_tcopy(), &handle);
		assert(ret == sqlite3::SqliteResult.OK, "error on open(): %s", status_string(ret));

		ret = sqlite3::exec(handle, "SELECT 'hello' as world, 1 as a_num", &check_row, null, null);
		assert(ret == sqlite3::SqliteResult.OK, "error on exec(): %s", status_string(ret));

		ret = sqlite3::close(handle);
		assert(ret == sqlite3::SqliteResult.OK, "error on close(): %s", status_string(ret));
	};
}

fn void test_sqlite_prepare() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		SqliteHandle handle;
		sqlite3::SqliteResult ret = sqlite3::open(testconfig::connection_string("SQL_C3_TEST_SQLITE", "sql_c3_test.sqlite").zstr_tcopy(), &handle);
		assert(ret == sqlite3::SqliteResult.OK, "error on open(): %s", status_string(ret));
		assert(handle != null, "handle was null");

		SqliteStmt stmt;
		ret = sqlite3::prepare_v2(handle, "SELECT 'hello' AS greeting;", -1, &stmt, null);

		assert(ret == sqlite3::SqliteResult.OK, "error on prepare_v2(): %s", status_string(ret));
		assert(stmt != null, "stmt was null");

		ret = sqlite3::step(stmt);
		assert(ret == sqlite3::SqliteResult.ROW, "error on step(): %s", status_string(ret));

		ZString val = sqlite3::column_text(stmt, 0);
		assert(val.str_view() == "hello", "value should be 'hello', was '%s'", val);

		ret = sqlite3::finalize(stmt);
		assert(ret == sqlite3::SqliteResult.OK, "error on finalize(): %s", status_string(ret));

		ret = sqlite3::close(handle);
		assert(ret == sqlite3::SqliteResult.OK, "error on close(): %s", status_string(ret));
	};
}
