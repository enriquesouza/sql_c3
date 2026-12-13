// Tests of scanning values out of a result, with the PostgreSQL driver.
module scantest @feat(!NO_PQ);

import std::io;
import sql;
import testconfig;

fn String connection_string()
{
	return testconfig::connection_string("SQL_C3_TEST_PG", "postgres://postgres@localhost/postgres");
}

// A type with its own scanning: it decodes the text of the column.
struct MyScanner
{
	int int_value;
	bool valid;
}

fn void? MyScanner.decode(&self, String raw_value) @dynamic
{
	self.int_value = raw_value.to_int()!!;
	self.valid = true;
}

// This type is missing the decode() function.
struct MyUndecodableScanner
{
	int int_value;
	bool valid;
}

fn void test_scannable_decode() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();

		int expect = 2;
		String cmd = `SELECT $1 as a_param`;
		Result res = conn.query(cmd, expect)!!;
		defer res.close();
		assert(res.next(), "Expected at least one row, got none");

		MyScanner a_param;
		res.scan(a_param)!!;

		assert(a_param.int_value == expect, "a_param.int_value should be %d, was %d", expect, a_param.int_value);
		assert(a_param.valid, "decode should have been called");
	};
}

fn void test_scannable_decode_fail() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();

		int expect = 2;
		String cmd = `SELECT $1 as a_param`;
		Result res = conn.query(cmd, expect)!!;
		defer res.close();
		assert(res.next(), "Expected at least one row, got none");

		MyUndecodableScanner a_param;
		if (catch err = res.scan(a_param))
		{
			assert(err == sql::UNSUPPORTED_SCAN_TYPE, "Expected UNSUPPORTED_SCAN_TYPE, got %s", err);
			return;
		}
		assert(false, "A type without decode() should not be scannable");
	};
}

fn void test_scannable_decode_fail_with_null() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();

		String cmd = `SELECT NULL as a_param`;
		Result res = conn.query(cmd)!!;
		defer res.close();
		assert(res.next(), "Expected at least one row, got none");

		MyUndecodableScanner a_param;
		if (catch err = res.scan(a_param))
		{
			assert(err == sql::UNSUPPORTED_SCAN_TYPE, "Expected UNSUPPORTED_SCAN_TYPE, got %s", err);
			return;
		}
		assert(false, "A type without decode() should fail even with NULL values");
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

fn void test_scan_struct() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();

		String cmd = `SELECT 'vt' as grp, '1234' as key, 'now' as updated_at, 'John' as name, 'person' as type`;
		Result res = conn.query(cmd)!!;
		defer res.close();
		assert(res.next(), "Expected at least one row, got none");

		AccessKey ak;
		res.@scan_struct(ak)!!;

		assert(ak.group == "vt", "ak.group should be 'vt', was '%s'", ak.group);
		assert(ak.key == "", "ak.key should be omitted, was '%s'", ak.key);
		assert(ak.ts == "now", "ak.ts should be 'now', was '%s'", ak.ts);
		assert(ak.name == "John", "ak.name should be 'John', was '%s'", ak.name);
		assert(ak.type == "person", "ak.type should be 'person', was '%s'", ak.type);

		// The strings are copies on the heap: the test releases them.
		sql::@free_scanned(ak);
	};
}

fn void test_scan_struct_any_column_order() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();

		// The columns come in another order than the fields.
		String cmd = `SELECT 'person' as type, 'now' as updated_at, 'John' as name, 'vt' as grp`;
		Result res = conn.query(cmd)!!;
		defer res.close();
		assert(res.next(), "Expected at least one row, got none");

		AccessKey ak;
		res.@scan_struct(ak)!!;

		assert(ak.group == "vt", "ak.group should be 'vt', was '%s'", ak.group);
		assert(ak.ts == "now", "ak.ts should be 'now', was '%s'", ak.ts);
		assert(ak.name == "John", "ak.name should be 'John', was '%s'", ak.name);
		assert(ak.type == "person", "ak.type should be 'person', was '%s'", ak.type);

		sql::@free_scanned(ak);
	};
}

fn void test_scan_struct_missing_column() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();

		// Only one of the columns is in the result: the other fields are left as they are.
		String cmd = `SELECT 'vt' as grp`;
		Result res = conn.query(cmd)!!;
		defer res.close();
		assert(res.next(), "Expected at least one row, got none");

		AccessKey ak;
		res.@scan_struct(ak)!!;

		assert(ak.group == "vt", "ak.group should be 'vt', was '%s'", ak.group);
		assert(ak.ts.len == 0, "ak.ts has no column, so it should be empty, was '%s'", ak.ts);
		assert(ak.name.len == 0, "ak.name has no column, so it should be empty, was '%s'", ak.name);
		assert(ak.type.len == 0, "ak.type has no column, so it should be empty, was '%s'", ak.type);

		sql::@free_scanned(ak);
	};
}

fn void test_scan_types() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();

		// A char is scanned as a number, so its text has to be one.
		String cmd = `SELECT
			1::smallint AS a_short, 2::int AS a_int, 3::bigint AS a_long,
			4.5::float8 AS a_double, 6.5::float4 AS a_float,
			true AS a_bool, 65::int AS a_char, 7::int AS a_uint, 8::bigint AS a_ulong`;
		Result res = conn.query(cmd)!!;
		defer res.close();
		assert(res.next(), "Expected at least one row, got none");

		short a_short;
		int a_int;
		long a_long;
		double a_double;
		float a_float;
		bool a_bool;
		char a_char;
		uint a_uint;
		ulong a_ulong;
		res.scan(a_short, a_int, a_long, a_double, a_float, a_bool, a_char, a_uint, a_ulong)!!;

		assert(a_short == 1, "a_short should be 1, was %d", a_short);
		assert(a_int == 2, "a_int should be 2, was %d", a_int);
		assert(a_long == 3, "a_long should be 3, was %d", a_long);
		assert(a_double == 4.5, "a_double should be 4.5, was %f", a_double);
		assert(a_float == 6.5f, "a_float should be 6.5, was %f", a_float);
		assert(a_bool, "a_bool should be true");
		assert(a_char == 'A', "a_char should be 'A', was %d", a_char);
		assert(a_uint == 7, "a_uint should be 7, was %d", a_uint);
		assert(a_ulong == 8, "a_ulong should be 8, was %d", a_ulong);
	};
}

fn void test_scan_null_leaves_zero_value() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();

		// Destinations that are not pointers receive the zero value of their type.
		// The second row has NULL in both columns.
		String cmd = `SELECT 5::int AS a_int, true AS a_bool UNION ALL SELECT NULL::int AS a_int, NULL::boolean AS a_bool`;
		Result res = conn.query(cmd)!!;
		defer res.close();

		assert(res.next(), "Expected a first row, got none");
		int a_int;
		bool a_bool;
		res.scan(a_int, a_bool)!!;
		assert(a_int == 5 && a_bool, "The first row has a value");

		assert(res.next(), "Expected a second row, got none");
		res.scan(a_int, a_bool)!!;
		assert(a_int == 0, "A NULL column should leave an int at 0, was %d", a_int);
		assert(!a_bool, "A NULL column should leave a bool at false");
	};
}

fn void test_scan_pointer() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();

		String cmd = `SELECT 7::int AS a_int, 'seven' AS a_string, NULL AS a_null, 7::int AS a_existing`;
		Result res = conn.query(cmd)!!;
		defer res.close();
		assert(res.next(), "Expected at least one row, got none");

		// A null pointer receives a newly allocated value. A pointer that
		// already points at a value has it filled in.
		long* allocated = null;
		String* text = null;
		int* is_null = null;
		int existing = 99;
		int* reused = &existing;
		res.scan(allocated, text, is_null, reused)!!;

		assert(allocated != null, "A null pointer destination should have been allocated");
		assert(*allocated == 7, "The allocated value should be 7, was %d", *allocated);
		assert(text != null, "A null pointer destination should have been allocated");
		assert(*text == "seven", "The allocated string should be 'seven', was '%s'", *text);
		assert(is_null == null, "A NULL column should leave the pointer null");
		assert(reused == &existing, "A pointer that already points at a value should be kept");
		assert(existing == 7, "The existing value should have been set to 7, was %d", existing);

		mem::free(allocated);
		mem::free(text.ptr);
		mem::free(text);
	};
}

fn void test_scanned_string_outlives_result() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();

		// The usual pattern: scan a row, close the result, then use the row.
		String name;
		String cmd = `SELECT 'kept' AS name`;
		Result res = conn.query(cmd)!!;
		assert(res.next(), "Expected at least one row, got none");
		res.scan(name)!!;
		res.close();

		assert(name == "kept", "The string should still be 'kept' after the result was closed, was '%s'", name);
		mem::free(name.ptr);
	};
}

fn void test_illegal_column_access() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();

		Result res = conn.query(`SELECT 1 AS only_column`)!!;
		defer res.close();
		assert(res.next(), "Expected at least one row, got none");

		assert(res.num_columns() == 1, "The result should have one column");
		assert((res.column_name(0) ?? "") == "only_column", "The column should be named only_column, was '%s'", res.column_name(0) ?? "");
		assert(res.column_index("only_column")!! == 0, "only_column should be column 0");
		assert(!@ok(res.column_index("missing")), "A missing column should answer NOT_FOUND");
	};
}
