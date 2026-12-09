// Tests of the Maybe members against SQLite: a Maybe that holds a value binds
// it through bind_the_value, an absent Maybe binds a SQL NULL, and a NULL
// column reads back absent through the reflection.
module maybeparamstest @feat(!NO_SQLITE);

import std::collections::maybe;
import sql;
import maybe_c3;

struct MaybeRow
{
	Maybe{String} note;
	Maybe{String} missing;
	Maybe{long} whole;
	Maybe{double} price;
}

fn void test_the_maybe_members_bind_and_read_over_sqlite() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("sqlite", ":memory:")!!;
		defer conn.close();

		MaybeRow args = { };
		maybe_c3::set_the_value(&args.note, "a note");
		maybe_c3::set_the_value(&args.whole, 42);
		maybe_c3::set_the_value(&args.price, 12.5);

		MaybeRow row = sql::query_row_in{MaybeRow}(tmem, conn, `SELECT ? AS note, ? AS missing, ? AS whole, ? AS price`,
			maybe_c3::bind_the_value(&args.note), maybe_c3::bind_the_value(&args.missing), maybe_c3::bind_the_value(&args.whole), maybe_c3::bind_the_value(&args.price))!!;

		assert(maybe_c3::get_the_value(row.note) == "a note", "a present Maybe binds the text it holds");
		assert(maybe_c3::get_the_value(row.missing) == "", "an absent Maybe binds NULL and reads back absent");
		assert(maybe_c3::get_the_value(row.whole) == 42, "a present Maybe binds the whole number it holds");
		assert(maybe_c3::get_the_value(row.price) == 12.5, "a present Maybe binds the price it holds");
	};
}

fn void test_the_null_columns_read_back_absent() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("sqlite", ":memory:")!!;
		defer conn.close();

		MaybeRow row = sql::query_row_in{MaybeRow}(tmem, conn, `SELECT 'kept' AS note, NULL AS missing, NULL AS whole, 3.25 AS price`)!!;

		assert(maybe_c3::get_the_value(row.note) == "kept", "a text column reads as it is");
		assert(maybe_c3::get_the_value(row.missing) == "", "a NULL text column reads absent");
		assert(maybe_c3::get_the_value(row.whole) == 0, "a NULL number column reads absent");
		assert(maybe_c3::get_the_value(row.price) == 3.25, "a filled number column reads present");
	};
}
