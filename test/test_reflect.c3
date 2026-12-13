// Tests of scanning a whole row into a struct at compile time, with the
// PostgreSQL driver: scan_row, query_rows and query_row, and the parsers of
// timestamps and arrays that they rely on.
module refltest @feat(!NO_PQ);

import std::time;
import std::time::datetime;
import std::collections::list;
import sql;
import testconfig;
import decodetypes;

fn String connection_string()
{
	return testconfig::connection_string("SQL_C3_TEST_PG", "postgres://postgres@localhost/postgres");
}

// Every column of the test table, next to fields that are not columns. The
// types are the ones `convert_value` reads.
struct Sample
{
	long id;
	String title;
	String* description;
	double* price;
	DateTime created_at;
	TzDateTime seen_at;
	TzDateTime* changed_at;
	DateTime only_date;
	int[] nums;
	String[] tags;
	long[] big;
	short[] small;
	DateTime[] moments;
	List{long} numbers;
	List{String}* names;

	// Not columns: they have to be left untouched.
	int skip;
	int limit;
	String extra_note;
	List{int} bookmarks;
}

fn void test_query_rows() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();

		// The offset in the text of a timestamptz is the one of the session.
		conn.exec(`SET TIME ZONE 'UTC'`)!!;
		conn.exec(`CREATE TEMPORARY TABLE sql_c3_test (
			id bigint, title text, description text, price numeric,
			created_at timestamp, seen_at timestamptz, changed_at timestamptz,
			only_date date, nums integer[], tags text[], big bigint[],
			small smallint[], moments timestamp[], numbers bigint[], names text[])`)!!;

		String expected_description = "A sturdy blue widget with a crème finish, sold at the café on Augusta Street, one of the busiest streets of Lisbon (Baixa district).";
		// Arrays are bound as their text, which the server parses.
		conn.exec(`INSERT INTO sql_c3_test VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13, $14, $15)`,
			(long)11686564,
			"Blue Widget № 7, Café Crème - Lisbon",
			expected_description,
			2800.0,
			"2026-08-14 04:26:52.033561",
			"2026-08-14 04:26:52.033561-03",
			(TzDateTime*)null,
			"2026-12-01",
			"{35,5986,5988}",
			`{"a b","c\"d","e\\f","NULL"}`,
			(long[]*)null,
			"{1,-2,3}",
			`{"2026-08-14 04:26:52","2026-12-01 00:00:00"}`,
			"{4,5}",
			`{"one","two"}`)!!;

		// The columns come in the reverse order of the fields.
		List{Sample} rows = sql::query_rows{Sample}(conn,
			`SELECT names, numbers, moments, small, big, tags, nums, only_date, changed_at, seen_at, created_at, price, description, title, id FROM sql_c3_test`)!!;
		assert(rows.len() == 1, "The query should return one row, got %d", rows.len());

		Sample row = rows[0];
		assert(row.id == 11686564, "id should be 11686564, was %d", row.id);
		assert(row.title == "Blue Widget № 7, Café Crème - Lisbon", "title is '%s'", row.title);

		assert(row.description != null, "description should have been allocated");
		assert(*row.description == expected_description, "description is '%s'", *row.description);

		assert(row.price != null, "price should have been allocated");
		assert(*row.price == 2800.0, "price should be 2800, was %f", *row.price);

		// Instants, counted in microseconds since the epoch.
		assert(row.created_at.time == (Time)1786681612033561, "created_at is %d", (long)row.created_at.time);
		// TzDateTime inlines a DateTime, and is read as the type it is.
		assert(row.seen_at.time == (Time)1786692412033561, "seen_at is %d", (long)row.seen_at.time);
		assert(row.seen_at.gmt_offset == 0, "The offset of the session is UTC, was %d", row.seen_at.gmt_offset);
		assert(row.changed_at == null, "changed_at is NULL, so the pointer should stay null");
		assert(row.only_date.time == (Time)1796083200000000, "only_date is %d", (long)row.only_date.time);

		assert(row.nums.len == 3, "nums should have 3 elements, has %d", row.nums.len);
		assert(row.nums[0] == 35 && row.nums[1] == 5986 && row.nums[2] == 5988, "nums is not {35,5986,5988}");

		assert(row.tags.len == 4, "tags should have 4 elements, has %d", row.tags.len);
		assert(row.tags[0] == "a b", "tags[0] is '%s'", row.tags[0]);
		assert(row.tags[1] == "c\"d", "tags[1] should have its quote unescaped, is '%s'", row.tags[1]);
		assert(row.tags[2] == "e\\f", "tags[2] should have its backslash unescaped, is '%s'", row.tags[2]);
		assert(row.tags[3] == "NULL", "tags[3] is the text NULL, not a NULL element: '%s'", row.tags[3]);

		assert(row.big.len == 0, "big is NULL, so it should be empty");

		// Arrays of element types that only the reading of a struct knows, and lists.
		assert(row.small.len == 3 && row.small[0] == 1 && row.small[1] == -2 && row.small[2] == 3, "small is not {1,-2,3}");
		assert(row.moments.len == 2 && row.moments[0].time == (Time)1786681612000000 && row.moments[1].time == (Time)1796083200000000,
			"moments should be two instants, the second is %d", (long)row.moments[1].time);
		assert(row.numbers.size == 2 && row.numbers[0] == 4 && row.numbers[1] == 5, "numbers should hold 4 and 5, holds %d", (long)row.numbers.size);
		assert(row.names != null, "names should have been allocated");
		assert((*row.names).size == 2 && (*row.names)[0] == "one" && (*row.names)[1] == "two", "names should hold one and two, holds %d", (long)(*row.names).size);

		// The fields that are not columns are left untouched.
		assert(row.skip == 0 && row.limit == 0, "skip and limit have no column");
		assert(row.extra_note.len == 0, "extra_note has no column");
		assert(row.bookmarks.len() == 0, "bookmarks cannot be scanned, and has no column");

		// The rows are on the heap: the test releases them, by pointer.
		foreach (&scanned : rows)
		{
			sql::@free_scanned(scanned);
		}
		rows.free();
	};
}

fn void test_query_row() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();

		String cmd = `SELECT $1::bigint AS id, $2::text AS title, NULL::text AS description, $3::timestamptz AS seen_at,
			NULL::bigint[] AS numbers, NULL::text[] AS names, NULL::smallint[] AS small`;

		Sample found = sql::query_row{Sample}(conn, cmd, (long)7, "seven", "2026-01-05 10:20:30+00")!!;
		assert(found.id == 7, "id should be 7, was %d", found.id);
		assert(found.title == "seven", "title should be 'seven', was '%s'", found.title);
		assert(found.description == null, "description is NULL");
		// A NULL column leaves a list empty, and a pointer to a list null.
		assert(found.numbers.is_initialized() && found.numbers.size == 0, "A NULL column should leave numbers an empty list");
		assert(found.names == null, "A NULL column should leave names null");
		assert(found.small.len == 0, "A NULL column should leave small empty");
		assert(found.seen_at.time == (Time)1767608430000000, "seen_at is %d", (long)found.seen_at.time);
		sql::@free_scanned(found);

		// A result without a row is not a failed command: the answer is NOT_FOUND.
		if (catch err = sql::query_row{Sample}(conn, `SELECT 1::bigint AS id WHERE false`))
		{
			assert(err == NOT_FOUND, "Expected NOT_FOUND, got %s", err);
		}
		else
		{
			assert(false, "A query without rows should not answer a row");
		}
	};
}

// Columns of types that have their own `decode`, by value and by pointer,
// next to a field whose type cannot be scanned.
struct Priced
{
	long id;
	Money price;
	Money* discount;
	Sku code;
	Plain plain;
}

fn void test_query_rows_of_decoded_types() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();

		// The column `plain` has the name of a field whose type cannot be
		// scanned: the field is left untouched.
		String cmd = `SELECT 7::bigint AS id, '1234'::text AS price, '567'::text AS discount, 42::bigint AS code, 'x'::text AS plain`;
		List{Priced} rows = sql::query_rows{Priced}(conn, cmd)!!;
		assert(rows.len() == 1, "The query should return one row, got %d", rows.len());

		Priced row = rows[0];
		assert(row.id == 7, "id should be 7, was %d", row.id);
		assert(row.price.cents == 1234, "price should have been read by its decode, got %d", row.price.cents);
		assert(row.discount != null, "discount should have been allocated");
		assert((*row.discount).cents == 567, "discount should have been read by its decode, got %d", (*row.discount).cents);
		assert(row.code == (Sku)42, "code should have been read by its decode, was %d", (long)row.code);
		assert(row.plain.value == 0, "plain cannot be scanned, so it should be left untouched");

		for (sz i = 0; i < rows.len(); i++)
		{
			Priced scanned = rows[i];
			sql::@free_scanned(scanned);
		}
		rows.free();
	};
}

// A timestamp written in every form the drivers produce, and the instant and
// the offset it has to give.
fn void test_scan_timestamps() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();

		// The offset in the text of a timestamptz is the one of the session.
		conn.exec(`SET TIME ZONE 'Asia/Kolkata'`)!!;

		// The long fraction is passed as text: a timestamp parameter would be
		// rounded to the microseconds by the server before the scanner sees it.
		String cmd = `SELECT
			$1::timestamp AS full, $2::timestamp AS short_fraction, $3::text AS long_fraction,
			$4::timestamp AS date_only, $5::timestamptz AS plus, $6::timestamptz AS utc, $7::date AS day`;
		Result res = conn.query(cmd,
			"2026-11-28 09:31:57.904995",
			"2026-01-05 00:00:00.5",
			"2026-12-01 10:20:30.123456789",
			"2026-11-28",
			"2026-01-05 10:20:30+05:30",
			"2026-01-05 10:20:30+00",
			"2026-12-01")!!;
		defer res.close();
		assert(res.next(), "Expected at least one row, got none");

		DateTime full;
		DateTime short_fraction;
		DateTime long_fraction;
		DateTime date_only;
		TzDateTime plus;
		TzDateTime utc;
		DateTime day;
		res.scan(full, short_fraction, long_fraction, date_only, plus, utc, day)!!;

		// Instants in microseconds since the epoch.
		assert(full.time == (Time)1795858317904995, "full is %d", (long)full.time);
		assert(full.usec == 904995, "The microseconds of full should be kept, got %d", full.usec);
		assert(short_fraction.time == (Time)1767571200500000, "'.5' means half a second, got %d", (long)short_fraction.time);
		assert(long_fraction.time == (Time)1796120430123456, "Digits beyond the microseconds are dropped, got %d", (long)long_fraction.time);
		assert(date_only.time == (Time)1795824000000000, "A date is a timestamp at midnight, got %d", (long)date_only.time);

		// Instants do not depend on the offset they were written with.
		assert(plus.time == (Time)1767588630000000, "plus is %d", (long)plus.time);
		assert(utc.time == (Time)1767608430000000, "utc is %d", (long)utc.time);
		// The offset is the one of the session, 5h30 east of UTC.
		assert(plus.gmt_offset == 19800, "The offset should be the one of the session, was %d", plus.gmt_offset);
		assert(utc.gmt_offset == 19800, "The offset should be the one of the session, was %d", utc.gmt_offset);

		assert(day.time == (Time)1796083200000000, "day is %d", (long)day.time);
	};
}

// Reads a text as a DateTime through the driver, as if it was the text of a
// column. The text is not cast: the server hands it over as it is.
fn DateTime? text_as_timestamp(sql::Connection conn, String text)
{
	Result res = conn.query(`SELECT $1::text AS v`, text)!!;
	defer res.close();
	assert(res.next(), "Expected a row, got none");
	DateTime value;
	res.scan(value)!;
	return value;
}

// Reads a text as a TzDateTime through the driver.
fn TzDateTime? text_as_tz(sql::Connection conn, String text)
{
	Result res = conn.query(`SELECT $1::text AS v`, text)!!;
	defer res.close();
	assert(res.next(), "Expected a row, got none");
	TzDateTime value;
	res.scan(value)!;
	return value;
}

fn void test_timestamp_text_forms() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();

		// Forms other than the one PostgreSQL writes. Instants in microseconds
		// since the epoch.
		DateTime iso = text_as_timestamp(conn, "2026-12-01T10:20:30.123456789Z")!!;
		assert(iso.time == (Time)1796120430123456, "The T and Z of ISO 8601, with digits beyond the microseconds, gave %d", (long)iso.time);

		// The days that only a leap year has.
		DateTime leap_day = text_as_timestamp(conn, "2024-02-29")!!;
		assert(leap_day.time == (Time)1709164800000000, "2024-02-29 is a day, gave %d", (long)leap_day.time);
		DateTime leap_day_of_a_century = text_as_timestamp(conn, "2000-02-29")!!;
		assert(leap_day_of_a_century.time == (Time)951782400000000, "2000-02-29 is a day, gave %d", (long)leap_day_of_a_century.time);

		// Dates and times that do not exist, and texts that are not a date and
		// a time, are refused, as the servers refuse them.
		String[] impossible = {
			"2026-02-30", "2026-04-31", "2026-02-29", "1900-02-29", "2026-13-01", "2026-00-10", "2026-01-00",
			"2026-11-28 24:00:00", "2026-11-28 09:60:00", "2026-11-28 09:31:60",
			"2026-11-28 09:31:57+14:01", "2026-11-28 09:31:57-12:59",
			"20261128", "2026-11-28 09:31", "2026-11-28 09:31:57.", "2026-11-28Z",
			"2026-11-28 09:31:57ZZ", "2026-11-28 09:31:57z05:30", "not a date", "",
		};
		foreach (text : impossible)
		{
			if (try value = text_as_timestamp(conn, text))
			{
				assert(false, "'%s' is not a date and a time, but was read as %d", text, (long)value.time);
			}
		}
	};
}

fn void test_tz_offset_of_the_text() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();

		// The offset of a TzDateTime is the one written in the text, and UTC
		// when the text has none. The calendar fields are the ones of the text,
		// and the instant is the one they mean with the offset.
		TzDateTime plus = text_as_tz(conn, "2026-12-01 10:20:30+05:30:15")!!;
		assert(plus.gmt_offset == 19815, "The offset should be 5h30m15s, was %d", plus.gmt_offset);
		assert(plus.time == (Time)1796100615000000, "The instant should count the offset, got %d", (long)plus.time);
		assert(plus.hour == 10 && plus.min == 20 && plus.sec == 30, "The time of day should be the one of the text");

		TzDateTime zulu = text_as_tz(conn, "2026-12-01T10:20:30Z")!!;
		assert(zulu.gmt_offset == 0, "Z is UTC, was %d", zulu.gmt_offset);
		assert(zulu.time == (Time)1796120430000000, "zulu is %d", (long)zulu.time);

		TzDateTime bare = text_as_tz(conn, "2026-12-01 10:20:30")!!;
		assert(bare.gmt_offset == 0, "A text without an offset is read as UTC, was %d", bare.gmt_offset);
		assert(bare.time == (Time)1796120430000000, "bare is %d", (long)bare.time);
	};
}

// Reads a text as an array of strings through the driver, as if it was the
// text of a column.
fn String[]? text_as_strings(sql::Connection conn, String text)
{
	Result res = conn.query(`SELECT $1::text AS v`, text)!!;
	defer res.close();
	assert(res.next(), "Expected a row, got none");
	String[] value;
	res.scan(value)!;
	return value;
}

// Releases an array of strings that a test is done with.
fn void free_strings(String[] strings)
{
	foreach (&text : strings)
	{
		mem::free(text.ptr);
	}
	mem::free(strings.ptr);
}

// True when `strings` is, in order, the list of `expected`, which are literals.
fn bool strings_are(String[] strings, String[] expected)
{
	if (strings.len != expected.len) return false;
	foreach (i, text : strings)
	{
		if (text != expected[i]) return false;
	}
	return true;
}

fn void test_array_text_forms() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();

		// What PostgreSQL writes: an element between quotes when it is empty,
		// or has blanks, quotes, braces or backslashes.
		String[] tags = text_as_strings(conn, `{"a b","c\"d","e\\f","","NULL"}`)!!;
		assert(strings_are(tags, { "a b", "c\"d", "e\\f", "", "NULL" }), "The elements were not read back as written");
		free_strings(tags);

		// Blanks are allowed around the elements.
		String[] spaced = text_as_strings(conn, `{ "a b" , "c" }`)!!;
		assert(strings_are(spaced, { "a b", "c" }), "The blanks around the elements were not skipped");
		free_strings(spaced);

		// The escapes of the control characters, and of a byte by its octal value.
		String[] escaped = text_as_strings(conn, `{"line1\nline2","tab\there","\101\102\103"}`)!!;
		assert(escaped.len == 3, "escaped should have 3 elements, has %d", escaped.len);
		assert(escaped[0] == "line1\nline2", "The first element should have a newline, is '%s'", escaped[0]);
		assert(escaped[1] == "tab\there", "The second element should have a tab, is '%s'", escaped[1]);
		assert(escaped[2] == "ABC", "The third element should be ABC by its octal escapes, is '%s'", escaped[2]);
		free_strings(escaped);

		// An element without quotes that is empty is an empty string.
		String[] empties = text_as_strings(conn, "{,a,,b}")!!;
		assert(strings_are(empties, { "", "a", "", "b" }), "{,a,,b} should be read as four elements, two of them empty");
		free_strings(empties);

		// An empty array.
		String[] none = text_as_strings(conn, "{}")!!;
		assert(none.len == 0, "An empty array should have no element, has %d", none.len);
		free_strings(none);

		// Texts that are not a one-dimensional array of text.
		String[] damaged = {
			"", "{", "}", "{}}", "{{}}", "{{1},{2}}", "{{a},{b}}", `{"a"x}`, `{"a`, `{"a""b"}`,
			"{a\"}", "{a,b", "a,b}", "{a{b}", "{a}b}", "{a\\b}", "{ }", "{a, }", "{,}", "{,a,,}", "{NULL}", "{a,NULL}",
		};
		foreach (text : damaged)
		{
			if (try array = text_as_strings(conn, text))
			{
				assert(false, "'%s' is not an array of text, but was read as %d elements", text, array.len);
			}
		}
	};
}

// Reads a text as an array of long through the driver.
fn long[]? text_as_longs(sql::Connection conn, String text)
{
	Result res = conn.query(`SELECT $1::text AS v`, text)!!;
	defer res.close();
	assert(res.next(), "Expected a row, got none");
	long[] value;
	res.scan(value)!;
	return value;
}

fn void test_array_of_numbers() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();

		// Blanks around the elements are allowed, and so are numbers between quotes.
		long[] numbers = text_as_longs(conn, `{ -9223372036854775808, 0 , "42" }`)!!;
		// The smallest long is -9223372036854775807 minus 1.
		long smallest = -9223372036854775807L - 1;
		assert(numbers.len == 3 && numbers[0] == smallest && numbers[1] == 0 && numbers[2] == 42,
			"The numbers were not read as written");
		mem::free(numbers.ptr);

		// An empty array has nothing to release.
		long[] none = text_as_longs(conn, "{}")!!;
		assert(none.len == 0, "An empty array should have no element, has %d", none.len);

		// An element that is not a number, NULL included, refuses the array.
		String[] damaged = { "", "{", "{1,x}", "{NULL}", "{\"NULL\"}", "{1,,2}", "{1,}", "{,}", "{{1},{2}}", "{1.5}", "{ 9223372036854775808 }" };
		foreach (text : damaged)
		{
			if (try array = text_as_longs(conn, text))
			{
				assert(false, "'%s' is not an array of numbers, but was read as %d elements", text, array.len);
			}
		}
	};
}

fn void test_malformed_values_are_refused() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();

		// Text that is not a timestamp, read into a DateTime.
		Result dates = conn.query(`SELECT 'not a date'::text AS d UNION ALL SELECT '2026-13-40 25:61:61'::text`)!!;
		defer dates.close();
		sz refused = 0;
		DateTime d;
		while (dates.next())
		{
			if (catch err = dates.scan(d))
			{
				assert(err == sql::PARSE_ERROR, "Expected PARSE_ERROR, got %s", err);
				refused++;
			}
		}
		assert(refused == 2, "Both texts should have been refused, got %d", refused);

		// Text that is not an array of the type of the destination.
		Result arrays = conn.query(`SELECT '{1,x}'::text AS a UNION ALL SELECT '{1,NULL}'::text UNION ALL SELECT '{{1},{2}}'::text`)!!;
		defer arrays.close();
		refused = 0;
		int[] a;
		while (arrays.next())
		{
			if (catch err = arrays.scan(a))
			{
				assert(err == sql::PARSE_ERROR, "Expected PARSE_ERROR, got %s", err);
				refused++;
			}
			assert(a.len == 0, "A refused array should leave the destination empty");
		}
		assert(refused == 3, "All three texts should have been refused, got %d", refused);

		// A text that is not a number, read into an int.
		Result numbers = conn.query(`SELECT 'abc'::text AS n`)!!;
		defer numbers.close();
		assert(numbers.next(), "Expected a row, got none");
		int n;
		if (catch err = numbers.scan(n))
		{
			assert(err == sql::PARSE_ERROR, "Expected PARSE_ERROR, got %s", err);
		}
		else
		{
			assert(false, "'abc' should not scan into an int");
		}
	};
}

// ---------------------------------------------------------------------------
// The parsers on arbitrary text
//
// The parsers read the text of a column, which a damaged or hostile database
// controls. They have to come back for every text, having read a value of the
// type, or nothing.
// ---------------------------------------------------------------------------

// The characters of the texts: digits, the signs of a timestamp, the signs of
// an array, and letters.
const String ALPHABET = "0123456789-:.+ {}\",\\\tTtZzNe\0x";

// The next number of a sequence that changes at every call.
fn ulong next(ulong* state)
{
	ulong x = *state;
	x ^= x << 13;
	x ^= x >> 7;
	x ^= x << 17;
	*state = x;
	return x;
}

// A text of random characters, meant to upset the parsers.
fn sz random_text(ulong* state, char[] buffer)
{
	sz len = (sz)(next(state) % 41);
	for (sz i = 0; i < len; i++)
	{
		buffer[i] = ALPHABET[(sz)(next(state) % ALPHABET.len)];
	}
	return len;
}

// A text near a valid one: a character removed, added or changed, or the text
// as it is. Many of them stay valid, which takes the parsers far into them.
fn sz mutated_text(ulong* state, String base, char[] buffer)
{
	for (sz i = 0; i < base.len; i++) buffer[i] = base[i];
	sz len = base.len;
	sz at = (sz)(next(state) % (ulong)(len > 0 ? len : 1));
	sz change = (sz)(next(state) % 4);
	if (change == 0 && len > 0)
	{
		for (sz i = at; i + 1 < len; i++) buffer[i] = buffer[i + 1];
		len--;
	}
	else if (change == 1 && len < buffer.len)
	{
		for (sz i = len; i > at; i--) buffer[i] = buffer[i - 1];
		buffer[at] = ALPHABET[(sz)(next(state) % ALPHABET.len)];
		len++;
	}
	else if (change == 2 && len > 0)
	{
		buffer[at] = ALPHABET[(sz)(next(state) % ALPHABET.len)];
	}
	return len;
}

fn DateTime datetime_from_time_floor(Time instant) @local
{
	long total = (long)instant;
	long rem = total % 1_000_000;
	if (rem >= 0)
	{
		return datetime::from_time(instant);
	}
	if (total - rem >= long::min + 1_000_000)
	{
		DateTime value = datetime::from_time((Time)(total - rem - 1_000_000));
		value.usec = (int)(1_000_000 + rem);
		value.time = instant;
		return value;
	}
	DateTime fallback = datetime::from_time((Time)(total - rem));
	fallback.usec = (int)(1_000_000 + rem);
	fallback.time = instant;
	return fallback;
}

// Runs the timestamp parser and the array parsers on `text`. Answers how many
// of them produced a value, which is released, and checks that whatever was
// read is whole.
fn int try_parsers(String text)
{
	int produced = 0;

	if (try parsed = sql::parse_timestamp(text))
	{
		DateTime t = parsed.wall;
		produced++;
		// A date and a time that exist.
		assert(t.day >= 1 && (int)t.day <= sql::days_in_month((int)t.year, (int)t.month.ordinal + 1),
			"The parser read '%s' as a date that does not exist", text);
		assert(t.hour < 24 && t.min < 60 && t.sec < 60, "The parser read '%s' as a time that does not exist", text);
		if (try tz = parsed.tz_seconds.get())
		{
			assert(tz >= -12 * 3600 && tz <= 14 * 3600, "The parser read '%s' with an offset of %d seconds", text, tz);
		}
		// The instant gives the same calendar fields back.
		DateTime back = datetime_from_time_floor(t.time);
		assert(back.year == t.year && back.month == t.month && back.day == t.day
			&& back.hour == t.hour && back.min == t.min && back.sec == t.sec,
			"The parser read '%s' as a date and time that does not round trip", text);
	}

	int[]? numbers = sql::parse_array{int}(text);
	if (try array = numbers)
	{
		produced++;
		mem::free(array.ptr);
	}

	String[]? strings = sql::parse_array{String}(text);
	if (try array = strings)
	{
		produced++;
		foreach (&element : array)
		{
			mem::free(element.ptr);
		}
		mem::free(array.ptr);
	}

	return produced;
}

fn void test_parsers_hold_up_to_arbitrary_text() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		char[64] buffer = {};

		// Texts that aim at the edges of the parsers.
		String[] aimed = {
			"", "{", "}", "{}", "{{", "}}", "{,}", "{NULL}", "{\"", "{\"\\", "{\"\"}",
			"{1,2,}", "{ 1 , 2 }", "{\"a\"\"b\"}", "{\"a\",}", "{,\"a\"}", "{a\\b}",
			"999999-99-99 99:99:99.999999+99:99", "0000-00-00 00:00:00", "-000001-01-01",
			"2026-13-40", "2026-02-30", "2026-11-28 24:00:00", "2026-11-28T23:59:60",
			"2026-11-28 09:31:57.", "2026-11-28 09:31", "+2026-11-28", "2026-11-28+",
			"2026-11-28 09:31:57+14:01", "2026-11-28 09:31:57-12:59", "20261128",
		};
		foreach (text : aimed)
		{
			try_parsers(text);
		}

		// Texts near valid ones.
		String[] bases = {
			"2026-11-28", "2026-11-28 09:31:57.904995", "2026-11-28 09:31:57-03", "2026-11-28T09:31:57Z",
			"{}", "{1,2,3}", "{t,f}", "{1.5,2.25}", "{ 1 , 2 }",
			`{"a b","c\"d"}`, `{"","NULL"}`, `{"a\nb","tab\there","oct\101"}`, "{NULL}", "{{1},{2}}",
		};
		sz accepted = 0;
		ulong state = 0x9E3779B97F4A7C15;
		for (sz round = 0; round < 4000; round++)
		{
			foreach (base : bases)
			{
				sz len = mutated_text(&state, base, &buffer);
				char[] view = buffer[..];
				accepted += try_parsers((String)(view[0 : len]));
			}
		}
		// A mutation often leaves a valid text, or makes one of a text that
		// was not. That most are refused would leave the deepest parts unread.
		assert(accepted > 2000, "Too few of the mutated texts were accepted for the test to mean much: %d", accepted);

		// Texts of random characters.
		for (sz round = 0; round < 20000; round++)
		{
			sz len = random_text(&state, &buffer);
			char[] view = buffer[..];
			try_parsers((String)(view[0 : len]));
		}
	};
}

// A field that reads a column of another name, and two that are tagged not to
// be read, by value and by pointer.
struct Omitted
{
	long id @SqlName("n");
	String secret @SqlOmit;
	String shown;
	String* hidden @SqlOmit;
}

fn void test_scan_row_omits_and_renames() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();

		Result res = conn.query(`SELECT 5::bigint AS n, 'hidden' AS secret, 'shown' AS shown, 'kept' AS hidden`)!!;
		defer res.close();
		assert(res.next(), "Expected at least one row, got none");

		Omitted row;
		sql::scan_row{Omitted}(res, &row)!!;
		assert(row.id == 5, "The field id reads the column n, was %d", row.id);
		assert(row.shown == "shown", "shown is '%s'", row.shown);
		assert(row.secret.len == 0, "A field tagged @SqlOmit is left untouched, is '%s'", row.secret);
		assert(row.hidden == null, "A field tagged @SqlOmit is left untouched, and was null");

		// The columns that no field reads.
		String[] unread = sql::unread_columns{Omitted}(res);
		assert(unread.len == 2, "Two columns are not read, got %d", unread.len);
		assert(unread[0] == "secret" && unread[1] == "hidden",
			"The unread columns should be secret and hidden, are '%s' and '%s'", unread[0], unread[1]);
		free_strings(unread);

		// When every column is read, there is nothing to list.
		Result all = conn.query(`SELECT 1::bigint AS n, 'x'::text AS shown`)!!;
		String[] none = sql::unread_columns{Omitted}(all);
		assert(none.len == 0, "Every column is read, but %d were listed", none.len);
		all.close();

		sql::@free_scanned(row);
	};
}

// A struct that is composed of another: the public columns of a table, and
// the struct of the whole table around it.
struct PublicPart
{
	long id;
	String name;
}

struct Whole
{
	PublicPart public_part;
	String email;

	// A pointer to a struct is not entered: it is not a column.
	PublicPart* other;
}

// The same, with the part tagged not to be read.
struct WithoutPart
{
	PublicPart public_part @SqlOmit;
	String email;
}

// The same, with the part as an inline member.
struct Inlined
{
	inline PublicPart public_part;
	String email;
}

fn void test_scan_row_enters_nested_structs() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();

		Result res = conn.query(`SELECT 7::bigint AS id, 'Ada' AS name, 'ada@example.org' AS email`)!!;
		defer res.close();
		assert(res.next(), "Expected at least one row, got none");

		// The columns come after the email: the nested struct is matched by name, like any field.
		Whole row;
		sql::scan_row{Whole}(res, &row)!!;
		assert(row.public_part.id == 7, "The id of the nested struct should be 7, was %d", row.public_part.id);
		assert(row.public_part.name == "Ada", "The name of the nested struct is '%s'", row.public_part.name);
		assert(row.email == "ada@example.org", "email is '%s'", row.email);
		assert(row.other == null, "A pointer to a struct is left untouched, and was null");

		String[] unread = sql::unread_columns{Whole}(res);
		assert(unread.len == 0, "The nested struct reads its columns, but %d were listed", unread.len);

		// The nested struct's strings are released with the whole.
		sql::@free_scanned(row);

		// With the part tagged not to be read, its columns are left alone, and listed.
		WithoutPart without;
		sql::scan_row{WithoutPart}(res, &without)!!;
		assert(without.public_part.id == 0, "A struct tagged @SqlOmit is left untouched, and its id is %d", without.public_part.id);
		assert(without.email == "ada@example.org", "email is '%s'", without.email);
		String[] listed = sql::unread_columns{WithoutPart}(res);
		assert(listed.len == 2 && listed[0] == "id" && listed[1] == "name",
			"The unread columns should be id and name, %d were listed", listed.len);
		free_strings(listed);
		sql::@free_scanned(without);

		// The composition written with an inline member.
		Inlined inlined;
		sql::scan_row{Inlined}(res, &inlined)!!;
		assert(inlined.id == 7, "The id of the inline struct should be 7, was %d", inlined.id);
		assert(inlined.name == "Ada", "The name of the inline struct is '%s'", inlined.name);
		assert(inlined.email == "ada@example.org", "email is '%s'", inlined.email);
		sql::@free_scanned(inlined);

		// The fields of the nested structs do not repeat up here.
		String[] repeated = sql::repeated_fields{Whole}();
		assert(repeated.len == 0, "No field of Whole repeats a column, but %d were listed", repeated.len);

		// A struct that holds a struct whose fields it repeats: both ask for the
		// same columns, and both would get their values.
		String[] twice = sql::repeated_fields{Twice}();
		assert(twice.len == 2 && twice[0] == "id" && twice[1] == "name",
			"The repeated columns of Twice should be id and name, %d were listed", twice.len);
		free_strings(twice);

		// With the part tagged not to be read, nothing repeats.
		String[] once = sql::repeated_fields{Once}();
		assert(once.len == 0, "No field of Once repeats a column, but %d were listed", once.len);
	};
}

// A struct that holds a struct, and repeats two of its columns: the shape of a
// row that was meant to hold the result of a join next to its own columns.
struct Twice
{
	PublicPart part;
	long id;
	String name;
}

struct Once
{
	PublicPart part @SqlOmit;
	long id;
	String name;
}

// ---------------------------------------------------------------------------
// Arrays as lists
// ---------------------------------------------------------------------------

// Every element type an array can be read of, in a list by value and in a
// pointer to one, and a pointer to a slice.
struct Listed
{
	List{short} shorts;
	List{int} ints;
	List{long} longs;
	List{double} doubles;
	List{float} floats;
	List{bool} flags;
	List{String} texts;
	List{ZString} ztexts;
	List{DateTime} moments;
	List{TzDateTime} instants;
	List{Money} prices;
	List{Sku} codes;

	List{int}* p_ints;
	List{long}* p_longs;
	List{double}* p_doubles;
	List{bool}* p_flags;
	List{String}* p_texts;
	List{ZString}* p_ztexts;
	List{DateTime}* p_moments;
	List{TzDateTime}* p_instants;
	List{Sku}* p_codes;

	long[]* p_longs_slice;
	String[]* p_texts_slice;
}

// Asserts that a list by value was left initialized and empty by a NULL column.
macro void @assert_empty_list(#list, #name)
{
	assert((#list).is_initialized() && (#list).size == 0,
		"A NULL column should leave %s an initialized, empty list", #name);
}

// The same, for a pointer to a list and a pointer to a slice, which are left null.
macro void @assert_null_pointer(#pointer, #name)
{
	assert((#pointer) == null, "A NULL column should leave %s null", #name);
}

fn void test_lists_of_every_element_type() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();

		// The offset in the text of a timestamptz is the one of the session.
		conn.exec(`SET TIME ZONE 'UTC'`)!!;

		// Two rows: one with every array filled, and one with every array NULL.
		String cmd = `SELECT '{1,-2,3}'::smallint[] AS shorts, '{35,5986,5988}'::int[] AS ints, '{4,5}'::bigint[] AS longs,
			'{1.5,-2.25}'::float8[] AS doubles, '{0.5,0.25}'::float4[] AS floats, '{t,f,true,false}'::bool[] AS flags,
			'{"a b","c\"d","","NULL"}'::text[] AS texts, '{"one","two"}'::text[] AS ztexts,
			'{"2026-08-14 04:26:52","2026-12-01 00:00:00"}'::timestamp[] AS moments,
			'{"2026-01-05 10:20:30+00","2026-12-01T10:20:30Z"}'::timestamptz[] AS instants,
			'{1234,567}'::text[] AS prices, '{42,43}'::text[] AS codes,
			'{35,5986,5988}'::int[] AS p_ints, '{4,5}'::bigint[] AS p_longs, '{1.5,-2.25}'::float8[] AS p_doubles,
			'{t,f,true,false}'::bool[] AS p_flags, '{"a b","c\"d","","NULL"}'::text[] AS p_texts, '{"one","two"}'::text[] AS p_ztexts,
			'{"2026-08-14 04:26:52","2026-12-01 00:00:00"}'::timestamp[] AS p_moments,
			'{"2026-01-05 10:20:30+00","2026-12-01T10:20:30Z"}'::timestamptz[] AS p_instants, '{42,43}'::text[] AS p_codes,
			'{7,8}'::bigint[] AS p_longs_slice, '{"x","y"}'::text[] AS p_texts_slice
			UNION ALL
			SELECT NULL::smallint[], NULL::int[], NULL::bigint[], NULL::float8[], NULL::float4[], NULL::bool[],
			NULL::text[], NULL::text[], NULL::timestamp[], NULL::timestamptz[], NULL::text[], NULL::text[],
			NULL::int[], NULL::bigint[], NULL::float8[], NULL::bool[], NULL::text[], NULL::text[],
			NULL::timestamp[], NULL::timestamptz[], NULL::text[], NULL::bigint[], NULL::text[]`;
		List{Listed} rows = sql::query_rows{Listed}(conn, cmd)!!;
		assert(rows.len() == 2, "The query should return two rows, got %d", rows.len());

		// The lists by value.
		Listed row = rows[0];
		assert(row.shorts.size == 3 && row.shorts[0] == 1 && row.shorts[1] == -2 && row.shorts[2] == 3, "shorts is not {1,-2,3}");
		assert(row.ints.size == 3 && row.ints[0] == 35 && row.ints[1] == 5986 && row.ints[2] == 5988, "ints is not {35,5986,5988}");
		assert(row.longs.size == 2 && row.longs[0] == 4 && row.longs[1] == 5, "longs is not {4,5}");
		assert(row.doubles.size == 2 && row.doubles[0] == 1.5 && row.doubles[1] == -2.25, "doubles is not {1.5,-2.25}");
		assert(row.floats.size == 2 && row.floats[0] == 0.5 && row.floats[1] == 0.25, "floats is not {0.5,0.25}");
		assert(row.flags.size == 4 && row.flags[0] && !row.flags[1] && row.flags[2] && !row.flags[3], "flags is not {t,f,true,false}");
		assert(row.texts.size == 4 && row.texts[0] == "a b" && row.texts[1] == "c\"d" && row.texts[2] == "" && row.texts[3] == "NULL",
			"texts should hold four strings, holds %d", (long)row.texts.size);
		assert(row.ztexts.size == 2 && row.ztexts[0].str_view() == "one" && row.ztexts[1].str_view() == "two", "ztexts should hold one and two");
		// Instants in microseconds since the epoch.
		assert(row.moments.size == 2 && row.moments[0].time == (Time)1786681612000000 && row.moments[1].time == (Time)1796083200000000,
			"moments should be two instants, the second is %d", (long)row.moments[1].time);
		assert(row.instants.size == 2 && row.instants[0].time == (Time)1767608430000000 && row.instants[1].time == (Time)1796120430000000
			&& row.instants[0].gmt_offset == 0 && row.instants[1].gmt_offset == 0,
			"instants should be two instants in UTC, the first is %d", (long)row.instants[0].time);
		// Read by their own decode.
		assert(row.prices.size == 2 && row.prices[0].cents == 1234 && row.prices[1].cents == 567, "prices should hold 1234 and 567");
		assert(row.codes.size == 2 && row.codes[0] == (Sku)42 && row.codes[1] == (Sku)43, "codes should hold 42 and 43");

		// The pointers to lists: each one a list of its own.
		assert(row.p_ints != null && (*row.p_ints).size == 3 && (*row.p_ints)[0] == 35 && (*row.p_ints)[2] == 5988, "p_ints is not {35,5986,5988}");
		assert(row.p_longs != null && (*row.p_longs).size == 2 && (*row.p_longs)[0] == 4 && (*row.p_longs)[1] == 5, "p_longs is not {4,5}");
		assert(row.p_doubles != null && (*row.p_doubles).size == 2 && (*row.p_doubles)[0] == 1.5 && (*row.p_doubles)[1] == -2.25, "p_doubles is not {1.5,-2.25}");
		assert(row.p_flags != null && (*row.p_flags).size == 4 && (*row.p_flags)[0] && !(*row.p_flags)[1] && (*row.p_flags)[2] && !(*row.p_flags)[3],
			"p_flags is not {t,f,true,false}");
		assert(row.p_texts != null && (*row.p_texts).size == 4 && (*row.p_texts)[0] == "a b" && (*row.p_texts)[1] == "c\"d"
			&& (*row.p_texts)[2] == "" && (*row.p_texts)[3] == "NULL",
			"p_texts should hold four strings, holds %d", (long)(*row.p_texts).size);
		assert(row.p_ztexts != null && (*row.p_ztexts).size == 2 && (*row.p_ztexts)[0].str_view() == "one" && (*row.p_ztexts)[1].str_view() == "two",
			"p_ztexts should hold one and two");
		assert(row.p_moments != null && (*row.p_moments).size == 2 && (*row.p_moments)[0].time == (Time)1786681612000000,
			"p_moments should be two instants, the first is %d", (long)(*row.p_moments)[0].time);
		assert(row.p_instants != null && (*row.p_instants).size == 2 && (*row.p_instants)[1].time == (Time)1796120430000000
			&& (*row.p_instants)[1].gmt_offset == 0,
			"p_instants should be two instants in UTC, the second is %d", (long)(*row.p_instants)[1].time);
		assert(row.p_codes != null && (*row.p_codes).size == 2 && (*row.p_codes)[0] == (Sku)42 && (*row.p_codes)[1] == (Sku)43, "p_codes should hold 42 and 43");

		// The pointers to slices: each one a slice of its own.
		assert(row.p_longs_slice != null && (*row.p_longs_slice).len == 2 && (*row.p_longs_slice)[0] == 7 && (*row.p_longs_slice)[1] == 8,
			"p_longs_slice is not {7,8}");
		assert(row.p_texts_slice != null && (*row.p_texts_slice).len == 2 && (*row.p_texts_slice)[0] == "x" && (*row.p_texts_slice)[1] == "y",
			"p_texts_slice is not {x,y}");

		// A NULL column leaves a list by value initialized and empty, and a pointer null.
		Listed none = rows[1];
		@assert_empty_list(none.shorts, "shorts");
		@assert_empty_list(none.ints, "ints");
		@assert_empty_list(none.longs, "longs");
		@assert_empty_list(none.doubles, "doubles");
		@assert_empty_list(none.floats, "floats");
		@assert_empty_list(none.flags, "flags");
		@assert_empty_list(none.texts, "texts");
		@assert_empty_list(none.ztexts, "ztexts");
		@assert_empty_list(none.moments, "moments");
		@assert_empty_list(none.instants, "instants");
		@assert_empty_list(none.prices, "prices");
		@assert_empty_list(none.codes, "codes");
		@assert_null_pointer(none.p_ints, "p_ints");
		@assert_null_pointer(none.p_longs, "p_longs");
		@assert_null_pointer(none.p_doubles, "p_doubles");
		@assert_null_pointer(none.p_flags, "p_flags");
		@assert_null_pointer(none.p_texts, "p_texts");
		@assert_null_pointer(none.p_ztexts, "p_ztexts");
		@assert_null_pointer(none.p_moments, "p_moments");
		@assert_null_pointer(none.p_instants, "p_instants");
		@assert_null_pointer(none.p_codes, "p_codes");
		@assert_null_pointer(none.p_longs_slice, "p_longs_slice");
		@assert_null_pointer(none.p_texts_slice, "p_texts_slice");

		// The release frees the strings of the lists, the storage of every list,
		// the lists behind pointers, and the slices behind pointers.
		foreach (&scanned : rows)
		{
			sql::@free_scanned(scanned);
		}
		rows.free();
	};
}

// A list next to columns that have the names of the fields of a `List` itself.
struct Sized
{
	List{long} numbers;
}

fn void test_scan_row_does_not_enter_a_list() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();

		// A List is a struct with the fields size, capacity, allocator and
		// entries. It is an array of one column, and not entered like a struct
		// that holds columns of its own: were it, the column size would write
		// its 99 into the list, and the text of entries into its storage.
		Result res = conn.query(`SELECT '{4,5}'::bigint[] AS numbers, 99::bigint AS size, 16::bigint AS capacity, 'x'::text AS entries`)!!;
		defer res.close();
		assert(res.next(), "Expected at least one row, got none");

		Sized row;
		sql::scan_row{Sized}(res, &row)!!;
		assert(row.numbers.size == 2 && row.numbers[0] == 4 && row.numbers[1] == 5, "numbers should hold 4 and 5, holds %d", (long)row.numbers.size);
		assert(row.numbers.capacity >= row.numbers.size && row.numbers.capacity != 99,
			"The column size should not have been written into the list, whose capacity is %d", (long)row.numbers.capacity);

		// The fields of the List are not fields of the row: the columns are not read.
		String[] unread = sql::unread_columns{Sized}(res);
		assert(unread.len == 3 && unread[0] == "size" && unread[1] == "capacity" && unread[2] == "entries",
			"The unread columns should be size, capacity and entries, %d were listed", unread.len);
		free_strings(unread);

		// And they do not count as fields that read a column.
		String[] repeated = sql::repeated_fields{Sized}();
		assert(repeated.len == 0, "No field of Sized repeats a column, but %d were listed", repeated.len);

		sql::@free_scanned(row);
	};
}

// A list that was read into is read into again: it holds the elements of the
// last read only, and the ones of the read before are released.
struct Refilled
{
	long id;
	List{long} numbers;
	List{String}* names;
}

fn void test_scan_row_refills_a_list() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();

		Result res = conn.query(`SELECT 1::bigint AS id, '{4,5}'::bigint[] AS numbers, '{"one","two"}'::text[] AS names
			UNION ALL SELECT 2::bigint, '{6}'::bigint[], '{"three"}'::text[]`)!!;
		defer res.close();

		Refilled row;
		assert(res.next(), "Expected the first row, got none");
		sql::scan_row{Refilled}(res, &row)!!;
		assert(row.id == 1 && row.numbers.size == 2 && row.numbers[0] == 4 && row.numbers[1] == 5, "The first read should hold 4 and 5");
		assert(row.names != null && (*row.names).size == 2 && (*row.names)[0] == "one" && (*row.names)[1] == "two", "The first read should hold one and two");

		// The second row goes into the same struct: the list keeps its storage,
		// and the pointer its list.
		List{String}* list = row.names;
		assert(res.next(), "Expected the second row, got none");
		sql::scan_row{Refilled}(res, &row)!!;
		assert(row.id == 2, "id should be 2, was %d", row.id);
		assert(row.numbers.size == 1 && row.numbers[0] == 6, "The second read should hold 6 alone, holds %d", (long)row.numbers.size);
		assert(row.names == list, "The list behind the pointer should be the one of the first read");
		assert((*row.names).size == 1 && (*row.names)[0] == "three", "The second read should hold three alone, holds %d", (long)(*row.names).size);

		sql::@free_scanned(row);
	};
}

// Fields that no read can fill, holding what the test put in them: the scan
// leaves them alone, and so does the release.
struct Unscanned
{
	long id;
	Plain* plain;
	PublicPart* part;
	List{Plain} plains;
	Plain[] plain_slice;
}

fn void test_free_scanned_leaves_what_it_cannot_read() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();

		Result res = conn.query(`SELECT 7::bigint AS id`)!!;
		defer res.close();
		assert(res.next(), "Expected at least one row, got none");

		// A pointer to a struct that is not entered, an array and a list of a
		// type without `decode`: none of them can be a column.
		Unscanned row;
		row.plain = mem::new(Plain);
		(*row.plain).value = 42;
		row.part = mem::new(PublicPart);
		(*row.part).name = "kept".copy(mem);
		row.plains.init(mem);
		row.plains.push((Plain){ .value = 1 });
		row.plain_slice = mem::new_array(Plain, 2);

		String[] unread = sql::unread_columns{Unscanned}(res);
		assert(unread.len == 0, "The id reads the only column, but %d were listed", unread.len);

		sql::scan_row{Unscanned}(res, &row)!!;
		assert(row.id == 7, "id should be 7, was %d", row.id);

		// What they hold is not there because of a read: the release leaves it.
		// Were it released, the frees below would free it a second time.
		sql::@free_scanned(row);
		assert((*row.plain).value == 42, "The value the pointer points at should be kept");
		assert((*row.part).name == "kept", "The string of the struct the pointer points at should be kept");
		assert(row.plains.size == 1 && row.plains[0].value == 1, "The list should be kept with its element");
		assert(row.plain_slice.len == 2, "The slice should be kept with its two elements");

		// The test owns them, and releases them itself.
		mem::free((*row.part).name.ptr);
		mem::free(row.part);
		mem::free(row.plain);
		row.plains.free();
		mem::free(row.plain_slice.ptr);
	};
}

// ---------------------------------------------------------------------------
// Arrays of types with their own decode
// ---------------------------------------------------------------------------

// A number that refuses, with a fault, a text that is not one, and keeps
// nothing but the number.
typedef Refusing = long;

fn void? Refusing.decode(&self, String raw_value) @dynamic
{
	long? value = raw_value.to_long();
	if (catch err = value)
	{
		// The fault of a text that is not a value of the type.
		return sql::PARSE_ERROR~;
	}
	*self = (Refusing)value;
}

// A number of cents whose decode keeps a copy of its text as well. The copy
// is the type's own to release: the library releases none of what a `decode`
// kept.
struct Kept
{
	long cents;
	String text;
}

fn void? Kept.decode(&self, String raw_value) @dynamic
{
	long? cents = raw_value.to_long();
	if (catch err = cents)
	{
		return err~;
	}
	self.cents = cents;
	self.text = raw_value.copy(mem);
}

// Arrays of the two, as a list and as a slice.
struct Decoded
{
	List{Refusing} refusings;
	Refusing[] more_refusings;
	List{Kept} kepts;
	Kept[] more_kepts;
}

fn void test_arrays_of_decoded_types() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();

		// The decode runs once for every element that is kept. Were it run
		// by the check of the array as well, the copy of every Kept would be
		// left with no one to release it, and MEMCHECK would fail the test.
		Result res = conn.query(`SELECT '{1,42}'::text[] AS refusings, '{7,8}'::text[] AS more_refusings,
			'{1234,567}'::text[] AS kepts, '{9,10}'::text[] AS more_kepts`)!!;
		defer res.close();
		assert(res.next(), "Expected at least one row, got none");

		Decoded row;
		sql::scan_row{Decoded}(res, &row)!!;
		assert(row.refusings.size == 2 && row.refusings[0] == (Refusing)1 && row.refusings[1] == (Refusing)42, "refusings is not {1,42}");
		assert(row.more_refusings.len == 2 && row.more_refusings[0] == (Refusing)7 && row.more_refusings[1] == (Refusing)8, "more_refusings is not {7,8}");
		assert(row.kepts.size == 2 && row.kepts[0].cents == 1234 && row.kepts[0].text == "1234"
			&& row.kepts[1].cents == 567 && row.kepts[1].text == "567",
			"kepts should hold 1234 and 567 with their texts");
		assert(row.more_kepts.len == 2 && row.more_kepts[0].cents == 9 && row.more_kepts[0].text == "9"
			&& row.more_kepts[1].cents == 10 && row.more_kepts[1].text == "10",
			"more_kepts should hold 9 and 10 with their texts");

		// What the decode kept is released by the type's own means, here by
		// the test. The storage is released by the library.
		foreach (&kept : row.kepts)
		{
			mem::free(kept.text.ptr);
		}
		foreach (&kept : row.more_kepts)
		{
			mem::free(kept.text.ptr);
		}
		sql::@free_scanned(row);

		// An element that the decode refuses refuses the whole array, in a
		// list as in a slice, with the text of an element between quotes as
		// well. The arrays read before are not kept, and nothing is leaked:
		// Refusing keeps nothing. The fault is the one the decode answered.
		String[] damaged = { "{1,x}", "{x}", "{1,\"x\"}" };
		foreach (text : damaged)
		{
			Result bad = conn.query(`SELECT $1::text[] AS refusings, $2::text[] AS more_refusings`, text, text)!!;
			assert(bad.next(), "Expected a row for '%s', got none", text);
			Decoded refused;
			if (catch err = sql::scan_row{Decoded}(bad, &refused))
			{
				assert(err == sql::PARSE_ERROR, "Expected PARSE_ERROR for '%s', got %s", text, err);
			}
			else
			{
				assert(false, "'%s' has an element that the decode refuses, but was read as %d elements", text, refused.more_refusings.len);
			}
			assert(refused.refusings.size == 0 && refused.more_refusings.len == 0, "A refused array should leave the field empty");
			sql::@free_scanned(refused);
			bad.close();
		}
	};
}
