// Tests of the pointer parameters against SQLite: a pointer that is not null
// binds the value it points to, and a null pointer binds a SQL NULL.
module sqlitepointertest @feat(!NO_SQLITE);

import sql;

struct PointedRow
{
	String note;
	String* missing;
	long whole;
}

fn void test_sqlite_pointer_parameters_bind_the_value_they_point_to() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = sql::open("sqlite", ":memory:")!!;
		defer conn.close();

		String note = "a note";
		String* no_note = null;
		long whole = 42;
		PointedRow row = sql::query_row_in{PointedRow}(tmem, conn, `SELECT ? AS note, ? AS missing, ? AS whole`, &note, no_note, &whole)!!;

		assert(row.note == "a note", "A String* parameter binds the text it points to, and not its address");
		assert(row.missing == null, "A null String* parameter binds NULL");
		assert(row.whole == 42, "A long* parameter binds the number it points to");
	};
}
