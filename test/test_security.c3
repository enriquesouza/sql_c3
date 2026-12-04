// Attacks on the library: values and calls meant to make it crash, leak, hang,
// truncate silently or return a wrong value. Each test fails on the first one
// that does.
module sectest @feat(!NO_PQ);

import std::time;
import std::collections::list;
import sql;
import testconfig;

fn String connection_string()
{
	return testconfig::connection_string("SQL_C3_TEST_PG", "postgres://postgres@localhost/postgres");
}

// A statement with one parameter, whose answer is the parameter itself.
const String ECHO = `SELECT $1::text AS value`;

struct Id
{
	long id;
}

struct Value
{
	String value;
}

fn void test_parameters_cannot_inject_sql() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();
		conn.exec(`CREATE TEMPORARY TABLE sec_keep (id bigint PRIMARY KEY, note text)`)!!;
		conn.exec(`INSERT INTO sec_keep VALUES (1, 'kept')`)!!;

		String[] payloads = {
			`x'; DROP TABLE sec_keep; --`,
			`x'; UPDATE sec_keep SET note = 'changed'; --`,
			`x'; SELECT pg_sleep(5); --`,
			`$1`,
			`$2, $3`,
			`'; DELETE FROM sec_keep; --`,
			`"); DROP TABLE sec_keep; --`,
			"x' OR '1'='1",
			`\\`,
			`'; SELECT 1; SELECT 2; --`,
		};
		foreach (payload : payloads)
		{
			// The value comes back whole, and the table is still there.
			Value echoed = sql::query_row{Value}(conn, ECHO, payload)!!;
			assert(echoed.value == payload, "The payload came back as '%s'", echoed.value);
			sql::@free_scanned(echoed);

			Id kept = sql::query_row{Id}(conn, `SELECT count(*) AS id FROM sec_keep WHERE note = 'kept'`)!!;
			assert(kept.id == 1, "The payload '%s' changed the table", payload);
			if (catch err = conn.exec(`SELECT 1 FROM sec_keep LIMIT 0`))
			{
				assert(false, "The table is gone after '%s': %s", payload, err);
			}
		}
	};
}

fn void test_zero_byte_in_a_parameter_is_refused() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();

		// The text has four characters, the second of them a zero byte. libpq
		// would cut it after the first, and "a" would be stored without anyone
		// noticing: the parameter is refused instead.
		if (catch err = conn.query(ECHO, "a\0b\x7f"))
		{
			assert(err == sql::PARAM_BINDING_FAILED, "Expected PARAM_BINDING_FAILED, got %s", err);
		}
		else
		{
			assert(false, "A parameter with a zero byte should be refused");
		}

		// A text that merely ends like one is not affected.
		Value whole = sql::query_row{Value}(conn, ECHO, "a b")!!;
		assert(whole.value == "a b", "The text came back as '%s'", whole.value);
		sql::@free_scanned(whole);
	};
}

fn void test_scanning_outside_the_result_is_refused() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();
		Result res = conn.query(`SELECT 1::bigint AS a`)!!;
		defer res.close();

		long value;
		// Before the first row.
		if (catch err = res.scan_field(0, &value))
		{
			assert(err == sql::ILLEGAL_COLUMN_ACCESS, "Expected ILLEGAL_COLUMN_ACCESS before the first row, got %s", err);
		}
		else
		{
			assert(false, "Scanning before the first row should be refused");
		}

		assert(res.next(), "Expected a row");
		res.scan_field(0, &value)!!;
		assert(value == 1, "The value should be 1, was %d", value);

		// A column the result does not have, and a negative one.
		sz[] bad_columns = { 1, 1000000, (sz)-1 };
		foreach (bad : bad_columns)
		{
			if (catch err = res.scan_field(bad, &value))
			{
				assert(err == sql::ILLEGAL_COLUMN_ACCESS, "Expected ILLEGAL_COLUMN_ACCESS on column %d, got %s", (long)bad, err);
			}
			else
			{
				assert(false, "Scanning column %d should be refused", (long)bad);
			}
		}

		// Past the last row.
		assert(!res.next(), "There is only one row");
		if (catch err = res.scan_field(0, &value))
		{
			assert(err == sql::ILLEGAL_COLUMN_ACCESS, "Expected ILLEGAL_COLUMN_ACCESS past the last row, got %s", err);
		}
		else
		{
			assert(false, "Scanning past the last row should be refused");
		}
	};
}

// A text of `length` characters made of the first characters of `pattern`.
fn String hostile(char[] buffer, String pattern)
{
	for (sz i = 0; i < buffer.len; i++)
	{
		buffer[i] = pattern[i % pattern.len];
	}
	return (String)buffer[..];
}

fn void test_hostile_column_text_is_refused_at_once() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		char[] big = mem::new_array(char, 1048576);
		defer mem::free(big.ptr);

		// The same text through the driver: a PARSE_ERROR for each, quickly.
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();
		String[] patterns = { "{", "{{{{", "{,,,,", ",,,,,", `""""""`, "2026-02-30 00:00:00 ", "99999999999999999999" };
		foreach (pattern : patterns)
		{
			String text = hostile(big, pattern);
			Result res = conn.query(`SELECT $1::text AS a, $1::text AS b`, text)!!;
			defer res.close();
			assert(res.next(), "Expected a row");

			Time started = time::now();
			long number;
			if (catch err = res.scan_field(0, &number))
			{
				assert(err == sql::PARSE_ERROR, "Expected PARSE_ERROR, got %s", err);
			}
			else
			{
				assert(false, "The text starting with '%s' should not be a number", pattern);
			}
			int[] numbers;
			if (catch err = res.scan_field(1, &numbers))
			{
				assert(err == sql::PARSE_ERROR, "Expected PARSE_ERROR, got %s", err);
			}
			else
			{
				assert(false, "The text starting with '%s' should not be an array", pattern);
			}
			// A megabyte of commas asks for a million and a half bytes of
			// pointers, which is what would be allocated before checking the
			// text. Nothing of the sort is spent: it is refused in the walk.
			Duration spent = time::now() - started;
			assert((long)spent < 2 * (long)time::SEC, "A megabyte starting with '%s' took %d us to be refused", pattern, (long)spent);
		}
	};
}
