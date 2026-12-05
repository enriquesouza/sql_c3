// Tests of the JSONB-cell reflection: a struct field tagged @SqlJsonb, or an
// Object* field, is read as ONE column whose JSON text json_c3 parses into the
// native value inside the reflection. The app never calls json.
module jsonbtest @feat(!NO_PQ);

import std::collections::object;
import std::collections::list;
import sql;
import testconfig;

fn String connection_string()
{
	return testconfig::connection_string("SQL_C3_TEST_PG", "postgres://postgres@localhost/postgres");
}

struct Doc
{
	long count;
	String label;
	double* rate;
}

struct JsonbRow
{
	long id;
	Doc doc @SqlJsonb;
	Object* payload;
	Doc* absent @SqlJsonb;
}

fn void test_jsonb_cell_becomes_native_struct() @test
{
	@pool()
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();

		List{JsonbRow} rows = sql::query_rows_in{JsonbRow}(tmem, conn,
			`SELECT 7 AS id, '{"count":3,"label":"x","rate":1.5}'::jsonb AS doc, '{"a":1,"b":[true,null]}'::jsonb AS payload, NULL::jsonb AS absent`)!!;
		assert(rows.len() == 1, "one row, got %d", rows.len());

		JsonbRow row = rows[0];
		assert(row.id == 7, "id is %d", row.id);
		assert(row.doc.count == 3, "doc.count parsed from the jsonb cell, got %d", row.doc.count);
		assert(row.doc.label == "x", "doc.label is '%s'", row.doc.label);
		assert(row.doc.rate != null && *row.doc.rate == 1.5, "doc.rate parsed");
		assert(row.payload != null && row.payload.is_map(), "payload is an Object* map");
		assert(row.payload.get_long("a")!! == 1, "payload.a is 1");
		assert(row.payload.get("b")!!.is_array(), "payload.b is an array");
		assert(row.absent == null, "a NULL jsonb cell leaves the pointer null");
	};
}

fn void test_jsonb_null_cell_zeroes_the_struct() @test
{
	@pool()
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();

		List{JsonbRow} rows = sql::query_rows_in{JsonbRow}(tmem, conn,
			`SELECT 1 AS id, NULL::jsonb AS doc, NULL::jsonb AS payload, NULL::jsonb AS absent`)!!;
		JsonbRow row = rows[0];
		assert(row.doc.count == 0 && row.doc.label.len == 0 && row.doc.rate == null, "a NULL jsonb cell zeroes the struct");
		assert(row.payload == null, "a NULL jsonb cell leaves Object* null");
	};
}

fn void test_jsonb_malformed_cell_refuses() @test
{
	@pool()
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();

		List{JsonbRow}? rows = sql::query_rows_in{JsonbRow}(tmem, conn,
			`SELECT 1 AS id, 'not json'::text AS doc, NULL::jsonb AS payload, NULL::jsonb AS absent`);
		assert(@catch(rows), "a malformed jsonb cell faults the read");
	};
}

fn void test_jsonb_columns_are_read_not_unread() @test
{
	@pool()
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();

		sql::Result res = conn.query(`SELECT 7 AS id, '{"count":3}'::jsonb AS doc, '{}'::jsonb AS payload, NULL::jsonb AS absent`)!!;
		defer res.close();
		String[] unread = sql::unread_columns{JsonbRow}(res);
		assert(unread.len == 0, "every jsonb column is read, unread count %d", unread.len);
		String[] repeated = sql::repeated_fields{JsonbRow}();
		assert(repeated.len == 0, "no jsonb field repeats a column");
	};
}