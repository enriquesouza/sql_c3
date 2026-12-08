// Tests of the native parameter binding: a timestamp keeps its microseconds,
// a real number its exact value, and an array reaches the server as an array
// and not as the text of its elements.
module pqnativetest @feat(!NO_PQ);

import std::collections;
import std::time;
import std::time::datetime;
import sql;
import sql_pq;
import pq;
import testconfig;

fn String connection_string()
{
	// A timestamptz read into a DateTime is the wall clock of the session:
	// the session is UTC, as it is for an application that stores instants.
	sql_pq::connect_settings().timezone = "UTC";
	return testconfig::connection_string("SQL_C3_TEST_PG", "postgres://postgres@localhost/postgres");
}

struct StampRow
{
	DateTime stamp;
	long whole;
	double real;
	String text;
}

// A table of the types the binary format carries.
const String CREATE_TABLE = `CREATE TEMP TABLE sql_c3_native (id bigint, price float8, taken timestamptz, numbers int8[], names text[], ratios float8[], flags bool[], smalls int4[])`;

struct NativeRow
{
	long id;
	double price;
	DateTime taken;
	long[] numbers;
	String[] names;
	double[] ratios;
	bool[] flags;
	int[] smalls;
}

fn void test_a_timestamp_keeps_its_microseconds() @test
{
	@pool()
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();

		DateTime taken = datetime::from_time((Time)1709209845123456);
		StampRow row = sql::query_row_in{StampRow}(tmem, conn,
			`SELECT $1::timestamptz AS stamp, $2::bigint AS whole, $3::float8 AS real, $4::text AS text`,
			taken, 42L, 3.5, "alugue")!!;

		assert(row.stamp.time == taken.time, "the microseconds of the timestamp survive the bind");
		assert(row.whole == 42, "a whole number beside a native parameter binds");
		assert(row.real == 3.5, "a real number binds exactly");
		assert(row.text == "alugue", "a text beside a native parameter binds");
	};
}

fn void test_a_real_number_keeps_its_exact_value() @test
{
	@pool()
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();

		double price = 1234.5678901234567;
		StampRow row = sql::query_row_in{StampRow}(tmem, conn,
			`SELECT $1::timestamptz AS stamp, $2::bigint AS whole, $3::float8 AS real, $4::text AS text`,
			datetime::from_time((Time)0), 1L, price, "")!!;

		assert(row.real == price, "a real number binds bit for bit, not through six decimals of text");
	};
}

fn void test_an_array_round_trips_through_the_table() @test
{
	@pool()
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();
		(void)conn.exec(CREATE_TABLE)!!;

		long[3] numbers = { 1, 2, 3 };
		String[2] names = { "a", "b" };
		double[2] ratios = { 0.5, 2.25 };
		bool[2] flags = { true, false };
		int[3] smalls = { 7, 8, 9 };
		DateTime taken = datetime::from_time((Time)1709209845123456);
		(void)conn.exec(`INSERT INTO sql_c3_native VALUES ($1, $2, $3, $4, $5, $6, $7, $8)`,
			7L, 9.75, taken, numbers[..], names[..], ratios[..], flags[..], smalls[..])!!;

		NativeRow native = sql::query_row_in{NativeRow}(tmem, conn, `SELECT id, price, taken, numbers, names, ratios, flags, smalls FROM sql_c3_native`)!!;
		assert(native.id == 7, "the id was written");
		assert(native.price == 9.75, "the price was written");
		assert(native.taken.time == taken.time, "the timestamp was written with its microseconds");
		assert(native.numbers.len == 3 && native.numbers[2] == 3, "the int8 array was written as an array");
		assert(native.names.len == 2 && native.names[1] == "b", "the text array was written as an array");
		assert(native.ratios.len == 2 && native.ratios[1] == 2.25, "the float8 array was written as an array");
		assert(native.flags.len == 2 && native.flags[0] && !native.flags[1], "the bool array was written as an array");
		assert(native.smalls.len == 3 && native.smalls[0] == 7, "the int4 array was written as an array");
	};
}

fn void test_an_empty_array_is_an_empty_array() @test
{
	@pool()
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();
		(void)conn.exec(CREATE_TABLE)!!;

		long[] empty_numbers = {};
		String[] empty_names = {};
		double[] empty_ratios = {};
		bool[] empty_flags = {};
		int[] empty_smalls = {};
		(void)conn.exec(`INSERT INTO sql_c3_native VALUES ($1, $2, $3, $4, $5, $6, $7, $8)`,
			1L, 1.0, datetime::from_time((Time)0), empty_numbers, empty_names, empty_ratios, empty_flags, empty_smalls)!!;

		NativeRow row = sql::query_row_in{NativeRow}(tmem, conn, `SELECT id, price, taken, numbers, names, ratios, flags, smalls FROM sql_c3_native`)!!;
		assert(row.numbers.len == 0, "an empty array is written empty, and not as NULL");
		assert(row.names.len == 0, "an empty text array is written empty");
		assert(row.smalls.len == 0, "an empty int4 array is written empty");
	};
}

alias LongList = List{long};
alias IntList = List{int};
alias DoubleList = List{double};
alias BoolList = List{bool};
alias StringList = List{String};

fn void test_a_list_binds_as_the_array_of_its_element() @test
{
	@pool()
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();
		(void)conn.exec(CREATE_TABLE)!!;

		LongList numbers = {};
		numbers.tinit();
		numbers.push(11);
		numbers.push(12);
		StringList names = {};
		names.tinit();
		names.push("x");
		names.push("y");
		DoubleList ratios = {};
		ratios.tinit();
		ratios.push(1.5);
		BoolList flags = {};
		flags.tinit();
		flags.push(true);
		IntList smalls = {};
		smalls.tinit();
		smalls.push(4);
		(void)conn.exec(`INSERT INTO sql_c3_native VALUES ($1, $2, $3, $4, $5, $6, $7, $8)`,
			3L, 2.5, datetime::from_time((Time)0), numbers, names, ratios, flags, smalls)!!;

		NativeRow row = sql::query_row_in{NativeRow}(tmem, conn, `SELECT id, price, taken, numbers, names, ratios, flags, smalls FROM sql_c3_native`)!!;
		assert(row.numbers.len == 2  && row.numbers[1] == 12, "a List of long binds as an int8 array");
		assert(row.names.len == 2 && row.names[0] == "x", "a List of String binds as a text array");
		assert(row.ratios.len == 1 && row.ratios[0] == 1.5, "a List of double binds as a float8 array");
		assert(row.flags.len == 1 && row.flags[0], "a List of bool binds as a bool array");
		assert(row.smalls.len == 1 && row.smalls[0] == 4, "a List of int binds as an int4 array");
	};
}

struct CountRow
{
	long total;
}

fn void test_a_null_native_parameter_is_sql_null() @test
{
	@pool()
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();

		DateTime* no_stamp = null;
		double* no_price = null;
		CountRow row = sql::query_row_in{CountRow}(tmem, conn,
			`SELECT count(*) AS total FROM (SELECT $1::timestamptz AS a, $2::float8 AS b) probe WHERE a IS NULL AND b IS NULL`,
			no_stamp, no_price)!!;
		assert(row.total == 1, "a null pointer of a native type binds as SQL NULL");
	};
}

struct ConflictRow
{
	bool exists;
}

struct TextRow
{
	String text;
}

fn void test_a_native_timestamp_compares_against_a_timestamp_column() @test
{
	@pool()
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();
		(void)conn.exec(`CREATE TEMP TABLE sql_c3_conflict (id bigint, listing_id bigint, check_in_date timestamp, check_out_date timestamp, is_active bool, created_at timestamp DEFAULT now())`)!!;
		DateTime check_in = datetime::at(2040, Month.AUGUST, 4, 9);
		DateTime check_out = datetime::at(2040, Month.AUGUST, 6, 18);
		(void)conn.exec(`INSERT INTO sql_c3_conflict (id, listing_id, check_in_date, check_out_date, is_active) VALUES ($1, $2, $3, $4, $5)`, 1L, 6L, check_in, check_out, false)!!;

		ConflictRow same = sql::query_row_in{ConflictRow}(tmem, conn,
			`SELECT EXISTS (SELECT 1 FROM sql_c3_conflict WHERE listing_id = $1 AND $2 < check_out_date AND $3 > check_in_date AND id <> $4 AND (is_active = true OR created_at > now() - make_interval(hours => $5::int)))`,
			6L, check_in, check_out, 0L, 1L)!!;
		assert(same.exists, "a native timestamp window conflicts with the row it was written from");

		ConflictRow apart = sql::query_row_in{ConflictRow}(tmem, conn,
			`SELECT EXISTS (SELECT 1 FROM sql_c3_conflict WHERE listing_id = $1 AND $2 < check_out_date AND $3 > check_in_date AND id <> $4 AND (is_active = true OR created_at > now() - make_interval(hours => $5::int)))`,
			6L, check_out, datetime::at(2040, Month.AUGUST, 8, 12), 0L, 1L)!!;
		assert(!apart.exists, "a window that starts when the row ends does not conflict");
	};
}

fn void test_a_native_timestamp_casts_to_text() @test
{
	@pool()
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();
		DateTime check_in = datetime::at(2040, Month.AUGUST, 4, 9);
		TextRow row = sql::query_row_in{TextRow}(tmem, conn, `SELECT $1::text AS text`, check_in)!!;
		assert(row.text.contains("2040-08-04 09:00:00"), "a native timestamp casts to its text: %s", row.text);
	};
}

fn ConflictRow conflict_via_forward(sql::Connection conn, String sql_text, args...)
{
	return sql::query_row_in{ConflictRow}(tmem, conn, sql_text, ...args)!!;
}

fn void test_a_native_timestamp_survives_a_varargs_forward() @test
{
	@pool()
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();
		(void)conn.exec(`CREATE TEMP TABLE sql_c3_conflict (id bigint, listing_id bigint, check_in_date timestamp, check_out_date timestamp, is_active bool, created_at timestamp DEFAULT now())`)!!;
		DateTime check_in = datetime::at(2040, Month.AUGUST, 4, 9);
		DateTime check_out = datetime::at(2040, Month.AUGUST, 6, 18);
		(void)conn.exec(`INSERT INTO sql_c3_conflict (id, listing_id, check_in_date, check_out_date, is_active) VALUES ($1, $2, $3, $4, $5)`, 1L, 6L, check_in, check_out, false)!!;
		String sql_text = `SELECT EXISTS (SELECT 1 FROM sql_c3_conflict WHERE listing_id = $1 AND $2 < check_out_date AND $3 > check_in_date AND id <> $4 AND (is_active = true OR created_at > now() - make_interval(hours => $5::int)))`;
		ConflictRow same = conflict_via_forward(conn, sql_text, 6L, check_in, check_out, 0L, 1L);
		assert(same.exists, "a native timestamp window conflicts through a varargs forward");
	};
}

struct SeenRow
{
	String text;
	bool same_as_tz_literal;
	bool lt_tz_literal;
	bool lt_ts_literal;
	bool eq_ts_literal;
}

fn void test_the_exact_app_seen_query() @test
{
	@pool()
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();
		DateTime check_in = datetime::at(2040, Month.AUGUST, 4, 9);
		SeenRow seen = sql::query_row_in{SeenRow}(tmem, conn,
			`SELECT $1::text AS text, ($1 = TIMESTAMPTZ '2040-08-04 09:00:00+00') AS same_as_tz_literal, ($1 < TIMESTAMPTZ '2040-08-06 18:00:00+00') AS lt_tz_literal, ($1 < TIMESTAMP '2040-08-06 18:00:00') AS lt_ts_literal, ($1 = TIMESTAMP '2040-08-04 09:00:00') AS eq_ts_literal`,
			check_in)!!;
		assert(seen.same_as_tz_literal, "the native param equals the timestamptz literal");
		assert(seen.lt_ts_literal, "the native param is less than the timestamp literal");
	};
}

fn void test_the_seen_query_through_a_pool() @test
{
	@pool()
	{
		sql::Pool* pool = sql::create_pool_with_wait("postgres", connection_string(), 4, 30 * time::SEC, 5 * time::SEC)!!;
		defer (void)pool.free();
		sql::Connection conn = pool.acquire()!!;
		defer (void)pool.release(conn);
		DateTime check_in = datetime::at(2040, Month.AUGUST, 4, 9);
		SeenRow seen = sql::query_row_in{SeenRow}(tmem, conn,
			`SELECT $1::text AS text, ($1 = TIMESTAMPTZ '2040-08-04 09:00:00+00') AS same_as_tz_literal, ($1 < TIMESTAMPTZ '2040-08-06 18:00:00+00') AS lt_tz_literal, ($1 < TIMESTAMP '2040-08-06 18:00:00') AS lt_ts_literal, ($1 = TIMESTAMP '2040-08-04 09:00:00') AS eq_ts_literal`,
			check_in)!!;
		assert(seen.same_as_tz_literal, "the native param equals the timestamptz literal through a pool");
	};
}
