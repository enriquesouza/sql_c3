// Tests of a pool that opens its connections before the first acquire needs
// them: on demand with warm_up, or as it is created with create_pool_fixed.
//
// The tests that need one thread run against a live PostgreSQL, like the ones
// in test_pool.c3. The ones that need more are not wrapped in the leak
// tracker, for the reason test_pool_threads.c3 gives: a pool hands
// connections across threads by design, and the tracker of a thread reports
// as a leak whatever another thread frees.
module poolboottest @feat(!NO_PQ);

import std::atomic::types;
import std::core::string;
import std::thread;
import std::time;
import sql;
import sql_pq;
import testconfig;

// An idle connection is closed after this long: for the one test that is
// about the idle timeout.
const Duration IDLE_TIMEOUT = 1000 * time::MS;

// How long a connection may stay idle in every other test. None of them is
// about the idle timeout, and none may lose a warmed connection to it: this is
// far longer than any of them takes, even on a machine that is busy.
const Duration LONG_IDLE_TIMEOUT = 1 * time::MIN;

// 192.0.2.1 is reserved for documentation (RFC 5737, TEST-NET-1): nothing
// answers on it, so a connect waits for its whole timeout. The timeout is in
// the connection string, since it is libpq that bounds the connect.
const String UNREACHABLE = "postgres://postgres@192.0.2.1:5432/postgres?connect_timeout=1";

fn String connection_string()
{
	return testconfig::connection_string("SQL_C3_TEST_PG", "postgres://postgres@localhost/postgres");
}

// The connection string of the test database, pointing at a database that
// does not exist: the server answers at once, and refuses the connection.
fn String missing_database(char[] buffer)
{
	String url = connection_string();
	return string::bformat(buffer, "%s%sdbname=sql_c3_no_such_database", url, url.contains("?") ? "&" : "?");
}

// Whether `a` and `b` hold the same connections, whatever their order.
fn bool same_connections(Connection[] a, Connection[] b)
{
	if (a.len != b.len) return false;
	foreach (conn : a)
	{
		bool found = false;
		foreach (other : b)
		{
			if (conn == other) found = true;
		}
		if (!found) return false;
	}
	return true;
}

// ---------------------------------------------------------------------------
// One thread
// ---------------------------------------------------------------------------

fn void test_warm_up_opens_connections() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		Pool*? made_pool = sql::create_pool("postgres", connection_string(), 5, LONG_IDLE_TIMEOUT);
		if (catch err = made_pool)
		{
			assert(false, "sql::create_pool failed: %s", err);
		}
		Pool* pool = made_pool;
		assert(pool.conns_pooled() == 0, "A new pool has no connections, but accounts for %d", pool.conns_pooled());

		sz opened = pool.warm_up(3);
		assert(opened == 3, "warm_up(3) should open 3 connections, but opened %d", opened);

		// They are idle, waiting to be taken, and the two other slots are free.
		assert(pool.conns_pooled() == 3, "After warm_up(3), the pool should account for 3 connections, but accounts for %d", pool.conns_pooled());
		assert(pool.conns_available() == 2, "After warm_up(3) on a pool of 5, 2 slots should be free, but %d are", pool.conns_available());
		assert(pool.conns_unused.len() == 3, "After warm_up(3), 3 connections should be idle, but %d are", pool.conns_unused.len());
		assert(pool.conns_inuse.len() == 0, "After warm_up(3), no connection should be in use, but %d are", pool.conns_inuse.len());
		assert(pool.conns_opening == 0, "After warm_up returns, no slot should still be reserved, but %d are", pool.conns_opening);
		assert(pool.conns_closed == 0, "warm_up closed %d connections", pool.conns_closed);

		// The next three acquires take the warmed connections, and open nothing.
		Connection[3] warmed;
		for (sz i = 0; i < 3; i++) warmed[i] = pool.conns_unused[i].conn;

		Connection[3] taken;
		for (sz i = 0; i < 3; i++)
		{
			Connection? acquired = pool.acquire();
			if (catch err = acquired)
			{
				assert(false, "pool.acquire failed: %s", err);
			}
			taken[i] = acquired;
		}

		assert(pool.conns_pooled() == 3, "Three acquires should reuse the warmed connections, but the pool accounts for %d", pool.conns_pooled());
		assert(pool.conns_available() == 2, "Three connections are taken, so 2 slots should be free, but %d are", pool.conns_available());
		assert(pool.conns_unused.len() == 0, "Every warmed connection was taken, but %d are still idle", pool.conns_unused.len());
		assert(same_connections(taken[..], warmed[..]), "acquire should hand out the warmed connections, not others");

		// They work, and they go back to the pool.
		for (sz i = 0; i < 3; i++)
		{
			if (catch err = taken[i].ping())
			{
				assert(false, "ping failed: %s", err);
			}
		}
		for (sz i = 0; i < 3; i++)
		{
			if (catch err = pool.release(taken[i]))
			{
				assert(false, "pool.release failed: %s", err);
			}
		}

		assert(pool.conns_pooled() == 3, "After the releases, the pool should account for 3 connections, but accounts for %d", pool.conns_pooled());
		assert(pool.conns_closed == 0, "The warmed connections were closed: %d", pool.conns_closed);

		if (catch err = pool.free())
		{
			assert(false, "pool.free failed: %s", err);
		}
	};
}

fn void test_warm_up_never_exceeds_capacity() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		Pool*? made_pool = sql::create_pool("postgres", connection_string(), 2, LONG_IDLE_TIMEOUT);
		if (catch err = made_pool)
		{
			assert(false, "sql::create_pool failed: %s", err);
		}
		Pool* pool = made_pool;

		// Asking for more than the pool may hold opens what it may hold.
		sz opened = pool.warm_up(10);
		assert(opened == 2, "warm_up(10) on a pool of 2 should open 2 connections, but opened %d", opened);
		assert(pool.conns_pooled() == 2, "The pool should account for 2 connections, but accounts for %d", pool.conns_pooled());
		assert(pool.conns_available() == 0, "The pool is full, but %d slots are free", pool.conns_available());

		// The pool is full: warming it up again opens nothing.
		opened = pool.warm_up(10);
		assert(opened == 0, "warm_up on a full pool should open nothing, but opened %d", opened);
		assert(pool.conns_pooled() == 2, "The pool should still account for 2 connections, but accounts for %d", pool.conns_pooled());

		// A connection in use takes its slot like an idle one: while both are
		// taken, there is nothing to warm either.
		Connection[2] held;
		for (sz i = 0; i < 2; i++)
		{
			Connection? acquired = pool.acquire();
			if (catch err = acquired)
			{
				assert(false, "pool.acquire failed: %s", err);
			}
			held[i] = acquired;
		}
		assert(pool.conns_pooled() == 2, "The pool should account for 2 connections, but accounts for %d", pool.conns_pooled());
		opened = pool.warm_up(10);
		assert(opened == 0, "warm_up on a pool whose connections are all in use should open nothing, but opened %d", opened);
		assert(pool.conns_pooled() == 2, "warm_up opened past the capacity: the pool accounts for %d connections", pool.conns_pooled());
		assert(pool.conns_available() == 0, "The pool is full, but %d slots are free", pool.conns_available());

		for (sz i = 0; i < 2; i++)
		{
			if (catch err = pool.release(held[i]))
			{
				assert(false, "pool.release failed: %s", err);
			}
		}
		if (catch err = pool.free())
		{
			assert(false, "pool.free failed: %s", err);
		}
	};
}

fn void test_warm_up_zero_opens_nothing() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		// Asking for nothing opens nothing, and the pool is as it was.
		Pool*? made_pool = sql::create_pool("postgres", connection_string(), 3, LONG_IDLE_TIMEOUT);
		if (catch err = made_pool)
		{
			assert(false, "sql::create_pool failed: %s", err);
		}
		Pool* pool = made_pool;
		sz opened = pool.warm_up(0);
		assert(opened == 0, "warm_up(0) should open nothing, but opened %d", opened);
		assert(pool.conns_pooled() == 0, "warm_up(0) left the pool accounting for %d connections", pool.conns_pooled());
		assert(pool.conns_available() == 3, "warm_up(0) should leave every slot free, but %d are", pool.conns_available());
		if (catch err = pool.free())
		{
			assert(false, "pool.free failed: %s", err);
		}

		// A pool with a zero idle timeout keeps nothing: it closes every
		// connection as soon as it is released. A connection opened by warm_up
		// would be closed by the next acquire, so warm_up opens none at all.
		Pool*? made_cold = sql::create_pool("postgres", connection_string(), 3, (Duration)0);
		if (catch err = made_cold)
		{
			assert(false, "sql::create_pool failed: %s", err);
		}
		Pool* cold = made_cold;
		opened = cold.warm_up(3);
		assert(opened == 0, "With a zero idle timeout, warm_up(3) should open nothing, but opened %d", opened);
		assert(cold.conns_pooled() == 0, "With a zero idle timeout, the pool should hold no connection, but accounts for %d", cold.conns_pooled());
		assert(cold.conns_closed == 0, "With a zero idle timeout, warm_up opened and closed %d connections", cold.conns_closed);
		assert(cold.conns_available() == 3, "With a zero idle timeout, every slot should be free, but only %d are", cold.conns_available());

		// The pool itself works as always: it opens a connection for the
		// acquire that needs one, and closes it on release.
		Connection? made_conn = cold.acquire();
		if (catch err = made_conn)
		{
			assert(false, "cold.acquire failed: %s", err);
		}
		Connection conn = made_conn;
		if (catch err = conn.ping())
		{
			assert(false, "ping failed: %s", err);
		}
		if (catch err = cold.release(conn))
		{
			assert(false, "cold.release failed: %s", err);
		}
		assert(cold.conns_closed == 1, "With a zero idle timeout, the connection should be closed on release: %d were closed", cold.conns_closed);
		assert(cold.conns_pooled() == 0, "With a zero idle timeout, the pool should hold no connection, but accounts for %d", cold.conns_pooled());

		if (catch err = cold.free())
		{
			assert(false, "cold.free failed: %s", err);
		}
	};
}

fn void test_warmed_connection_is_closed_after_idle_timeout() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		// A warmed connection is an idle connection like any other: the pool
		// closes it once it has been idle for max_idle_timeout.
		Pool*? made_pool = sql::create_pool("postgres", connection_string(), 2, IDLE_TIMEOUT);
		if (catch err = made_pool)
		{
			assert(false, "sql::create_pool failed: %s", err);
		}
		Pool* pool = made_pool;
		assert(pool.warm_up(2) == 2, "warm_up(2) should open 2 connections");

		// Right after the warm-up, before the idle timeout, they are handed out
		// again, and none is closed.
		Connection? made_early = pool.acquire();
		if (catch err = made_early)
		{
			assert(false, "pool.acquire failed: %s", err);
		}
		Connection early = made_early;
		assert(pool.conns_closed == 0, "A warmed connection was closed before the idle timeout: %d were closed", pool.conns_closed);
		assert(pool.conns_pooled() == 2, "Before the idle timeout, the warmed connections should be kept, but the pool accounts for %d", pool.conns_pooled());
		assert(pool.conns_unused.len() == 1, "One warmed connection was taken, so 1 should still be idle, but %d are", pool.conns_unused.len());
		if (catch err = pool.release(early))
		{
			assert(false, "pool.release failed: %s", err);
		}

		// After the idle timeout, the pool closes them, and opens a new one
		// for the acquire that needs it.
		thread::sleep_ms(1200);
		Connection? made_fresh = pool.acquire();
		if (catch err = made_fresh)
		{
			assert(false, "pool.acquire failed: %s", err);
		}
		Connection fresh = made_fresh;
		assert(pool.conns_closed == 2, "Two warmed connections were idle for longer than the idle timeout, but %d were closed", pool.conns_closed);
		assert(pool.conns_pooled() == 1, "A new connection should have taken the place of the closed ones, but the pool accounts for %d", pool.conns_pooled());
		if (catch err = fresh.ping())
		{
			assert(false, "ping failed: %s", err);
		}
		if (catch err = pool.release(fresh))
		{
			assert(false, "pool.release failed: %s", err);
		}

		if (catch err = pool.free())
		{
			assert(false, "pool.free failed: %s", err);
		}
	};
}

fn void test_warm_up_survives_unreachable_database() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		// Nothing answers on this address: every connect waits for the deadline
		// of the connect settings, and fails. That is not an error for the
		// pool, which comes up with no connection at all. The deadline is
		// shortened here — the connection string's `connect_timeout` is not
		// read by the bounded connect, and the default of the settings would
		// have every attempt wait fifteen seconds.
		sql_pq::connect_settings().connect_timeout = 300 * time::MS;
		defer sql_pq::connect_settings().connect_timeout = sql_pq::DEFAULT_CONNECT_TIMEOUT;

		Pool*? made_pool = sql::create_pool("postgres", UNREACHABLE, 2, LONG_IDLE_TIMEOUT);
		if (catch err = made_pool)
		{
			assert(false, "sql::create_pool failed: %s", err);
		}
		Pool* pool = made_pool;

		Time start = time::now();
		sz opened = pool.warm_up(2);
		Duration taken = time::now() - start;

		assert(opened == 0, "Nothing answers on %s, but warm_up says it opened %d connections", UNREACHABLE, opened);
		assert(taken < 3 * time::SEC, "warm_up(2) on an unreachable database took %d ms", taken.to_ms());

		// The pool is as it was: no connection, every slot free, and none
		// left reserved by a connect that failed.
		assert(pool.conns_pooled() == 0, "After warm_up on an unreachable database, the pool should hold no connection, but accounts for %d", pool.conns_pooled());
		assert(pool.conns_available() == 2, "After warm_up on an unreachable database, both slots should be free, but %d are", pool.conns_available());
		assert(pool.conns_opening == 0, "After warm_up returns, no slot should still be reserved, but %d are", pool.conns_opening);
		assert(pool.conns_closed == 0, "warm_up closed %d connections it had not opened", pool.conns_closed);

		// The pool is still usable. An acquire finds its slot empty and
		// connects again: the failure is that acquire's to answer, and it
		// gives the slot back.
		if (catch err = pool.acquire())
		{
			assert(err == sql::CONNECTION_FAILURE, "Unexpected fault: %s", err);
		}
		else
		{
			assert(false, "A connection was opened to %s", UNREACHABLE);
		}
		assert(pool.conns_pooled() == 0, "After the failed acquire, the pool should hold no connection, but accounts for %d", pool.conns_pooled());
		assert(pool.conns_available() == 2, "After the failed acquire, both slots should be free, but %d are", pool.conns_available());

		if (catch err = pool.free())
		{
			assert(false, "pool.free failed: %s", err);
		}

		// A pool on a database that answers, created the same way, comes up
		// with its connections and works.
		Pool*? made_live = sql::create_pool_fixed("postgres", connection_string(), 2, LONG_IDLE_TIMEOUT, (Duration)0, 2);
		if (catch err = made_live)
		{
			assert(false, "sql::create_pool_fixed failed: %s", err);
		}
		Pool* live = made_live;
		assert(live.conns_pooled() == 2, "A pool created on a database that answers should come up with 2 connections, but accounts for %d", live.conns_pooled());
		Connection? made_conn = live.acquire();
		if (catch err = made_conn)
		{
			assert(false, "live.acquire failed: %s", err);
		}
		Connection conn = made_conn;
		if (catch err = conn.ping())
		{
			assert(false, "ping failed: %s", err);
		}
		if (catch err = live.release(conn))
		{
			assert(false, "live.release failed: %s", err);
		}
		if (catch err = live.free())
		{
			assert(false, "live.free failed: %s", err);
		}
	};
}

fn void test_create_pool_fixed_opens_connections() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		// The connections are open when the pool comes back, before any acquire.
		Duration wait = 300 * time::MS;
		Pool*? made_pool = sql::create_pool_fixed("postgres", connection_string(), 3, LONG_IDLE_TIMEOUT, wait, 2);
		if (catch err = made_pool)
		{
			assert(false, "sql::create_pool_fixed failed: %s", err);
		}
		Pool* pool = made_pool;

		assert(pool.conns_pooled() == 2, "create_pool_fixed should open 2 connections, but the pool accounts for %d", pool.conns_pooled());
		assert(pool.conns_available() == 1, "create_pool_fixed opened 2 of 3 connections, but %d slots are free", pool.conns_available());
		assert(pool.conns_unused.len() == 2, "create_pool_fixed should leave 2 connections idle, but %d are", pool.conns_unused.len());
		assert(pool.conns_opening == 0, "create_pool_fixed returned while %d slots are still reserved", pool.conns_opening);

		// It is the pool create_pool_with_wait makes: it keeps its limits.
		assert(pool.max_open_conns == 3, "The capacity should be 3");
		assert(pool.max_idle_timeout == LONG_IDLE_TIMEOUT, "The pool should keep the idle timeout it was given");
		assert(pool.wait_timeout == wait, "The pool should keep the wait timeout it was given");

		// The first acquires take the connections that were opened, and open nothing.
		Connection[2] warmed;
		for (sz i = 0; i < 2; i++) warmed[i] = pool.conns_unused[i].conn;

		Connection[2] taken;
		for (sz i = 0; i < 2; i++)
		{
			Connection? acquired = pool.acquire();
			if (catch err = acquired)
			{
				assert(false, "pool.acquire failed: %s", err);
			}
			taken[i] = acquired;
		}

		assert(pool.conns_pooled() == 2, "Two acquires should reuse the opened connections, but the pool accounts for %d", pool.conns_pooled());
		assert(same_connections(taken[..], warmed[..]), "acquire should hand out the connections opened at creation, not others");
		for (sz i = 0; i < 2; i++)
		{
			if (catch err = taken[i].ping())
			{
				assert(false, "ping failed: %s", err);
			}
		}
		for (sz i = 0; i < 2; i++)
		{
			if (catch err = pool.release(taken[i]))
			{
				assert(false, "pool.release failed: %s", err);
			}
		}
		if (catch err = pool.free())
		{
			assert(false, "pool.free failed: %s", err);
		}

		// Asking for more than the pool may hold opens what it may hold.
		Pool*? made_full = sql::create_pool_fixed("postgres", connection_string(), 2, LONG_IDLE_TIMEOUT, (Duration)0, 5);
		if (catch err = made_full)
		{
			assert(false, "sql::create_pool_fixed failed: %s", err);
		}
		Pool* full = made_full;
		assert(full.conns_pooled() == 2, "create_pool_fixed asked for 5 connections on a pool of 2, which accounts for %d", full.conns_pooled());
		assert(full.conns_available() == 0, "The pool is full, but %d slots are free", full.conns_available());
		if (catch err = full.free())
		{
			assert(false, "full.free failed: %s", err);
		}

		// Asking for none gives the pool create_pool_with_wait gives: empty.
		Pool*? made_lazy = sql::create_pool_fixed("postgres", connection_string(), 2, LONG_IDLE_TIMEOUT, (Duration)0, 0);
		if (catch err = made_lazy)
		{
			assert(false, "sql::create_pool_fixed failed: %s", err);
		}
		Pool* lazy = made_lazy;
		assert(lazy.conns_pooled() == 0, "create_pool_fixed asked for no connection, but the pool accounts for %d", lazy.conns_pooled());
		assert(lazy.conns_available() == 2, "Every slot should be free, but only %d are", lazy.conns_available());
		if (catch err = lazy.free())
		{
			assert(false, "lazy.free failed: %s", err);
		}
	};
}

fn void test_warm_up_tries_each_slot_once() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		// The server refuses every connect, at once. However many connections
		// are asked for, each slot gets one attempt, and a failed one is not
		// tried again: a warm-up against a database that is down has to end.
		char[512] missing;
		Pool*? made_pool = sql::create_pool("postgres", missing_database(missing[..]), 3, LONG_IDLE_TIMEOUT);
		if (catch err = made_pool)
		{
			assert(false, "sql::create_pool failed: %s", err);
		}
		Pool* pool = made_pool;

		Time start = time::now();
		sz opened = pool.warm_up(sz::max);
		Duration taken = time::now() - start;

		assert(opened == 0, "The server refuses every connect, but warm_up says it opened %d connections", opened);
		// Without the limit on the attempts this call never returns. The bound
		// is generous: it is here for a warm-up that makes far too many
		// attempts, not to time the server.
		assert(taken < 30 * time::SEC, "warm_up against a database that refuses every connect took %d ms", taken.to_ms());
		assert(pool.conns_pooled() == 0, "The pool should hold no connection, but accounts for %d", pool.conns_pooled());
		assert(pool.conns_available() == 3, "Every slot should be free after the failed connects, but only %d are", pool.conns_available());
		assert(pool.conns_opening == 0, "After warm_up returns, no slot should still be reserved, but %d are", pool.conns_opening);

		// The slots are still there for an acquire, which tries again, and
		// answers the failure itself.
		if (catch err = pool.acquire())
		{
			assert(err == sql::CONNECTION_FAILURE, "Unexpected fault: %s", err);
		}
		else
		{
			assert(false, "A connection was opened to a database that does not exist");
		}
		assert(pool.conns_available() == 3, "After the failed acquire, every slot should be free, but only %d are", pool.conns_available());

		if (catch err = pool.free())
		{
			assert(false, "pool.free failed: %s", err);
		}
	};
}

// ---------------------------------------------------------------------------
// Threads
// ---------------------------------------------------------------------------

// How long a thread waits for a connection before it fails. A thread only
// waits this long when the pool lost a wake-up.
const Duration WAIT = 5 * time::SEC;

// How long the test waits for the threads of a pool to be done. They take a
// small fraction of that: reaching the limit means a thread is stuck.
const Duration LIMIT = 30 * time::SEC;

const int THREADS = 8;
const int ROUNDS = 200;
const sz POOL_SIZE = 4;

// How often the wake-up is attempted, since whether a thread waits at all
// depends on timing.
const int WAKE_ROUNDS = 5;

// The default stack of a thread is small, and libpq is not the only thing that
// runs on it.
const ThreadSettings THREAD_SETTINGS = { .stack_size = 4 * 1024 * 1024 };

// Marks the connections of the pool on the server, so that a test can count them.
const String MARK = "sql_c3_pool_boot_test";

// What the threads of a test share with the test thread.
struct Race
{
	Pool* pool;
	sz pool_size;

	// Set by the test once every thread is created, so that the threads and
	// the warm-up start together.
	Atomic{bool} start;

	// How many threads are done.
	Atomic{sz} finished;
}

// What a thread found in its rounds, read by the test after the join: a
// thread cannot assert, since that only works in the thread of the test.
struct Report
{
	Race* race;

	sz rounds_done;
	sz bad_counts;

	// The most the pool ever accounted for while this thread held a connection.
	sz highest_count;

	sz acquire_failures;
	sz ping_failures;
	sz release_failures;

	// The first fault the thread got. `failed` says whether there was one.
	bool failed;
	fault first_failure;
}

// An empty report for a thread about to run its rounds on `race`.
fn Report new_report(Race* race)
{
	return { .race = race, .first_failure = sql::UNKNOWN_ERROR };
}

fn void Report.note(&self, fault failure)
{
	if (!self.failed)
	{
		self.failed = true;
		self.first_failure = failure;
	}
}

// Takes a connection, tests it, and gives it back, ROUNDS times. Stops at the
// first failure. The thread needs no temp allocator: nothing it does with the
// pool or the connection uses one.
fn int run_rounds(void* arg)
{
	Report* report = arg;
	Race* race = report.race;

	// Every thread waits here, so that they all race the warm-up for the
	// slots of the pool at once.
	while (!race.start.load()) thread::yield();

	for (int round = 0; round < ROUNDS; round++)
	{
		Connection? taken = race.pool.acquire();
		if (catch err = taken)
		{
			report.acquire_failures++;
			report.note(err);
			break;
		}

		// This connection is one of them: the pool accounts for at least one,
		// and never for more than it may open.
		sz count = race.pool.conns_pooled();
		if (count == 0 || count > race.pool_size) report.bad_counts++;
		if (count > report.highest_count) report.highest_count = count;

		if (catch ping_err = taken.ping())
		{
			report.ping_failures++;
			report.note(ping_err);
			(void)race.pool.release(taken);
			break;
		}

		if (catch release_err = race.pool.release(taken))
		{
			report.release_failures++;
			report.note(release_err);
			break;
		}
		report.rounds_done++;
	}

	race.finished.add(1);
	return 0;
}

// Looks at what the threads reported. A thread is done only when it did all
// its rounds without a failure, and never saw the pool account for no
// connection, or for more than it may hold.
fn void check_reports(Report* reports)
{
	for (int i = 0; i < THREADS; i++)
	{
		Report* report = &reports[i];
		assert(!report.failed, "Thread %d failed: %s", i, report.first_failure);
		assert(report.rounds_done == (sz)ROUNDS, "Thread %d did %d of its %d rounds", i, report.rounds_done, ROUNDS);
		assert(report.bad_counts == 0, "Thread %d saw the pool without its own connection, or with more than the %d it may hold, %d times", i, POOL_SIZE, report.bad_counts);
		assert(report.highest_count <= POOL_SIZE, "Thread %d saw the pool account for %d connections, for a capacity of %d", i, report.highest_count, POOL_SIZE);
	}
}

// The connection string of the test database, with a name that marks every
// connection opened with it on the server.
fn String marked_connection_string(char[] buffer)
{
	String url = connection_string();
	return string::bformat(buffer, "%s%sapplication_name=%s", url, url.contains("?") ? "&" : "?", MARK);
}

// How many connections marked with `application_name` the server has, seen
// through a connection of its own, which carries no mark.
fn sz? backends_named(String application_name)
{
	Connection? opened = sql::open("postgres", connection_string());
	if (catch err = opened)
	{
		return err~;
	}
	Connection conn = opened;
	defer conn.close();
	Result? queried = conn.query("SELECT count(*)::int FROM pg_stat_activity WHERE application_name = $1", application_name);
	if (catch err = queried)
	{
		return err~;
	}
	Result res = queried;
	defer res.close();
	if (!res.next()) return sql::COMMAND_FAILED~;
	int count;
	if (catch err = res.scan(count))
	{
		return err~;
	}
	return (sz)count;
}

fn void test_pool_threads_race_with_warm_up() @test
{
	sz? made = backends_named(MARK);
	if (catch err = made)
	{
		assert(false, "backends_named failed: %s", err);
	}
	assert(made == 0, "Connections of an earlier run of this test are still open on the server");

	// The pool hands connections from one thread to another, the ones the
	// warm-up opens included: the test runs on the libc allocator, which every
	// thread shares, and asks the server whether every connection was closed.
	mem::@scoped(&allocators::LIBC_ALLOCATOR)
	{
		char[512] marked;
		Pool*? made_pool = sql::create_pool_with_wait("postgres", marked_connection_string(marked[..]),
			POOL_SIZE, LONG_IDLE_TIMEOUT, WAIT);
		if (catch err = made_pool)
		{
			assert(false, "sql::create_pool_with_wait failed: %s", err);
		}
		Pool* pool = made_pool;

		// The threads start first, and wait for the signal. Only then do the
		// warm-up and the rounds begin, together: eight threads and a warm-up
		// racing for four slots.
		Race race = { .pool = pool, .pool_size = POOL_SIZE };
		Report[THREADS] reports;
		Thread[THREADS] threads;
		for (int i = 0; i < THREADS; i++)
		{
			reports[i] = new_report(&race);
			if (catch err = threads[i].create(&run_rounds, &reports[i], THREAD_SETTINGS))
			{
				assert(false, "thread.create failed: %s", err);
			}
		}

		race.start.store(true);
		sz opened = pool.warm_up(POOL_SIZE);

		// The warm-up opened no more than the pool may hold, and left the pool
		// full: it opened four connections itself, or stopped because the
		// threads had taken every slot.
		assert(opened <= POOL_SIZE, "warm_up(%d) opened %d connections", POOL_SIZE, opened);
		assert(pool.conns_pooled() == POOL_SIZE, "After the warm-up, the pool should account for %d connections, but accounts for %d", POOL_SIZE, pool.conns_pooled());

		// While the threads go on, the pool never accounts for more than it
		// may hold, the connections of the warm-up among them.
		sz highest = pool.conns_pooled();
		Time limit = time::now() + LIMIT;
		while (race.finished.load() < (sz)THREADS && time::now() < limit)
		{
			sz count = pool.conns_pooled();
			if (count > highest) highest = count;
			thread::sleep_ms(1);
		}
		assert(race.finished.load() == (sz)THREADS, "Only %d of %d threads finished their rounds: the warm-up and the pool deadlock", race.finished.load(), THREADS);
		assert(highest <= POOL_SIZE, "With the threads and the warm-up racing, the pool accounted for %d connections, for a capacity of %d", highest, POOL_SIZE);

		foreach (&thread : threads)
		{
			if (catch err = thread.join())
			{
				assert(false, "thread.join failed: %s", err);
			}
		}
		check_reports(&reports);

		// Nothing is left in flight: every connection the pool accounts for
		// is idle, and none is being opened or released.
		sz idle = pool.conns_pooled();
		assert(pool.conns_inuse.len() == 0, "After the threads are done, %d connections should not be in use", pool.conns_inuse.len());
		assert(pool.conns_releasing.len() == 0, "After the threads are done, %d connections should not be on their way back", pool.conns_releasing.len());
		assert(pool.conns_opening == 0, "After the threads are done, %d slots should not be reserved", pool.conns_opening);
		assert(pool.conns_unused.len() == idle, "The pool accounts for %d connections, but has %d idle", idle, pool.conns_unused.len());

		// The pool has been used. A warm-up now fills exactly the slots that
		// are free, after closing whatever has expired meanwhile.
		sz closed_before = pool.conns_closed;
		sz topped = pool.warm_up(POOL_SIZE);
		sz expired = pool.conns_closed - closed_before;
		assert(topped + idle == POOL_SIZE + expired, "Of %d connections, %d were idle and %d had expired: warm_up should have opened %d, but opened %d", POOL_SIZE, idle, expired, POOL_SIZE - idle + expired, topped);
		assert(pool.conns_pooled() == POOL_SIZE, "After the warm-up, the pool should account for %d connections, but accounts for %d", POOL_SIZE, pool.conns_pooled());
		assert(pool.conns_unused.len() == POOL_SIZE, "After the warm-up, %d connections should be idle, but %d are", POOL_SIZE, pool.conns_unused.len());
		assert(pool.conns_opening == 0, "After the warm-up, %d slots should not be reserved", pool.conns_opening);

		if (catch err = pool.free())
		{
			assert(false, "pool.free failed: %s", err);
		}
	};

	// Every connection is closed, the warmed ones too. A backend disappears
	// from pg_stat_activity a moment after the client closes it, so give them
	// that moment.
	sz? made_open = backends_named(MARK);
	if (catch err = made_open)
	{
		assert(false, "backends_named failed: %s", err);
	}
	sz open = made_open;
	for (int i = 0; open > 0 && i < 30; i++)
	{
		thread::sleep_ms(100);
		sz? counted = backends_named(MARK);
		if (catch err = counted)
		{
			assert(false, "backends_named failed: %s", err);
		}
		open = counted;
	}
	assert(open == 0, "%d connections of the pool are still open on the server after free", open);
}

// A thread that calls `acquire` once and keeps what it got. `failed` says
// whether it got nothing, `failure` is then the fault, and `waited` is how
// long the call took.
struct Waiter
{
	Race* race;
	Duration waited;
	Connection conn;
	bool failed;
	fault failure;
}

fn Waiter new_waiter(Race* race)
{
	return { .race = race, .failure = sql::UNKNOWN_ERROR };
}

fn int acquire_once(void* arg)
{
	Waiter* waiter = arg;
	while (!waiter.race.start.load()) thread::yield();

	Time begin = time::now();
	Connection? taken = waiter.race.pool.acquire();
	waiter.waited = time::now() - begin;
	if (catch err = taken)
	{
		waiter.failed = true;
		waiter.failure = err;
	}
	else
	{
		waiter.conn = taken;
	}
	return 0;
}

fn void test_acquire_waiting_for_a_slot_is_woken_by_warm_up() @test
{
	// One thread opens the connection and another takes it, so the test runs
	// on the libc allocator, which every thread shares.
	mem::@scoped(&allocators::LIBC_ALLOCATOR)
	{
		// The test database, and the same server with a database that does
		// not exist: there, every connect fails at once.
		char[512] missing;
		String[2] urls;
		urls[0] = connection_string();
		urls[1] = missing_database(missing[..]);

		// Whether the thread waits at all depends on timing, so the round is
		// run more than once. It never fails for that reason: a thread that
		// comes too late to wait finds the slot free, or taken, and needs no
		// wake-up.
		for (int round = 0; round < WAKE_ROUNDS; round++)
		{
			for (int failing = 0; failing < 2; failing++)
			{
				// A pool with one slot. The warm-up takes the slot and
				// connects, and the thread calls acquire while it does: it
				// finds the slot taken, and waits.
				Race race = { .pool_size = 1 };
				Pool*? made_pool = sql::create_pool_with_wait("postgres", urls[failing], 1, LONG_IDLE_TIMEOUT, WAIT);
				if (catch err = made_pool)
				{
					assert(false, "sql::create_pool_with_wait failed: %s", err);
				}
				Pool* pool = made_pool;
				race.pool = pool;
				Waiter waiter = new_waiter(&race);
				Thread thread;
				if (catch err = thread.create(&acquire_once, &waiter, THREAD_SETTINGS))
				{
					assert(false, "thread.create failed: %s", err);
				}

				race.start.store(true);
				sz opened = pool.warm_up(1);
				if (catch err = thread.join())
				{
					assert(false, "thread.join failed: %s", err);
				}

				// The thread did not wait for its whole timeout, which is what
				// it does when nobody wakes it: the warm-up woke it when its
				// connection was in the pool, or when its connect had failed
				// and the slot was free again. A thread that is woken up needs
				// no more than the connects, however slow the machine.
				String database = failing == 0 ? "test" : "missing";
				assert(waiter.waited < WAIT, "Round %d, %s database: acquire took %d ms of the %d ms it waits when nobody wakes it, so the warm-up did not wake the thread up", round, database, waiter.waited.to_ms(), WAIT.to_ms());
				assert(opened <= 1, "warm_up(1) opened %d connections", opened);
				assert(pool.conns_opening == 0, "After the warm-up and the acquire, %d slots should not be reserved", pool.conns_opening);

				if (failing == 0)
				{
					// The database answers: the thread got a connection, the
					// warmed one or the one it opened itself.
					assert(!waiter.failed, "Round %d: the thread got no connection from the test database: %s", round, waiter.failure);
					if (catch err = pool.release(waiter.conn))
					{
						assert(false, "pool.release failed: %s", err);
					}
					assert(pool.conns_pooled() == 1, "The pool should hold the one connection, but accounts for %d", pool.conns_pooled());
				}
				else
				{
					// The database does not exist: the warm-up opened nothing,
					// and the thread, woken up on the free slot, tried in turn
					// and failed too.
					assert(opened == 0, "Round %d: the database does not exist, but warm_up opened %d connections", round, opened);
					assert(waiter.failed, "Round %d: the thread got a connection to a database that does not exist", round);
					assert(waiter.failure == sql::CONNECTION_FAILURE, "Round %d: unexpected fault: %s", round, waiter.failure);
					assert(pool.conns_pooled() == 0, "The pool should hold no connection, but accounts for %d", pool.conns_pooled());
					assert(pool.conns_available() == 1, "After the failed connects, the slot should be free");
				}

				if (catch err = pool.free())
				{
					assert(false, "pool.free failed: %s", err);
				}
			}
		}
	};
}
