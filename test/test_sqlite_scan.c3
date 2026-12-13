// Tests of scanning values out of a SQLite result.
module sqlite_test_scan @feat(!NO_SQLITE);

import std::io;
import sql;
import testconfig;

fn String connection_string()
{
	return testconfig::connection_string("SQL_C3_TEST_SQLITE", "sql_c3_test.sqlite");
}

fn void test_sqlite_scan_int() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("sqlite", connection_string())!!;
		defer conn.close();

		Result res = conn.query(`SELECT 1 as an_int`)!!;
		defer res.close();

		int value;
		assert(res.next(), "Expected at least one row, got none");
		res.scan(value)!!;
		assert(value == 1, "value should be 1, was %d", value);
		assert(!res.next(), "Expected no more rows");
	};
}

fn void test_sqlite_scan_through_pointer() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("sqlite", connection_string())!!;
		defer conn.close();

		Result res = conn.query(`SELECT 1 as an_int`)!!;
		defer res.close();

		// The destination may also be given as an explicit pointer.
		int value;
		assert(res.next(), "Expected at least one row, got none");
		res.scan(&value)!!;
		assert(value == 1, "value should be 1, was %d", value);
	};
}

fn void test_sqlite_scan_null_into_value() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("sqlite", connection_string())!!;
		defer conn.close();

		// A destination that is not a pointer receives the zero value of its type.
		Result res = conn.query(`SELECT NULL as an_int`)!!;
		defer res.close();

		int value = 99;
		assert(res.next(), "Expected at least one row, got none");
		res.scan(value)!!;
		assert(value == 0, "value should be 0, was %d", value);
	};
}

fn void test_sqlite_scan_null_into_pointer() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("sqlite", connection_string())!!;
		defer conn.close();

		Result res = conn.query(`SELECT NULL as an_int`)!!;
		defer res.close();

		// A NULL column leaves a pointer destination null, although it pointed
		// at a value before.
		int placeholder = 0;
		int* value = &placeholder;
		assert(res.next(), "Expected at least one row, got none");
		res.scan(value)!!;
		assert(value == null, "A NULL column should leave the pointer null");

		// And a value column allocates it.
		Result values = conn.query(`SELECT 1 as an_int`)!!;
		assert(values.next(), "Expected at least one row, got none");
		values.scan(value)!!;
		assert(value != null, "A value column should allocate the pointer");
		assert(*value == 1, "The allocated value should be 1");
		values.close();
		mem::free(value);
	};
}

fn void test_sqlite_scan_types() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("sqlite", connection_string())!!;
		defer conn.close();

		// SQLite has no column types of its own: a char is scanned as a
		// number, so its text has to be one.
		Result res = conn.query(`SELECT 1 AS a_short, 2 AS a_int, 3 AS a_long, 4.5 AS a_double, 6.5 AS a_float, 1 AS a_bool, 65 AS a_char`)!!;
		defer res.close();

		short a_short;
		int a_int;
		long a_long;
		double a_double;
		float a_float;
		bool a_bool;
		char a_char;
		assert(res.next(), "Expected at least one row, got none");
		res.scan(a_short, a_int, a_long, a_double, a_float, a_bool, a_char)!!;

		assert(a_short == 1, "a_short should be 1, was %d", a_short);
		assert(a_int == 2, "a_int should be 2, was %d", a_int);
		assert(a_long == 3, "a_long should be 3, was %d", a_long);
		assert(a_double == 4.5, "a_double should be 4.5, was %f", a_double);
		assert(a_float == 6.5f, "a_float should be 6.5, was %f", a_float);
		assert(a_bool, "a_bool should be true");
		assert(a_char == 'A', "a_char should be 'A', was %d", a_char);
	};
}

// Scanned into by `@scan_struct`, by the name of each column.
struct AccessKey
{
	String group @SqlName("grp");
	String key @SqlOmit;
	String ts @SqlName("updated_at");
	String name;
	String type;
}

fn void test_sqlite_scan_struct() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("sqlite", connection_string())!!;
		defer conn.close();

		// The columns come in another order than the fields.
		Result res = conn.query(`SELECT 'person' as type, 'now' as updated_at, 'John' as name, 'vt' as grp, '1234' as key`)!!;
		defer res.close();
		assert(res.next(), "Expected at least one row, got none");

		AccessKey ak;
		res.@scan_struct(ak)!!;

		assert(ak.group == "vt", "ak.group should be 'vt', was '%s'", ak.group);
		assert(ak.key == "", "ak.key should be omitted, was '%s'", ak.key);
		assert(ak.ts == "now", "ak.ts should be 'now', was '%s'", ak.ts);
		assert(ak.name == "John", "ak.name should be 'John', was '%s'", ak.name);
		assert(ak.type == "person", "ak.type should be 'person', was '%s'", ak.type);

		sql::@free_scanned(ak);
	};
}

fn void test_sqlite_scan_struct_missing_column() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("sqlite", connection_string())!!;
		defer conn.close();

		// Only one of the columns is in the result: the other fields are left as they are.
		Result res = conn.query(`SELECT 'vt' as grp`)!!;
		defer res.close();
		assert(res.next(), "Expected at least one row, got none");

		AccessKey ak;
		res.@scan_struct(ak)!!;

		assert(ak.group == "vt", "ak.group should be 'vt', was '%s'", ak.group);
		assert(ak.ts.len == 0, "ak.ts has no column, so it should be empty, was '%s'", ak.ts);
		assert(ak.name.len == 0, "ak.name has no column, so it should be empty, was '%s'", ak.name);

		sql::@free_scanned(ak);
	};
}

fn void test_sqlite_scan_too_many_destinations() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("sqlite", connection_string())!!;
		defer conn.close();

		Result res = conn.query(`SELECT 1 AS only_column`)!!;
		defer res.close();
		assert(res.next(), "Expected at least one row, got none");

		assert((res.column_name(0) ?? "") == "only_column", "The column should be named only_column, was '%s'", res.column_name(0) ?? "");
		assert(res.column_index("only_column")!! == 0, "only_column should be column 0");
		assert(!@ok(res.column_index("missing")), "A missing column should answer NOT_FOUND");

		// Scanning a column that the result does not have is refused.
		int value;
		int* beyond = null;
		if (catch err = res.scan(value, beyond))
		{
			assert(err == sql::ILLEGAL_COLUMN_ACCESS, "Expected ILLEGAL_COLUMN_ACCESS, got %s", err);
			return;
		}
		assert(false, "Scanning a column beyond the last one should have failed");
	};
}
