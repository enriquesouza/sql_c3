// A thread that never says it wants a temp allocator, as a plain thread of a
// server never does, opens a connection and reads a row. The drivers used to
// rely on the temp allocator, which only the main thread has by default: the
// thread aborted on its first command.
module threadtest @feat(!NO_PQ);

import std::thread;
import sql;
import testconfig;

// The default stack of a thread is small, and libpq is not the only thing
// that runs on it.
const ThreadSettings THREAD_SETTINGS = { .stack_size = 4 * 1024 * 1024 };

struct Row
{
	long id;
}

// What the thread found, read by the test after the join: a thread cannot
// assert, since that only works in the thread of the test.
struct Outcome
{
	// Set by the test, on its own thread: reading the environment uses the
	// temp allocator, which is just what this thread must not need.
	String connection_string;

	bool failed;
	long id;
}

fn String connection_string()
{
	return testconfig::connection_string("SQL_C3_TEST_PG", "postgres://postgres@localhost/postgres");
}

fn int open_and_read(void* arg)
{
	Outcome* outcome = arg;

	sql::Connection? opened = sql::open("postgres", outcome.connection_string);
	if (catch err = opened)
	{
		outcome.failed = true;
		return 1;
	}
	sql::Connection conn = opened;

	// A parameter, a row read into a struct at compile time, a string copied
	// to the heap, and a transaction.
	Row? row = sql::query_row{Row}(conn, `SELECT $1::bigint AS id`, (long)42);
	if (try found = row)
	{
		outcome.id = found.id;
	}
	else
	{
		outcome.failed = true;
	}
	if (catch err = conn.tx_begin()) outcome.failed = true;
	if (catch err = conn.tx_rollback()) outcome.failed = true;
	conn.close();
	return 0;
}

fn void test_thread_without_temp_allocator() @test
{
	Outcome outcome = { .connection_string = connection_string() };

	Thread thread;
	thread.create(&open_and_read, &outcome, THREAD_SETTINGS)!!;
	thread.join()!!;

	assert(!outcome.failed, "A thread without a temp allocator could not open a connection and read a row");
	assert(outcome.id == 42, "The row read in the thread should have id 42, and had %d", outcome.id);
}
