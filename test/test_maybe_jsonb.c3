// Tests of the Maybe arm of the JSONB-cell reflection: a Maybe of a struct
// tagged @SqlJsonb reads a NULL jsonb cell as absent and a filled one present,
// parsed inside the reflection.
module maybejsonbtest @feat(!NO_PQ);

import std::collections::maybe;
import sql;
import maybe_c3;
import testconfig;

fn String connection_string()
{
	return testconfig::connection_string("SQL_C3_TEST_PG", "postgres://postgres@localhost/postgres");
}

struct MaybeDoc
{
	long count;
	String label;
}

struct MaybeJsonbRow
{
	long id;
	Maybe{MaybeDoc} doc @SqlJsonb;
}

fn void test_the_maybe_jsonb_reads_absent_and_present() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("postgres", connection_string())!!;
		defer conn.close();

		MaybeJsonbRow row = sql::query_row_in{MaybeJsonbRow}(tmem, conn,
			`SELECT 7 AS id, '{"count":3,"label":"três"}'::jsonb AS doc`)!!;
		assert(maybe_c3::get_the_value(row.doc).count == 3, "a filled jsonb cell reads present and parsed");
		assert(maybe_c3::get_the_value(row.doc).label == "três", "the parsed jsonb keeps its text");

		MaybeJsonbRow empty_row = sql::query_row_in{MaybeJsonbRow}(tmem, conn,
			`SELECT 8 AS id, NULL::jsonb AS doc`)!!;
		assert(maybe_c3::get_the_value(empty_row.doc).count == 0, "a NULL jsonb cell reads absent");
	};
}
