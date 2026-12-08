// Tests of the pointer parameters against PostgreSQL: a pointer that is not
// null binds the value it points to, and a null pointer binds a SQL NULL.
module pqpointertest @feat(!NO_PQ);

import std::time;
import std::time::datetime;
import sql;
import sql_pq;
import testconfig;

fn String connection_string()
{
	sql_pq::connect_settings().timezone = "UTC";
	return testconfig::connection_string("SQL_C3_TEST_PG", "postgres://postgres@localhost/postgres");
}

struct PointedRow
{
	String note;
	long whole;
	bool flag;
}

fn void test_a_pointer_parameter_binds_the_value_it_points_to_as_text() @test
{
	@pool()
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();

		String note = "a note";
		long whole = 42;
		bool flag = true;
		PointedRow row = sql::query_row_in{PointedRow}(tmem, conn,
			`SELECT $1::text AS note, $2::bigint AS whole, $3::bool AS flag`,
			&note, &whole, &flag)!!;

		assert(row.note == "a note", "A String* parameter binds the text it points to, and not its address");
		assert(row.whole == 42, "A long* parameter binds the number it points to");
		assert(row.flag, "A bool* parameter binds the flag it points to");
	};
}

struct NativePointedRow
{
	String note;
	double real;
	DateTime stamp;
}

fn void test_a_pointer_parameter_binds_the_value_it_points_to_in_the_binary_format() @test
{
	@pool()
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();

		String note = "a note";
		double price = 1234.5678901234567;
		DateTime taken = datetime::from_time((Time)1709209845123456);
		NativePointedRow row = sql::query_row_in{NativePointedRow}(tmem, conn,
			`SELECT $1::text AS note, $2::float8 AS real, $3::timestamptz AS stamp`,
			&note, &price, &taken)!!;

		assert(row.note == "a note", "The text beside the native parameters still binds as text");
		assert(row.real == price, "A double* parameter keeps its bits");
		assert(row.stamp.time == taken.time, "A DateTime* parameter keeps its microseconds");
	};
}

struct AbsentRow
{
	String note;
	String* missing;
	long whole;
}

fn void test_a_null_pointer_parameter_binds_null_beside_a_pointed_one() @test
{
	@pool()
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();

		String note = "kept";
		String* no_note = null;
		long whole = 7;
		AbsentRow row = sql::query_row_in{AbsentRow}(tmem, conn,
			`SELECT $1::text AS note, $2::text AS missing, $3::bigint AS whole`,
			&note, no_note, &whole)!!;

		assert(row.note == "kept", "The pointed text is bound");
		assert(row.missing == null, "A null pointer beside a pointed one is a SQL NULL");
		assert(row.whole == 7, "The pointed number is bound");
	};
}

struct NullableRow
{
	String* note;
	double* price;
}

fn void test_pointer_parameters_write_the_nullable_columns() @test
{
	@pool()
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();
		(void)conn.exec(`CREATE TEMP TABLE sql_c3_pointed (id int, note text, price float8)`)!!;

		String note = "kept";
		double price = 2.5;
		String* no_note = null;
		double* no_price = null;
		(void)conn.exec(`INSERT INTO sql_c3_pointed VALUES (1, $1, $2), (2, $3, $4)`, &note, &price, no_note, no_price)!!;

		NullableRow kept = sql::query_row_in{NullableRow}(tmem, conn, `SELECT note, price FROM sql_c3_pointed WHERE id = 1`)!!;
		NullableRow absent = sql::query_row_in{NullableRow}(tmem, conn, `SELECT note, price FROM sql_c3_pointed WHERE id = 2`)!!;

		assert(kept.note != null && *kept.note == "kept", "The pointed text is written");
		assert(kept.price != null && *kept.price == 2.5, "The pointed real is written");
		assert(absent.note == null && absent.price == null, "The null pointers are written as NULL");
	};
}
