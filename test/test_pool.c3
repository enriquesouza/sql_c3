// Tests of the connection pool that need a single thread, against a live
// PostgreSQL. The ones that need more than one thread are in test_pool_threads.c3.
module pooltest @feat(!NO_PQ);

import std::thread;
import std::time;
import sql;
import testconfig;

// An idle connection is closed after this long.
const Duration IDLE_TIMEOUT = 1000 * time::MS;

fn String connection_string()
{
	return testconfig::connection_string("SQL_C3_TEST_PG", "postgres://postgres@localhost/postgres");
}

fn void test_create_pool() @test
{
	Pool* pool = sql::create_pool("postgres", connection_string(), 1, IDLE_TIMEOUT)!!;

	assert(pool != null, "The pool is null");
	assert(pool.conns_pooled() == 0, "A new pool has no connections");
	assert(pool.max_open_conns == 1, "The capacity should be 1");
	assert(pool.conns_available() == 1, "One connection should be available");

	Connection conn = pool.acquire()!!;

	assert(conn != null, "The connection is null");
	assert(pool.conns_pooled() == 1, "The pool should have one open connection");
	assert(pool.conns_available() == 0, "No connection should be available");

	conn.ping()!!;
	pool.release(conn)!!;

	assert(pool.conns_inuse.len() == 0, "After the release, no connection should be in use");
	assert(pool.conns_unused.len() == 1, "After the release, one connection should be idle");

	pool.free()!!;
}

fn void test_pool_reuses_connection() @test
{
	Pool* pool = sql::create_pool("postgres", connection_string(), 2, IDLE_TIMEOUT)!!;

	// A connection that is released goes back to the pool: taking one again
	// must not open another.
	Connection first = pool.acquire()!!;
	pool.release(first)!!;
	Connection second = pool.acquire()!!;

	assert(pool.conns_pooled() == 1, "The pool should still have one connection, not open a second one");
	pool.release(second)!!;

	pool.free()!!;
}

fn void test_pool_exhaust() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sz capacity = 3;
		Pool* pool = sql::create_pool("postgres", connection_string(), capacity, IDLE_TIMEOUT)!!;

		assert(pool.max_open_conns == capacity, "The capacity should be %d", capacity);

		// Take every connection of the pool.
		for (sz i = 0; i < capacity; i++)
		{
			Connection conn = pool.acquire()!!;
			conn.ping()!!;
		}

		// The pool is empty: taking one more has to fail, and not open a
		// connection beyond the capacity.
		if (catch candidate = pool.acquire())
		{
			assert(candidate == sql::POOL_EXHAUSTED, "Unexpected fault: %s", candidate);
		}
		else
		{
			assert(false, "The pool should be exhausted: %d connections for a capacity of %d", pool.conns_pooled(), pool.max_open_conns);
		}

		sz current_size = pool.conns_pooled();
		assert(current_size == capacity, "The pool should hold %d connections, but holds %d", capacity, current_size);

		// `free` closes the connections that were never released.
		pool.free()!!;
	};
}

fn void test_pool_closes_idle_connections() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		Pool* pool = sql::create_pool("postgres", connection_string(), 1, IDLE_TIMEOUT)!!;

		Connection conn = pool.acquire()!!;
		conn.ping()!!;
		pool.release(conn)!!;
		assert(pool.conns_closed == 0, "A connection that was just released should not be closed");

		// Before the idle timeout, the connection is handed out again.
		thread::sleep_ms(300);
		Connection again = pool.acquire()!!;
		assert(pool.conns_closed == 0, "An idle connection was closed before the idle timeout");
		assert(pool.conns_pooled() == 1, "Before the idle timeout, the connection should be reused instead of opening another");
		pool.release(again)!!;

		// After the idle timeout, the pool closes it and opens a new one.
		thread::sleep_ms(1200);
		Connection fresh = pool.acquire()!!;
		assert(pool.conns_closed == 1, "An idle connection was not closed after the idle timeout");
		assert(pool.conns_pooled() == 1, "A new connection should have replaced the closed one");
		pool.release(fresh)!!;

		pool.free()!!;
	};
}

fn void test_pool_zero_timeout() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		// With a zero timeout, no connection is kept: every one is closed as
		// soon as it is released.
		Pool* pool = sql::create_pool("postgres", connection_string(), 2, (Duration)0)!!;

		Connection conn = pool.acquire()!!;
		pool.release(conn)!!;
		assert(pool.conns_closed == 1, "With a zero timeout, the connection should be closed on release");
		assert(pool.conns_pooled() == 0, "With a zero timeout, the pool should hold no connection");

		pool.free()!!;
	};
}

fn void test_pool_default_does_not_wait() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		// create_pool keeps its behaviour: a pool that is full answers at once.
		Pool* pool = sql::create_pool("postgres", connection_string(), 1, IDLE_TIMEOUT)!!;
		assert(pool.wait_timeout == (Duration)0, "A pool created with create_pool should not wait");

		Connection conn = pool.acquire()!!;
		Time start = time::now();
		if (catch candidate = pool.acquire())
		{
			assert(candidate == sql::POOL_EXHAUSTED, "Unexpected fault: %s", candidate);
		}
		else
		{
			assert(false, "The only connection of the pool is in use, a second acquire should not get one");
		}
		Duration waited = time::now() - start;
		assert(waited < 200 * time::MS, "Without a wait timeout, acquire should answer at once, but took %d ms", waited.to_ms());

		pool.release(conn)!!;
		pool.free()!!;
	};
}

fn void test_pool_zero_wait_timeout() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		// A wait timeout of zero means the same: no waiting.
		Pool* pool = sql::create_pool_with_wait("postgres", connection_string(), 1, IDLE_TIMEOUT, (Duration)0)!!;
		assert(pool.wait_timeout == (Duration)0, "The pool should keep the wait timeout it was given");

		Connection conn = pool.acquire()!!;
		Time start = time::now();
		if (catch candidate = pool.acquire())
		{
			assert(candidate == sql::POOL_EXHAUSTED, "Unexpected fault: %s", candidate);
		}
		else
		{
			assert(false, "The only connection of the pool is in use, a second acquire should not get one");
		}
		Duration waited = time::now() - start;
		assert(waited < 200 * time::MS, "With a wait timeout of zero, acquire should answer at once, but took %d ms", waited.to_ms());

		pool.release(conn)!!;
		pool.free()!!;
	};
}

fn void test_pool_wait_times_out() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		// The pool is full and nothing releases a connection: acquire waits for
		// the wait timeout, no longer, then answers POOL_EXHAUSTED.
		Duration wait = 300 * time::MS;
		Pool* pool = sql::create_pool_with_wait("postgres", connection_string(), 1, IDLE_TIMEOUT, wait)!!;
		assert(pool.wait_timeout == wait, "The pool should keep the wait timeout it was given");

		Connection conn = pool.acquire()!!;

		Time start = time::now();
		if (catch candidate = pool.acquire())
		{
			assert(candidate == sql::POOL_EXHAUSTED, "Unexpected fault: %s", candidate);
		}
		else
		{
			assert(false, "The only connection of the pool is in use, a second acquire should not get one");
		}
		Duration waited = time::now() - start;

		assert(waited >= 250 * time::MS, "acquire should have waited for the %d ms of the wait timeout, but answered after %d ms", wait.to_ms(), waited.to_ms());
		assert(waited < 2 * time::SEC, "acquire should have answered POOL_EXHAUSTED after about %d ms, but took %d ms", wait.to_ms(), waited.to_ms());

		// Waiting changed nothing: the connection is still the caller's.
		assert(pool.conns_pooled() == 1, "The pool should still hold the one connection, but holds %d", pool.conns_pooled());
		conn.ping()!!;
		pool.release(conn)!!;

		// And the connection is handed out again.
		Connection again = pool.acquire()!!;
		assert(again == conn, "The released connection should be reused");
		pool.release(again)!!;

		pool.free()!!;
	};
}

fn void test_pool_release_rolls_back_transaction() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		Pool* pool = sql::create_pool("postgres", connection_string(), 1, IDLE_TIMEOUT)!!;

		Connection conn = pool.acquire()!!;
		conn.tx_begin()!!;
		// A table that exists only while the transaction is open.
		conn.exec("CREATE TEMPORARY TABLE sql_c3_leaked (col INT)")!!;

		// Neither committed nor rolled back: the pool has to defend itself,
		// or the next borrower would be inside this transaction.
		pool.release(conn)!!;

		// The connection went back to the pool, and comes back clean.
		Connection again = pool.acquire()!!;
		assert(pool.conns_closed == 0, "A connection that was released should be pooled, not closed");
		assert(again == conn, "The released connection should be reused, not replaced");
		assert(!again.tx_in_progress(), "A released connection came back with its transaction still open");

		// The transaction was rolled back, not committed: its table is gone.
		if (try again.exec("DROP TABLE sql_c3_leaked"))
		{
			assert(false, "The table created in the released transaction still exists: the transaction was not rolled back");
		}

		// And the connection still works.
		again.ping()!!;
		Result res = again.query("SELECT 1")!!;
		assert(res.next(), "SELECT 1 should return a row");
		res.close();

		pool.release(again)!!;
		pool.free()!!;
	};
}

fn void test_pool_release_committed_transaction() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		// A transaction that was committed needs nothing from the pool: the
		// connection is pooled as it is, and what was committed is still there.
		Pool* pool = sql::create_pool("postgres", connection_string(), 1, IDLE_TIMEOUT)!!;

		Connection conn = pool.acquire()!!;
		conn.tx_begin()!!;
		conn.exec("CREATE TEMPORARY TABLE sql_c3_kept (col INT)")!!;
		conn.tx_commit()!!;
		pool.release(conn)!!;

		Connection again = pool.acquire()!!;
		assert(again == conn, "The released connection should be reused");
		assert(pool.conns_closed == 0, "A released connection should be pooled, not closed");
		assert(!again.tx_in_progress(), "No transaction should be open on the connection");
		again.exec("DROP TABLE sql_c3_kept")!!;

		pool.release(again)!!;
		pool.free()!!;
	};
}

fn void test_pool_discards_dead_connection() @test
{
	Pool* pool = sql::create_pool("postgres", connection_string(), 1, IDLE_TIMEOUT)!!;

	Connection first = pool.acquire()!!;

	// The server ends the backend of this connection. Whether the answer to
	// that command arrives or not, the connection notices on its next use.
	(void)first.query(`SELECT pg_terminate_backend(pg_backend_pid())`);
	sz attempts = 0;
	while (!first.is_dead() && attempts < 20)
	{
		(void)first.exec(`SELECT 1`);
		attempts++;
	}
	assert(first.is_dead(), "The backend was terminated, so the connection should be dead");

	// Released all the same: the pool closes it instead of handing it out again.
	(void)pool.release(first);
	assert(pool.conns_pooled() == 0, "A dead connection is closed, not pooled: %d pooled", pool.conns_pooled());

	// The next borrower gets a connection that works.
	Connection second = pool.acquire()!!;
	assert(!second.is_dead(), "The new connection should be alive");
	Result? res = second.query(`SELECT 1 AS one`);
	if (catch err = res)
	{
		assert(false, "The new connection should run a statement: %s", err);
	}
	Result rows = res;
	defer rows.close();
	assert(rows.next(), "Expected a row from the new connection");

	(void)pool.release(second);
	assert(pool.conns_pooled() == 1, "A connection that works is pooled");

	pool.free()!!;
}

