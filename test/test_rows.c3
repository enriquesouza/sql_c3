// Tests of `collect_rows`: the answer in one block of memory the library
// owns, which one call to `free` releases — against the same read on the
// heap, against a command that fails, and with the rows outliving the
// connection they were read on.
module rowstest @feat(!NO_PQ);

import std::collections::list;
import sql;
import testconfig;

// The row both readers scan: a number the server made, and a text it built.
struct Collected
{
	long id;
	String note;
}

fn String connection_string()
{
	return testconfig::connection_string("SQL_C3_TEST_PG", "postgres://postgres@localhost/postgres");
}

const String MAKE_FIVE = `SELECT g AS id, 'row ' || g AS note FROM generate_series(1, 5) AS g`;

// A connection to the test database; the test that opens it closes it.
fn sql::Connection? open()
{
	return sql::open("postgres", connection_string());
}

fn void test_answer_size_counts_the_whole_answer() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection? made = open();
		if (catch err = made)
		{
			assert(false, "sql::open failed: %s", err);
		}
		sql::Connection conn = made;
		defer conn.close();

		// PostgreSQL has the whole answer in the client when the query
		// returns, so the size is known before any row is read — that is
		// what `collect_rows` uses to make one block for the answer.
		Result? queried = conn.query(MAKE_FIVE);
		if (catch err = queried)
		{
			assert(false, "conn.query failed: %s", err);
		}
		Result res = queried;
		defer res.close();

		sql::AnswerSize answer = res.answer_size()!!;
		assert(answer.rows == 5, "The answer has 5 rows, and the size says %d", answer.rows);
		// The text of the ten values: '1'..'5' and 'row 1'..'row 5'.
		assert(answer.bytes == 30, "The text of the ten values adds up to 30 bytes, and the size says %d", answer.bytes);

		// The size holds with the rows read: asking again changes nothing.
		while (res.next()) (void)0;
		sql::AnswerSize after = res.answer_size()!!;
		assert(after.rows == 5 && after.bytes == 30, "The size of the answer does not change with the rows read");
	};
}

fn void test_collect_rows_answers_the_same_values_as_the_heap() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection? made = open();
		if (catch err = made)
		{
			assert(false, "sql::open failed: %s", err);
		}
		sql::Connection conn = made;
		defer conn.close();

		// The same answer read twice: once into rows the caller frees one
		// by one, and once into a block the library made.
		List{Collected}? read = sql::query_rows{Collected}(conn, MAKE_FIVE);
		if (catch err = read)
		{
			assert(false, "sql::query_rows failed: %s", err);
		}
		List{Collected} heap_rows = read;

		sql::Rows{Collected}? collected = sql::collect_rows{Collected}(conn, MAKE_FIVE);
		if (catch err = collected)
		{
			assert(false, "sql::collect_rows failed: %s", err);
		}
		sql::Rows{Collected} block_rows = collected;

		assert(block_rows.len() == 5, "The block read %d rows, and the answer has 5", block_rows.len());
		assert(block_rows.len() == heap_rows.len(), "The heap read %d rows and the block %d", heap_rows.len(), block_rows.len());
		for (sz i = 0; i < block_rows.len(); i++)
		{
			assert(heap_rows[i].id == block_rows.items[i].id, "Row %d: the heap read id %d and the block %d",
				i, heap_rows[i].id, block_rows.items[i].id);
			assert(heap_rows[i].note == block_rows.items[i].note, "Row %d: the heap read note '%s' and the block '%s'",
				i, heap_rows[i].note, block_rows.items[i].note);
		}

		// The heap rows are released one by one, the block with one call.
		for (sz i = 0; i < heap_rows.len(); i++)
		{
			sql::@free_scanned(&heap_rows[i]);
		}
		heap_rows.free();
		block_rows.free();
	};
}

fn void test_collect_rows_failed_command_keeps_nothing() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection? made = open();
		if (catch err = made)
		{
			assert(false, "sql::open failed: %s", err);
		}
		sql::Connection conn = made;
		defer conn.close();

		sql::Rows{Collected}? collected = sql::collect_rows{Collected}(conn, `SELECT id FROM no_such_table_at_all`);
		if (catch err = collected)
		{
			assert(err == sql::COMMAND_FAILED, "A command against a table that does not exist should answer COMMAND_FAILED, got %s", err);
		}
		else
		{
			assert(false, "A command against a table that does not exist should have failed");
		}

		// Nothing is kept: the block was released on the way out, which the
		// leak check of this scope sees.
	};
}

fn void test_rows_stay_valid_after_the_connection_is_closed() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		// The block is not the connection's: the rows outlive it.
		sql::Connection? made = open();
		if (catch err = made)
		{
			assert(false, "sql::open failed: %s", err);
		}
		sql::Connection conn = made;

		sql::Rows{Collected}? collected = sql::collect_rows{Collected}(conn, MAKE_FIVE);
		if (catch err = collected)
		{
			conn.close();
			assert(false, "sql::collect_rows failed: %s", err);
		}
		sql::Rows{Collected} rows = collected;
		conn.close();

		assert(rows.len() == 5, "The block holds %d rows, and the answer has 5", rows.len());
		long sum = 0;
		foreach (&row : rows.items)
		{
			sum += row.id;
		}
		assert(sum == 15, "The rows read after the connection closed add up to %d, not 15", sum);

		// One call releases them, the strings the server built, the list and
		// the block: the leak check of this scope sees nothing left.
		rows.free();
	};
}
