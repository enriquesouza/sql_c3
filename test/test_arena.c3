// Tests of reading rows into an arena: `query_rows_in`, `query_row_in` and
// `scan_row_in` with the temp allocator, which releases every row at once,
// next to the same reads on the heap, and the view of a column's text that
// they read through.
//
// Each test fails on the first call that answers a wrong value, that leaks,
// or that allocates on the heap where it should not.
module arenatest @feat(!NO_PQ);

import std::io;
import std::time;
import std::collections::list;
import std::collections::maybe;
import sql;
import testconfig;
import decodetypes;

fn String connection_string()
{
	return testconfig::connection_string("SQL_C3_TEST_PG", "postgres://postgres@localhost/postgres");
}

// ---------------------------------------------------------------------------
// An allocator that counts its calls
//
// It forwards every call to another allocator, and counts them. Set over the
// heap, it counts the allocations of a read; set under a pool, it counts what
// the pool takes from the heap; set over a pool, it counts what a read asks
// of the pool.
// ---------------------------------------------------------------------------

struct CountingAllocator (Allocator)
{
	Allocator inner;
	sz acquires;
	sz resizes;
	sz releases;
}

fn void*? CountingAllocator.acquire(&self, sz size, AllocInitType init_type, sz alignment) @dynamic
{
	self.acquires++;
	return self.inner.acquire(size, init_type, alignment);
}

fn void*? CountingAllocator.resize(&self, void* old_pointer, sz size, sz alignment) @dynamic
{
	self.resizes++;
	return self.inner.resize(old_pointer, size, alignment);
}

fn void CountingAllocator.release(&self, void* old_pointer, bool aligned) @dynamic
{
	self.releases++;
	self.inner.release(old_pointer, aligned);
}

// ---------------------------------------------------------------------------
// A pool that is current as `tmem`
//
// This is what `mem::@pool_init` does, which a test cannot call: the test
// runner keeps a temp allocator open for every test, and `@pool_init` refuses
// to make one where one exists. This makes a pool of `size` bytes, backed by
// `backing`, the temp allocator of the body, and releases everything in it,
// and the pool itself, at the end of the body.
// ---------------------------------------------------------------------------

macro void @a_pool(Allocator backing, sz size; @body())
{
	TempAllocator*? made = allocators::new_temp_allocator(backing, size);
	if (catch err = made) { unreachable("allocators::new_temp_allocator failed: %s", err); }
	Allocator pool = made;
	Allocator outer = allocators::current_temp;
	allocators::current_temp = pool;
	defer
	{
		allocators::current_temp = outer;
		((TempAllocator*)pool.ptr).free();
	}
	@body();
}

// ---------------------------------------------------------------------------
// The same row from the heap and from a pool
// ---------------------------------------------------------------------------

// A struct inside the row, whose fields are columns of their own.
struct Owner
{
	long owner_id;
	String email;
	String* note;
}

// A field of every shape a read fills, and one that no read can fill.
struct Whole
{
	long id;
	String title;
	String* description;
	double* price;
	DateTime created_at;
	TzDateTime* seen_at;
	int[] nums;
	String[] tags;
	List{long} numbers;
	List{String}* names;
	Owner owner;

	// Not a column: left untouched by a read, and by a release.
	int page;
}

// The command of the row: every column filled, then every nullable one NULL.
// The arrays are bound as their text, which the server parses.
const String WHOLE_ROW = `SELECT 7::bigint AS id, $1::text AS title, $2::text AS description, $3::numeric AS price,
	'2026-08-14 04:26:52.033561'::timestamp AS created_at, '2026-08-14 04:26:52.033561-03'::timestamptz AS seen_at,
	$4::int[] AS nums, $5::text[] AS tags, $6::bigint[] AS numbers, $7::text[] AS names,
	11::bigint AS owner_id, 'ada@example.org'::text AS email, 'a note'::text AS note
	UNION ALL
	SELECT 8, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL`;

const String WHOLE_TITLE = "Blue Widget № 7, Café Crème - Lisbon";
const String WHOLE_DESCRIPTION = "A sturdy blue widget with a crème finish, sold at the café on Augusta Street, one of the busiest streets of Lisbon (Baixa district).";

// True when the two values behind the pointers are both absent, or both
// present and equal.
fn bool same_pointers(Pointed* a, Pointed* b) <Pointed>
{
	if (a == null || b == null) return a == null && b == null;
	return *a == *b;
}

// True when the two arrays hold the same elements in the same order.
fn bool same_slice(Element[] a, Element[] b) <Element>
{
	if (a.len != b.len) return false;
	foreach (i, value : a)
	{
		if (!(value == b[i])) return false;
	}
	return true;
}

// True when the two lists hold the same elements in the same order.
fn bool same_list(List{Listed}* a, List{Listed}* b) <Listed>
{
	if (a.size != b.size) return false;
	for (sz i = 0; i < a.size; i++)
	{
		// The lists are behind pointers, where [] would index the pointer.
		if (!((*a)[i] == (*b)[i])) return false;
	}
	return true;
}

// The same, for two lists behind pointers.
fn bool same_lists(List{Listed}* a, List{Listed}* b) <Listed>
{
	if (a == null || b == null) return a == null && b == null;
	return same_list{Listed}(a, b);
}

<*
	True when the two rows hold the same in every field that a read fills:
	by value, behind a pointer, in an array and in a list.

	@param differing : "Receives the name of the first field that differs"
*>
fn bool same_whole(Whole* a, Whole* b, String* differing)
{
	if (a.id != b.id) { *differing = "id"; return false; }
	if (a.title != b.title) { *differing = "title"; return false; }
	if (!same_pointers{String}(a.description, b.description)) { *differing = "description"; return false; }
	if (!same_pointers{double}(a.price, b.price)) { *differing = "price"; return false; }
	if (a.created_at != b.created_at) { *differing = "created_at"; return false; }
	if (!same_pointers{TzDateTime}(a.seen_at, b.seen_at)) { *differing = "seen_at"; return false; }
	if (!same_slice{int}(a.nums, b.nums)) { *differing = "nums"; return false; }
	if (!same_slice{String}(a.tags, b.tags)) { *differing = "tags"; return false; }
	if (!same_list{long}(&a.numbers, &b.numbers)) { *differing = "numbers"; return false; }
	if (!same_lists{String}(a.names, b.names)) { *differing = "names"; return false; }
	if (a.owner.owner_id != b.owner.owner_id) { *differing = "owner.owner_id"; return false; }
	if (a.owner.email != b.owner.email) { *differing = "owner.email"; return false; }
	if (!same_pointers{String}(a.owner.note, b.owner.note)) { *differing = "owner.note"; return false; }
	if (a.page != b.page) { *differing = "page"; return false; }
	return true;
}

// Asserts that `row` is the filled row of `WHOLE_ROW`.
macro void @assert_filled_row(#row)
{
	assert((#row).id == 7, "id should be 7, was %d", (#row).id);
	assert((#row).title == WHOLE_TITLE, "title is '%s'", (#row).title);
	assert((#row).description != null && *(#row).description == WHOLE_DESCRIPTION, "description is not the long text");
	assert((#row).price != null && *(#row).price == 2800.5, "price should be 2800.5, was %f", *(#row).price);
	// Instants, counted in microseconds since the epoch.
	assert((#row).created_at.time == (Time)1786681612033561, "created_at is %d", (long)(#row).created_at.time);
	assert((#row).seen_at != null && (*(#row).seen_at).time == (Time)1786692412033561 && (*(#row).seen_at).gmt_offset == -10800,
		"seen_at is %d with offset %d", (long)(*(#row).seen_at).time, (int)(*(#row).seen_at).gmt_offset);
	assert((#row).nums.len == 3 && (#row).nums[0] == 35 && (#row).nums[1] == 5986 && (#row).nums[2] == 5988, "nums is not {35,5986,5988}");
	assert((#row).tags.len == 4 && (#row).tags[0] == "a b" && (#row).tags[1] == "c\"d" && (#row).tags[2] == "e\\f" && (#row).tags[3] == "NULL",
		"tags should hold four strings, holds %d", (#row).tags.len);
	assert((#row).numbers.size == 2 && (#row).numbers[0] == 4 && (#row).numbers[1] == 5, "numbers should hold 4 and 5");
	assert((#row).names != null && (*(#row).names).size == 2 && (*(#row).names)[0] == "one" && (*(#row).names)[1] == "two",
		"names should hold one and two");
	assert((#row).owner.owner_id == 11 && (#row).owner.email == "ada@example.org", "owner should be 11 and ada@example.org");
	assert((#row).owner.note != null && *(#row).owner.note == "a note", "owner.note is not the note");
	assert((#row).page == 0, "page has no column, and was %d", (#row).page);
}

// Asserts that `row` is the row of `WHOLE_ROW` whose nullable columns are NULL.
macro void @assert_null_row(#row)
{
	assert((#row).id == 8, "id should be 8, was %d", (#row).id);
	assert((#row).description == null, "description is NULL, so the pointer should be null");
	assert((#row).price == null, "price is NULL, so the pointer should be null");
	assert((#row).seen_at == null, "seen_at is NULL, so the pointer should be null");
	assert((#row).nums.len == 0 && (#row).tags.len == 0, "A NULL array should leave the slices empty");
	// A NULL column leaves a list empty, and a pointer to a list null.
	assert((#row).numbers.is_initialized() && (#row).numbers.size == 0, "A NULL column should leave numbers an empty list");
	assert((#row).names == null, "names is NULL, so the pointer should be null");
	assert((#row).owner.note == null, "owner.note is NULL, so the pointer should be null");
	assert((#row).created_at.time == (Time)0, "A NULL timestamp should leave the zero value");
}

fn void test_both_paths_read_the_same_values() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection? opened = sql::open("postgres", connection_string());
		if (catch err = opened) { assert(false, "sql::open failed: %s", err); }
		sql::Connection conn = opened;
		defer conn.close();

		// The heap, as `query_rows` reads it.
		List{Whole}? made_heap = sql::query_rows_in{Whole}(mem, conn, WHOLE_ROW,
			WHOLE_TITLE, WHOLE_DESCRIPTION, "2800.5", "{35,5986,5988}", `{"a b","c\"d","e\\f","NULL"}`, "{4,5}", `{"one","two"}`);
		if (catch err = made_heap) { assert(false, "query_rows_in on the heap failed: %s", err); }
		List{Whole} heap = made_heap;
		assert(heap.len() == 2, "The query should return two rows, got %d", (long)heap.len());
		Whole filled = heap[0];
		@assert_filled_row(filled);
		Whole absent = heap[1];
		@assert_null_row(absent);

		// The pool: nothing here is released one string at a time, and
		// `@free_scanned` is not called. Everything read goes at the end of the scope.
@a_pool(mem, 256 * 1024)
		{
			List{Whole}? made_pooled = sql::query_rows_in{Whole}(tmem, conn, WHOLE_ROW,
				WHOLE_TITLE, WHOLE_DESCRIPTION, "2800.5", "{35,5986,5988}", `{"a b","c\"d","e\\f","NULL"}`, "{4,5}", `{"one","two"}`);
			if (catch err = made_pooled) { assert(false, "query_rows_in in the pool failed: %s", err); }
			List{Whole} pooled = made_pooled;
			assert(pooled.len() == 2, "The query should return two rows, got %d", (long)pooled.len());

			Whole pooled_filled = pooled[0];
			@assert_filled_row(pooled_filled);
			Whole pooled_absent = pooled[1];
			@assert_null_row(pooled_absent);

			// Every field of every row is the same in both.
			for (sz i = 0; i < heap.len(); i++)
			{
				Whole from_heap = heap[i];
				Whole from_pool = pooled[i];
				String differing = "";
				assert(same_whole(&from_heap, &from_pool, &differing),
					"Row %d differs between the heap and the pool at %s", (long)i, differing);
			}
		};

		// The rows of the heap outlived the pool, and are released as before.
		Whole kept = heap[0];
		assert(kept.title == WHOLE_TITLE && *kept.description == WHOLE_DESCRIPTION, "The heap rows should outlive the pool");
		foreach (&row : heap)
		{
			sql::@free_scanned(row);
		}
		heap.free();
	};
}

// A row read into the same struct again: a list keeps its storage, and the
// elements of the first read are not needed any more.
struct Refilled
{
	long id;
	List{long} numbers;
	List{String}* names;
}

fn void test_scan_row_in_a_pool() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection? opened = sql::open("postgres", connection_string());
		if (catch err = opened) { assert(false, "sql::open failed: %s", err); }
		sql::Connection conn = opened;
		defer conn.close();

		Result? made = conn.query(`SELECT 1::bigint AS id, '{4,5}'::bigint[] AS numbers, '{"one","two"}'::text[] AS names
			UNION ALL SELECT 2::bigint, '{6}'::bigint[], '{"three"}'::text[]`);
		if (catch err = made) { assert(false, "query failed: %s", err); }
		Result res = made;
		defer res.close();

@a_pool(mem, 64 * 1024)
		{
			Refilled row;
			assert(res.next(), "Expected the first row, got none");
			if (catch err = sql::scan_row_in{Refilled}(tmem, res, &row)) { assert(false, "scan_row_in failed: %s", err); }
			assert(row.id == 1 && row.numbers.size == 2 && row.numbers[0] == 4 && row.numbers[1] == 5, "The first read should hold 4 and 5");
			assert(row.names != null && (*row.names).size == 2 && (*row.names)[0] == "one" && (*row.names)[1] == "two", "The first read should hold one and two");

			// The second row goes into the same struct, in the same pool: the
			// strings of the first read stay in the pool until it goes.
			List{String}* list = row.names;
			assert(res.next(), "Expected the second row, got none");
			if (catch err = sql::scan_row_in{Refilled}(tmem, res, &row)) { assert(false, "scan_row_in failed: %s", err); }
			assert(row.id == 2, "id should be 2, was %d", row.id);
			assert(row.numbers.size == 1 && row.numbers[0] == 6, "The second read should hold 6 alone, holds %d", (long)row.numbers.size);
			assert(row.names == list, "The list behind the pointer should be the one of the first read");
			assert((*row.names).size == 1 && (*row.names)[0] == "three", "The second read should hold three alone, holds %s", (*row.names)[0]);
		};
	};
}

fn void test_query_row_in_a_pool() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection? opened = sql::open("postgres", connection_string());
		if (catch err = opened) { assert(false, "sql::open failed: %s", err); }
		sql::Connection conn = opened;
		defer conn.close();

		// On the heap, as `query_row` answers it: the caller releases the row.
		Owner? made = sql::query_row_in{Owner}(mem, conn, `SELECT 7::bigint AS owner_id, 'ada@example.org'::text AS email, NULL::text AS note`);
		if (catch err = made) { assert(false, "query_row_in on the heap failed: %s", err); }
		Owner owner = made;
		assert(owner.owner_id == 7 && owner.email == "ada@example.org" && owner.note == null, "The row of the heap is not the one queried");
		sql::@free_scanned(owner);

		// In a pool: the value behind the pointer is in the pool as well.
@a_pool(mem, 64 * 1024)
		{
			Owner? made_pooled = sql::query_row_in{Owner}(tmem, conn, `SELECT 7::bigint AS owner_id, 'ada@example.org'::text AS email, 'kept'::text AS note`);
			if (catch err = made_pooled) { assert(false, "query_row_in in the pool failed: %s", err); }
			Owner pooled = made_pooled;
			assert(pooled.owner_id == 7 && pooled.email == "ada@example.org", "The row of the pool is not the one queried");
			assert(pooled.note != null && *pooled.note == "kept", "The note behind the pointer should be kept");
		};

		// A result without a row is not a failed command, in a pool as on the heap.
@a_pool(mem, 64 * 1024)
		{
			if (catch err = sql::query_row_in{Owner}(tmem, conn, `SELECT 1::bigint AS owner_id WHERE false`))
			{
				assert(err == NOT_FOUND, "Expected NOT_FOUND, got %s", err);
			}
			else
			{
				assert(false, "A query without rows should not answer a row");
			}
		};
	};
}

// A row with a number and a text, for a read that fails half-way.
struct Labeled
{
	long id;
	String label;
}

// The 5000th row has a text where its number is due.
const String HALF_IS_NOT_A_NUMBER = `SELECT CASE WHEN n = 5000 THEN 'not a number' ELSE n::text END AS id, 'row ' || n AS label
	FROM generate_series(1, 10000) AS n`;

fn void test_a_read_that_fails_answers_its_fault_in_a_pool() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection? opened = sql::open("postgres", connection_string());
		if (catch err = opened) { assert(false, "sql::open failed: %s", err); }
		sql::Connection conn = opened;
		defer conn.close();

		// On the heap, the rows read before the faulty one are released.
		if (catch err = sql::query_rows{Labeled}(conn, HALF_IS_NOT_A_NUMBER))
		{
			assert(err == sql::PARSE_ERROR, "Expected PARSE_ERROR, got %s", err);
		}
		else
		{
			assert(false, "A row that is not a number should refuse the read");
		}

		// In a pool, the fault is the same. Nothing is released by hand, and
		// the rows read before the faulty one go with the pool.
@a_pool(mem, 4 * 1024 * 1024)
		{
			if (catch err = sql::query_rows_in{Labeled}(tmem, conn, HALF_IS_NOT_A_NUMBER))
			{
				assert(err == sql::PARSE_ERROR, "Expected PARSE_ERROR from the pool, got %s", err);
			}
			else
			{
				assert(false, "A row that is not a number should refuse the read from the pool");
			}
		};

		// The same row read at a time.
@a_pool(mem, 64 * 1024)
		{
			Result? made = conn.query(`SELECT 'not a number'::text AS id`);
			if (catch err = made) { assert(false, "query failed: %s", err); }
			Result res = made;
			defer res.close();
			assert(res.next(), "Expected a row, got none");
			Labeled refused;
			if (catch err = sql::scan_row_in{Labeled}(tmem, res, &refused))
			{
				assert(err == sql::PARSE_ERROR, "Expected PARSE_ERROR from the pool, got %s", err);
			}
			else
			{
				assert(false, "A text that is not a number should refuse the read");
			}
		};
	};
}

// A number of cents whose `decode` keeps a copy of its text on the heap. The
// copy is the type's own to release, in a pool as outside of one: it is not
// taken from the allocator of the read.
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
		return sql::PARSE_ERROR~;
	}
	self.cents = cents;
	self.text = raw_value.copy(mem);
}

// The type by value, as a slice and as a list.
struct Priced
{
	long id;
	Kept price;
	Kept[] more;
	List{Kept} others;
}

fn void test_what_a_decode_keeps_is_not_taken_from_the_pool() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection? opened = sql::open("postgres", connection_string());
		if (catch err = opened) { assert(false, "sql::open failed: %s", err); }
		sql::Connection conn = opened;
		defer conn.close();

		String cmd = `SELECT 7::bigint AS id, '1234'::text AS price, '{9,10}'::text[] AS more, '{567}'::text[] AS others`;
@a_pool(mem, 64 * 1024)
		{
			List{Priced}? made = sql::query_rows_in{Priced}(tmem, conn, cmd);
			if (catch err = made) { assert(false, "query_rows_in failed: %s", err); }
			List{Priced} rows = made;
			assert(rows.len() == 1, "The query should return one row, got %d", (long)rows.len());
			Priced row = rows[0];
			assert(row.price.cents == 1234 && row.price.text == "1234", "price should be 1234 with its text");
			assert(row.more.len == 2 && row.more[0].cents == 9 && row.more[1].cents == 10 && row.more[1].text == "10", "more should hold 9 and 10");
			assert(row.others.size == 1 && row.others[0].cents == 567 && row.others[0].text == "567", "others should hold 567");

			// What the `decode` kept is on the heap. The test releases it, as
			// the type's own means would; the pool releases the rest.
			mem::free(row.price.text.ptr);
			foreach (&kept : row.more)
			{
				mem::free(kept.text.ptr);
			}
			foreach (&kept : row.others)
			{
				mem::free(kept.text.ptr);
			}
		};
	};
}

// The arena of the standard library, which grows as it needs to: everything
// it answered goes when it is destroyed.
fn void test_rows_in_a_backed_arena() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection? opened = sql::open("postgres", connection_string());
		if (catch err = opened) { assert(false, "sql::open failed: %s", err); }
		sql::Connection conn = opened;
		defer conn.close();

		// Smaller than the answer, which then grows into pages of its own.
		allocators::BackedArenaAllocator*? made_arena = allocators::new_backed_allocator(1024, mem);
		if (catch err = made_arena) { assert(false, "allocators::new_backed_allocator failed: %s", err); }
		allocators::BackedArenaAllocator* arena = made_arena;
		List{Labeled}? made = sql::query_rows_in{Labeled}((Allocator)arena, conn,
			`SELECT n AS id, 'row ' || n AS label FROM generate_series(1, 500) AS n`);
		if (catch err = made) { assert(false, "query_rows_in failed: %s", err); }
		List{Labeled} rows = made;
		assert(rows.len() == 500, "The query should return 500 rows, got %d", (long)rows.len());
		Labeled first = rows[0];
		Labeled last = rows[499];
		assert(first.id == 1 && first.label == "row 1", "The first row is %d, '%s'", first.id, first.label);
		assert(last.id == 500 && last.label == "row 500", "The last row is %d, '%s'", last.id, last.label);

		// One call releases the 500 strings, their pointees and the list.
		arena.destroy();
	};
}

fn void test_sqlite_write_and_read_in_a_pool() @test @feat(!NO_SQLITE)
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection? opened = sql::open("sqlite", ":memory:");
		if (catch err = opened) { assert(false, "sql::open failed: %s", err); }
		sql::Connection conn = opened;
		defer conn.close();
		if (catch err = conn.exec(`CREATE TABLE arena_owner (owner_id INTEGER, email TEXT, note TEXT)`))
		{
			assert(false, "creating the table failed: %s", err);
		}
		if (catch err = conn.exec(`INSERT INTO arena_owner VALUES (7, 'before@example.org', NULL)`))
		{
			assert(false, "inserting the first row failed: %s", err);
		}

		CountingAllocator heap;
		heap.inner = mem;
		mem::@scoped(&heap)
		{
			@a_pool(&heap, 256 * 1024)
			{
				CountingAllocator pool;
				pool.inner = tmem;
				allocators::current_temp = &pool;
				defer allocators::current_temp = pool.inner;

				sz heap_before = heap.acquires;
				sz? written = conn.exec_in(tmem, `INSERT INTO arena_owner VALUES (?, ?, ?)`,
					(long)8, "arena@example.org", "from the arena");
				if (catch err = written) { assert(false, "exec_in failed: %s", err); }
				sz affected = written;
				assert(affected == 1, "exec_in should affect one row, got %d", affected);

				List{Owner}? made = sql::query_rows_in{Owner}(tmem, conn,
					`SELECT owner_id, email, note FROM arena_owner WHERE owner_id = ?`, (long)8);
				if (catch err = made) { assert(false, "query_rows_in failed: %s", err); }
				List{Owner} rows = made;
				assert(rows.len() == 1, "query_rows_in should read one row, got %d", (long)rows.len());
				Owner row = rows[0];
				assert(row.owner_id == 8 && row.email == "arena@example.org", "The arena row has the wrong values");
				assert(row.note != null && *row.note == "from the arena", "The parameter was not read back");
				assert(rows.allocator.ptr == tmem.ptr, "The rows should belong to the supplied arena");
				assert(pool.acquires > 0, "The write and read should allocate in the arena");
				assert(pool.releases == 0, "Arena allocations should not be released individually");
				assert(heap.acquires == heap_before, "The arena path took %d allocations from the heap",
					(long)(heap.acquires - heap_before));
			};
			assert(heap.acquires == heap.releases, "The arena path left %d heap blocks allocated",
				(long)(heap.acquires - heap.releases));
		};
	};
}

// ---------------------------------------------------------------------------
// The allocations of each path
// ---------------------------------------------------------------------------

// A row of four texts: the shape of most columns of a table.
struct Texts
{
	String title;
	String city;
	String street;
	String note;
}

const sz COUNTED_ROWS = 2000;

// A pool with room for the rows below: a string of the temp allocator takes
// its bytes and a header of its own.
const sz COUNTED_POOL = 1024 * 1024;

const String COUNTED_ROWS_COMMAND = `SELECT 'Crème widget ' || n AS title, 'Lisbon' AS city,
	'Augusta Street, ' || n AS street,
	'A sturdy blue widget with a crème finish, sold at the café on Augusta Street, one of the busiest streets of Lisbon (Baixa district).' AS note
	FROM generate_series(1, 2000) AS n`;

// Asserts that the rows are the ones the command answers.
macro void @assert_counted_rows(#rows)
{
	assert((#rows).len() == COUNTED_ROWS, "The query should return %d rows, got %d", (long)COUNTED_ROWS, (long)(#rows).len());
	Texts first = (#rows)[0];
	Texts last = (#rows)[COUNTED_ROWS - 1];
	assert(first.title == "Crème widget 1" && first.city == "Lisbon" && first.street == "Augusta Street, 1", "The first row is '%s', '%s', '%s'", first.title, first.city, first.street);
	assert(first.note == WHOLE_DESCRIPTION, "The note of the first row came back altered");
	assert(last.title == "Crème widget 2000" && last.street == "Augusta Street, 2000", "The last row is '%s', '%s'", last.title, last.street);
}

fn void test_the_heap_path_allocates_for_every_string() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection? opened = sql::open("postgres", connection_string());
		if (catch err = opened) { assert(false, "sql::open failed: %s", err); }
		sql::Connection conn = opened;
		defer conn.close();

		// The heap, counted.
		CountingAllocator heap;
		heap.inner = mem;
		mem::@scoped(&heap)
		{
			sz before = heap.acquires;
			List{Texts}? made = sql::query_rows_in{Texts}(mem, conn, COUNTED_ROWS_COMMAND);
			if (catch err = made) { assert(false, "query_rows_in failed: %s", err); }
			List{Texts} rows = made;
			sz allocations = heap.acquires - before;
			@assert_counted_rows(rows);

			// The rows of the heap are released one by one.
			sz releases_before = heap.releases;
			foreach (&row : rows)
			{
				sql::@free_scanned(row);
			}
			rows.free();
			sz frees = heap.releases - releases_before;

			io::printfn("heap: %d rows x 4 texts: %d allocations from the heap to read, of which %d for the texts; %d releases to free the rows",
				(long)COUNTED_ROWS, (long)allocations, (long)COUNTED_ROWS * 4, (long)frees);
			assert(allocations >= COUNTED_ROWS * 4, "Every text of every row should be a copy of its own: %d allocations for %d texts",
				(long)allocations, (long)(COUNTED_ROWS * 4));
			assert(frees >= COUNTED_ROWS * 4, "Every text of every row should be released: %d releases for %d texts",
				(long)frees, (long)(COUNTED_ROWS * 4));
			assert(heap.acquires == heap.releases, "After the release the heap should hold nothing, but %d blocks are still held",
				(long)(heap.acquires - heap.releases));
		};
	};
}

fn void test_the_pool_path_allocates_the_pool_and_little_else() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection? opened = sql::open("postgres", connection_string());
		if (catch err = opened) { assert(false, "sql::open failed: %s", err); }
		sql::Connection conn = opened;
		defer conn.close();

		// The heap, counted: the pool is taken from it, and whatever else the
		// read needs from it.
		CountingAllocator heap;
		heap.inner = mem;
		mem::@scoped(&heap)
		{
			@a_pool(&heap, COUNTED_POOL)
			{
				// The pool, counted: what the read asks of it.
				CountingAllocator pool;
				pool.inner = tmem;
				allocators::current_temp = &pool;
				defer allocators::current_temp = pool.inner;

				sz heap_before = heap.acquires;
				List{Texts}? made = sql::query_rows_in{Texts}(tmem, conn, COUNTED_ROWS_COMMAND);
				if (catch err = made) { assert(false, "query_rows_in failed: %s", err); }
				List{Texts} rows = made;
				sz from_heap = heap.acquires - heap_before;
				@assert_counted_rows(rows);

				io::printfn("pool: %d rows x 4 texts: %d pieces taken from the pool and %d grown in place, %d pieces given back; %d allocations from the heap, the pool itself aside",
					(long)COUNTED_ROWS, (long)pool.acquires, (long)pool.resizes, (long)pool.releases, (long)from_heap);

				// Every text is a piece of the pool, and not one is given back
				// before the pool goes.
				assert(pool.acquires >= COUNTED_ROWS * 4, "The texts should be pieces of the pool: %d pieces for %d texts",
					(long)pool.acquires, (long)(COUNTED_ROWS * 4));
				assert(pool.releases == 0, "Nothing should be released from the pool one piece at a time, but %d pieces were", (long)pool.releases);

				// The result and its parameters belong to the request pool, not to the heap.
				assert(from_heap == 0, "The request result should stay in the pool, but took %d allocations from the heap", (long)from_heap);
				assert(heap.acquires - heap.releases < 50, "The pool and the read should hold fewer than 50 blocks of the heap, but hold %d",
					(long)(heap.acquires - heap.releases));
			};

			// The pool is gone, and with it every row: the heap has nothing left.
			assert(heap.acquires == heap.releases, "The heap should hold nothing after the pool is gone, but %d blocks are not released",
				(long)(heap.acquires - heap.releases));
		};
	};
}

// A pool too small for the answer is not an arena for what no longer fits:
// every piece that does not fit is a block of the heap of its own.
fn void test_a_pool_too_small_falls_back_to_the_heap() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection? opened = sql::open("postgres", connection_string());
		if (catch err = opened) { assert(false, "sql::open failed: %s", err); }
		sql::Connection conn = opened;
		defer conn.close();

		CountingAllocator heap;
		heap.inner = mem;
		mem::@scoped(&heap)
		{
			// Room for a few hundred texts, not for two thousand rows of four.
			@a_pool(&heap, 16 * 1024)
			{
				sz heap_before = heap.acquires;
				List{Texts}? made = sql::query_rows_in{Texts}(tmem, conn, COUNTED_ROWS_COMMAND);
				if (catch err = made) { assert(false, "query_rows_in failed: %s", err); }
				List{Texts} rows = made;
				sz from_heap = heap.acquires - heap_before;
				@assert_counted_rows(rows);
				io::printfn("pool of 16 KB: %d rows x 4 texts: %d allocations from the heap", (long)COUNTED_ROWS, (long)from_heap);
				assert(from_heap > COUNTED_ROWS, "A pool without room should take from the heap for what does not fit, but took %d allocations", (long)from_heap);
			};
			assert(heap.acquires == heap.releases, "The heap should hold nothing after the pool is gone, but %d blocks are not released",
				(long)(heap.acquires - heap.releases));
		};
	};
}

// ---------------------------------------------------------------------------
// The text of a column, viewed
// ---------------------------------------------------------------------------

// Checks the view on a result of one row: a text, a NULL, a number, and an
// empty text, which is not a NULL.
macro void @check_column_text(#conn, #command)
{
	Result? made = #conn.query(#command);
	if (catch err = made) { assert(false, "query failed: %s", err); }
	Result res = made;
	defer res.close();

	// Before the first row there is nothing to view.
	if (catch err = res.column_text(0))
	{
		assert(err == sql::ILLEGAL_COLUMN_ACCESS, "Before the first row expected ILLEGAL_COLUMN_ACCESS, got %s", err);
	}
	else
	{
		assert(false, "Before the first row column_text should refuse");
	}
	if (catch err = res.column_is_null(0))
	{
		assert(err == sql::ILLEGAL_COLUMN_ACCESS, "Before the first row expected ILLEGAL_COLUMN_ACCESS, got %s", err);
	}
	else
	{
		assert(false, "Before the first row column_is_null should refuse");
	}
	assert(res.next(), "Expected a row, got none");

	Maybe{String} text0 = res.column_text(0)!!;
	assert((text0.get() ?? "") == "one" && !res.column_is_null(0)!!, "a should be one, is '%s'", text0.get() ?? "");
	Maybe{String} text1 = res.column_text(1)!!;
	assert(!@ok(text1.get()), "b is NULL, so its text should be empty");
	assert(res.column_is_null(1)!!, "b is NULL, but NULL was not answered for it");
	Maybe{String} text2 = res.column_text(2)!!;
	assert((text2.get() ?? "") == "2" && !res.column_is_null(2)!!, "c should be 2, is '%s'", text2.get() ?? "");
	// An empty text is not a NULL.
	Maybe{String} text3 = res.column_text(3)!!;
	assert(@ok(text3.get()) && (text3.get() ?? "x").len == 0, "An empty text should be empty");
	assert(!res.column_is_null(3)!!, "An empty text is not a NULL, but NULL was answered for it");

	// A column the result does not have.
	if (catch err = res.column_text(4))
	{
		assert(err == sql::ILLEGAL_COLUMN_ACCESS, "Missing column expected ILLEGAL_COLUMN_ACCESS, got %s", err);
	}
	else
	{
		assert(false, "A column the result does not have should refuse");
	}
	if (catch err = res.column_is_null(4))
	{
		assert(err == sql::ILLEGAL_COLUMN_ACCESS, "Missing column expected ILLEGAL_COLUMN_ACCESS, got %s", err);
	}
	else
	{
		assert(false, "A column the result does not have should refuse");
	}

	// The views above are not valid any more once the result moves on: they
	// look into memory that the driver may reuse for the next row. Nothing
	// reads them after this, and a program should not either.
	assert(!res.next(), "Expected no second row");

	// Past the last row there is nothing to view.
	if (catch err = res.column_text(0))
	{
		assert(err == sql::ILLEGAL_COLUMN_ACCESS, "Past the last row expected ILLEGAL_COLUMN_ACCESS, got %s", err);
	}
	else
	{
		assert(false, "Past the last row column_text should refuse");
	}
	if (catch err = res.column_is_null(0))
	{
		assert(err == sql::ILLEGAL_COLUMN_ACCESS, "Past the last row expected ILLEGAL_COLUMN_ACCESS, got %s", err);
	}
	else
	{
		assert(false, "Past the last row column_is_null should refuse");
	}
	if (catch err = res.column_is_null(1))
	{
		assert(err == sql::ILLEGAL_COLUMN_ACCESS, "Past the last row expected ILLEGAL_COLUMN_ACCESS, got %s", err);
	}
	else
	{
		assert(false, "Past the last row column_is_null should refuse");
	}
}

fn void test_column_text_of_postgres() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection? opened = sql::open("postgres", connection_string());
		if (catch err = opened) { assert(false, "sql::open failed: %s", err); }
		sql::Connection conn = opened;
		defer conn.close();

		@check_column_text(conn, `SELECT 'one'::text AS a, NULL::text AS b, 2::bigint AS c, ''::text AS d`);

		// The text is viewed where the result keeps it: viewing it a thousand
		// times over takes nothing from the heap.
		Result? made = conn.query(`SELECT repeat('x', 1000) AS a`);
		if (catch err = made) { assert(false, "query failed: %s", err); }
		Result res = made;
		defer res.close();
		assert(res.next(), "Expected a row, got none");
		CountingAllocator heap;
		heap.inner = mem;
		mem::@scoped(&heap)
		{
			sz length = 0;
			for (sz i = 0; i < 1000; i++)
			{
				length += ((res.column_text(0)!!).get() ?? "").len;
				if (res.column_is_null(0)!!) length = 0;
			}
			assert(length == 1000 * 1000, "The thousand views should each show the whole text, but showed %d bytes altogether", (long)length);
			assert(heap.acquires == 0 && heap.releases == 0, "A view should take nothing from the heap, but %d allocations were made", (long)heap.acquires);
		};
	};
}

fn void test_column_text_of_sqlite() @test @feat(!NO_SQLITE)
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection? opened = sql::open("sqlite", ":memory:");
		if (catch err = opened) { assert(false, "sql::open failed: %s", err); }
		sql::Connection conn = opened;
		defer conn.close();

		@check_column_text(conn, `SELECT 'one' AS a, NULL AS b, 2 AS c, '' AS d`);

		// The length of the text is the one SQLite gives, and not the one up
		// to a zero byte: the view would stop at the zero byte otherwise.
		Result? made = conn.query(`SELECT char(97, 0, 98) AS a`);
		if (catch err = made) { assert(false, "query failed: %s", err); }
		Result zeros = made;
		defer zeros.close();
		assert(zeros.next(), "Expected a row, got none");
		String zeros_text = (zeros.column_text(0)!!).get() ?? "";
		assert(zeros_text.len == 3, "char(97, 0, 98) is three bytes, the view shows %d", (long)zeros_text.len);
		assert(zeros_text[0] == 'a' && zeros_text[1] == 0 && zeros_text[2] == 'b', "The view does not show the text as stored");
	};
}

// The same rows from the heap and from a pool, through SQLite, with a text
// that has a zero byte inside.
fn void test_sqlite_rows_in_a_pool() @test @feat(!NO_SQLITE)
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection? opened = sql::open("sqlite", ":memory:");
		if (catch err = opened) { assert(false, "sql::open failed: %s", err); }
		sql::Connection conn = opened;
		defer conn.close();
		if (catch err = conn.exec(`CREATE TABLE owner (owner_id INTEGER, email TEXT, note TEXT)`)) { assert(false, "exec failed: %s", err); }
		if (catch err = conn.exec(`INSERT INTO owner VALUES (7, 'ada@example.org', 'kept'), (8, 'a b', NULL), (9, char(97, 0, 98), '')`)) { assert(false, "exec failed: %s", err); }
		String cmd = `SELECT owner_id, email, note FROM owner ORDER BY owner_id`;

		List{Owner}? made_heap = sql::query_rows_in{Owner}(mem, conn, cmd);
		if (catch err = made_heap) { assert(false, "query_rows_in on the heap failed: %s", err); }
		List{Owner} heap = made_heap;
		assert(heap.len() == 3, "The query should return three rows, got %d", (long)heap.len());

@a_pool(mem, 16 * 1024)
		{
			List{Owner}? made_pooled = sql::query_rows_in{Owner}(tmem, conn, cmd);
			if (catch err = made_pooled) { assert(false, "query_rows_in in the pool failed: %s", err); }
			List{Owner} pooled = made_pooled;
			assert(pooled.len() == 3, "The query should return three rows, got %d", (long)pooled.len());
			for (sz i = 0; i < heap.len(); i++)
			{
				Owner from_heap = heap[i];
				Owner from_pool = pooled[i];
				assert(from_pool.owner_id == from_heap.owner_id && from_pool.email == from_heap.email, "Row %d differs between the heap and the pool", (long)i);
				assert((from_pool.note == null) == (from_heap.note == null), "Row %d: the note is behind a pointer on one side only", (long)i);
				if (from_pool.note != null) assert(*from_pool.note == *from_heap.note, "Row %d: the notes differ", (long)i);
			}
			Owner second = pooled[1];
			assert(second.owner_id == 8 && second.email == "a b" && second.note == null, "The second row should have a NULL note");
			Owner third = pooled[2];
			assert(third.owner_id == 9 && third.email.len == 3 && third.email[1] == 0, "The third row should hold a text of three bytes with a zero byte inside");
			assert(third.note != null && third.note.len == 0, "The third row has an empty note, which is not a NULL");
		};

		foreach (&row : heap)
		{
			sql::@free_scanned(row);
		}
		heap.free();
	};
}

// ---------------------------------------------------------------------------
// The two paths, timed and counted
//
// The benchmarks are built by `c3c benchmark` from a target of the type
// "benchmark" that compiles the sources and the tests, or directly:
//
//     c3c compile-benchmark --libdir lib --lib pq --lib sqlite3 \
//         -L <libpq-lib-dir> -L <sqlite-lib-dir> \
//         src/sql/*.c3 src/pq/sql_impl.c3 src/pq/prepared.c3 src/pq/pq_more.c3i \
//         src/sqlite/sql_impl.c3 test/test_arena.c3 test/test_config.c3 test/decode_types.c3
//
// Every benchmark counts what one read takes from the heap, everything
// included, through a `CountingAllocator` over the heap, and times one whole
// read: the heap path with the release of its rows, the pool path with the
// making and the releasing of its pool. The command itself, which the server
// runs and sends, is in the time of both: `bench_texts_fetched_only` times
// that alone.
// ---------------------------------------------------------------------------

// Thirty rounds of each benchmark: a round reads ten thousand rows.
fn void benchmark_rounds() @init @feat(BENCHMARKING)
{
	set_benchmark_max_iterations(30);
}

// A row of six texts.
struct Timed
{
	String title;
	String city;
	String street;
	String neighborhood;
	String note;
	String code;
}

const sz TIMED_ROWS = 10000;

// Room for the ten thousand rows, the list that holds them included.
const sz TIMED_POOL = 16 * 1024 * 1024;

const String TIMED_COMMAND = `SELECT 'Crème widget ' || n || ' for sale' AS title, 'Lisbon' AS city,
	'Augusta Street, ' || n AS street, 'Baixa district' AS neighborhood,
	'A sturdy blue widget with a crème finish, sold at the café on Augusta Street, one of the busiest streets of Lisbon (Baixa district).' AS note,
	'LX' || (1000000 + n) AS code
	FROM generate_series(1, 10000) AS n`;

// The connection of the benchmarks, opened once for them all.
sql::Connection timed_connection;
bool timed_opened = false;

fn sql::Connection timed_conn()
{
	if (!timed_opened)
	{
		sql::Connection? opened = sql::open("postgres", connection_string());
		if (catch err = opened) { unreachable("sql::open failed: %s", err); }
		timed_connection = opened;
		timed_opened = true;
	}
	return timed_connection;
}

// What one read took from the heap.
struct Taken
{
	sz rows;
	sz allocations;
	sz resizes;
	sz releases;
}

// Reads the timed rows on the heap, and releases them: one round of the heap path.
fn Taken read_texts_on_the_heap()
{
	Taken taken = {};
	CountingAllocator heap;
	heap.inner = mem;
	mem::@scoped(&heap)
	{
		List{Timed}? made = sql::query_rows{Timed}(timed_conn(), TIMED_COMMAND);
		if (catch err = made) { unreachable("query_rows failed: %s", err); }
		List{Timed} rows = made;
		taken.rows = rows.len();
		foreach (&row : rows)
		{
			sql::@free_scanned(row);
		}
		rows.free();
		taken.allocations = heap.acquires;
		taken.resizes = heap.resizes;
		taken.releases = heap.releases;
	};
	return taken;
}

// Reads the timed rows into a pool of `pool_size` bytes, and releases the
// pool: one round of the pool path. The heap is counted whole, so that the
// own allocations of the driver are in the count as well as the pool.
fn Taken read_texts_in_a_pool(sz pool_size)
{
	Taken taken = {};
	CountingAllocator heap;
	heap.inner = mem;
	mem::@scoped(&heap)
	{
		@a_pool(&heap, pool_size)
		{
			List{Timed}? made = sql::query_rows_in{Timed}(tmem, timed_conn(), TIMED_COMMAND);
			if (catch err = made) { unreachable("query_rows_in failed: %s", err); }
			List{Timed} rows = made;
			taken.rows = rows.len();
		};
	};
	taken.allocations = heap.acquires;
	taken.resizes = heap.resizes;
	taken.releases = heap.releases;
	return taken;
}

// Logs what one round of a benchmark took.
macro void @log_taken(#label, #taken, #pool_size)
{
	@log_benchmark("%s: %d rows, %d allocations from the heap (%d more grown in place), %d releases; a pool of %d KB where there is one",
		#label, (long)(#taken).rows, (long)(#taken).allocations, (long)(#taken).resizes, (long)(#taken).releases, (long)((#pool_size) / 1024));
}

fn void bench_texts_on_the_heap() @benchmark
{
	timed_conn();
	Taken taken;
	@start_benchmark();
	taken = read_texts_on_the_heap();
	@end_benchmark();
	@log_taken("heap", taken, 0);
}

// The command run and its rows walked, and nothing read: what both paths pay
// before the first string is copied.
fn void bench_texts_fetched_only() @benchmark
{
	sql::Connection conn = timed_conn();
	@start_benchmark();
	Result? made = conn.query(TIMED_COMMAND);
	if (catch err = made) { unreachable("query failed: %s", err); }
	Result res = made;
	sz count = 0;
	while (res.next())
	{
		count++;
	}
	res.close();
	@end_benchmark();
	@log_benchmark("fetched only: %d rows, nothing read", (long)count);
}

fn void bench_texts_in_a_pool() @benchmark
{
	timed_conn();
	Taken taken;
	@start_benchmark();
	taken = read_texts_in_a_pool(TIMED_POOL);
	@end_benchmark();
	@log_taken("pool", taken, TIMED_POOL);
}

// The pool of the first example, a megabyte, which is too small for the rows:
// what does not fit in it is a block of the heap of its own.
fn void bench_texts_in_a_megabyte_pool() @benchmark
{
	timed_conn();
	Taken taken;
	@start_benchmark();
	taken = read_texts_in_a_pool(1024 * 1024);
	@end_benchmark();
	@log_taken("pool of a megabyte", taken, 1024 * 1024);
}

// ---------------------------------------------------------------------------
// A row as wide as a table of items: 71 columns, all of them texts
// ---------------------------------------------------------------------------

struct Wide
{
	String c01; String c02; String c03; String c04; String c05; String c06;
	String c07; String c08; String c09; String c10; String c11; String c12;
	String c13; String c14; String c15; String c16; String c17; String c18;
	String c19; String c20; String c21; String c22; String c23; String c24;
	String c25; String c26; String c27; String c28; String c29; String c30;
	String c31; String c32; String c33; String c34; String c35; String c36;
	String c37; String c38; String c39; String c40; String c41; String c42;
	String c43; String c44; String c45; String c46; String c47; String c48;
	String c49; String c50; String c51; String c52; String c53; String c54;
	String c55; String c56; String c57; String c58; String c59; String c60;
	String c61; String c62; String c63; String c64; String c65; String c66;
	String c67; String c68; String c69; String c70; String c71;

	// Not columns: fields that no read fills.
	long page;
	int skip;
	int limit;
}

// The rows of a wide table, and the columns of it that hold texts.
const sz WIDE_ROWS = 4732;
const sz WIDE_COLUMNS = 71;

// Room for the rows and the list that holds them.
const sz WIDE_POOL = 64 * 1024 * 1024;

// The command of the wide rows: every column a text of its own. The answer is
// on the heap, and the caller releases it.
fn String wide_command()
{
	DString cmd;
	cmd.init(mem);
	defer (void)cmd.free();
	for (sz i = 1; i <= WIDE_COLUMNS; i++)
	{
		cmd.append(i == 1 ? "SELECT " : ", ");
		cmd.appendf("'Column %d text, row ' || n AS c%02d", (long)i, (int)i);
	}
	cmd.appendf(" FROM generate_series(1, %d) AS n", (long)WIDE_ROWS);
	return cmd.copy_str(mem);
}

// Reads the wide rows on the heap, and releases them.
fn Taken read_wide_on_the_heap(String cmd)
{
	Taken taken = {};
	CountingAllocator heap;
	heap.inner = mem;
	mem::@scoped(&heap)
	{
		List{Wide}? made = sql::query_rows{Wide}(timed_conn(), cmd);
		if (catch err = made) { unreachable("query_rows failed: %s", err); }
		List{Wide} rows = made;
		taken.rows = rows.len();
		foreach (&row : rows)
		{
			sql::@free_scanned(row);
		}
		rows.free();
		taken.allocations = heap.acquires;
		taken.resizes = heap.resizes;
		taken.releases = heap.releases;
	};
	return taken;
}

// Reads the wide rows into a pool of `pool_size` bytes, and releases the pool.
fn Taken read_wide_in_a_pool(String cmd, sz pool_size)
{
	Taken taken = {};
	CountingAllocator heap;
	heap.inner = mem;
	mem::@scoped(&heap)
	{
		@a_pool(&heap, pool_size)
		{
			List{Wide}? made = sql::query_rows_in{Wide}(tmem, timed_conn(), cmd);
			if (catch err = made) { unreachable("query_rows_in failed: %s", err); }
			List{Wide} rows = made;
			taken.rows = rows.len();
		};
	};
	taken.allocations = heap.acquires;
	taken.resizes = heap.resizes;
	taken.releases = heap.releases;
	return taken;
}

fn void bench_wide_on_the_heap() @benchmark
{
	timed_conn();
	String cmd = wide_command();
	defer mem::free(cmd.ptr);
	Taken taken;
	@start_benchmark();
	taken = read_wide_on_the_heap(cmd);
	@end_benchmark();
	@log_taken("heap, 71 texts", taken, 0);
}

// The wide command run and its rows walked, and nothing read.
fn void bench_wide_fetched_only() @benchmark
{
	timed_conn();
	String cmd = wide_command();
	defer mem::free(cmd.ptr);
	@start_benchmark();
	Result? made = timed_conn().query(cmd);
	if (catch err = made) { unreachable("query failed: %s", err); }
	Result res = made;
	sz count = 0;
	while (res.next())
	{
		count++;
	}
	res.close();
	@end_benchmark();
	@log_benchmark("fetched only: %d rows of 71 texts, nothing read", (long)count);
}

fn void bench_wide_in_a_pool() @benchmark
{
	timed_conn();
	String cmd = wide_command();
	defer mem::free(cmd.ptr);
	Taken taken;
	@start_benchmark();
	taken = read_wide_in_a_pool(cmd, WIDE_POOL);
	@end_benchmark();
	@log_taken("pool, 71 texts", taken, WIDE_POOL);
}
