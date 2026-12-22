// Tests of the connection pool that need more than one thread.
//
// The leak tracker of a test is per thread: it reports as a leak whatever one
// thread allocates and another one frees. A pool hands connections across
// threads by design, so none of these tests is wrapped in
// mem::@report_heap_allocs_in_scope. The one that lets threads open and close
// real connections runs on the libc allocator, which every thread shares, and
// asks the server instead whether every connection was closed in the end.
module poolthreadtest @feat(!NO_PQ);

import std::collections::maybe;
import std::core::string;
import std::thread;
import std::time;
import sql;
import testconfig;

// An idle connection is closed after this long.
const Duration IDLE_TIMEOUT = 1000 * time::MS;

// How long a thread waits for a connection before it fails. A thread only
// waits this long when the pool lost a wake-up, which is what these tests are
// here to catch.
const Duration WAIT = 5 * time::SEC;

// The default stack of a thread is small, and libpq is not the only thing that
// runs on it.
const ThreadSettings THREAD_SETTINGS = { .stack_size = 4 * 1024 * 1024 };

// Marks the connections of a pool on the server, so that a test can count them.
const String MARK = "sql_c3_pool_test";

fn String connection_string()
{
	return testconfig::connection_string("SQL_C3_TEST_PG", "postgres://postgres@localhost/postgres");
}

// ---------------------------------------------------------------------------
// Threads
// ---------------------------------------------------------------------------

// The drivers use the temp allocator, and a thread that is not the main one
// may only do that once it says so, as the threads of std::thread::ThreadPool
// do. Every thread of these tests starts here.
fn void thread_start()
{
	allocators::auto_create_temp = true;
}

// Ends a thread of these tests, releasing the memory of its temp allocator.
fn int thread_end()
{
	allocators::destroy_temp_allocators();
	return 0;
}

// A thread cannot assert: that only works in the thread of the test. Each
// thread keeps what went wrong, and the test looks at it after the join.
struct Rounds
{
	Pool* pool;
	sz pool_size;

	sz rounds_done;
	sz acquire_failures;
	sz query_failures;
	sz release_failures;

	// Rounds after which the pool did not account for the connection of this
	// thread, and the most it ever accounted for at once.
	sz bad_counts;
	sz highest_count;

	// The first fault a thread got. `failed` says whether there was one.
	bool failed;
	fault first_failure;
}

// Starts the rounds of `pool` for a thread: an empty report.
fn Rounds new_rounds(Pool* pool, sz pool_size)
{
	return { .pool = pool, .pool_size = pool_size, .first_failure = sql::UNKNOWN_ERROR };
}

fn void Rounds.note(&self, fault failure)
{
	if (!self.failed)
	{
		self.failed = true;
		self.first_failure = failure;
	}
}

// Looks at what the threads reported. A thread is done only when it did all its
// rounds, and never saw the pool account for no connection, or for more than
// it may hold.
fn void check_rounds(Rounds* rounds, sz pool_size)
{
	for (int i = 0; i < THREADS; i++)
	{
		Rounds* round = &rounds[i];
		assert(!round.failed, "Thread %d failed: %s", i, round.first_failure);
		assert(round.rounds_done == ROUNDS, "Thread %d did %d of its %d rounds", i, round.rounds_done, ROUNDS);
		assert(round.bad_counts == 0, "Thread %d saw the pool without its own connection, or with more than the %d it may hold, %d times", i, pool_size, round.bad_counts);
		assert(round.highest_count <= pool_size, "Thread %d saw the pool account for %d connections, for a capacity of %d", i, round.highest_count, pool_size);
	}
}

// Takes a connection, runs a statement on it and gives it back, ROUNDS times.
// Stops at the first failure.
fn int run_rounds(void* arg)
{
	thread_start();
	Rounds* rounds = arg;
	for (int round = 0; round < ROUNDS; round++)
	{
		Connection? taken = rounds.pool.acquire();
		if (catch err = taken)
		{
			rounds.acquire_failures++;
			rounds.note(err);
			break;
		}

		// This connection is one of them: the pool accounts for at least one,
		// and never for more than it may open.
		sz count = rounds.pool.conns_pooled();
		if (count == 0 || count > rounds.pool_size) rounds.bad_counts++;
		if (count > rounds.highest_count) rounds.highest_count = count;

		Result? res = taken.query("SELECT 1");
		if (catch res)
		{
			rounds.query_failures++;
			rounds.note(@catch(res));
			(void)rounds.pool.release(taken);
			break;
		}
		res.close();

		if (catch err = rounds.pool.release(taken))
		{
			rounds.release_failures++;
			rounds.note(err);
			break;
		}
		rounds.rounds_done++;
	}
	return thread_end();
}

// Calls `acquire` once, and keeps what it got. `failed` says whether it got
// nothing, and `failure` is then the fault.
struct Acquirer
{
	Pool* pool;
	Connection conn;
	bool failed;
	fault failure;
}

// An Acquirer for `pool`, before the thread runs.
fn Acquirer new_acquirer(Pool* pool)
{
	return { .pool = pool, .failure = sql::UNKNOWN_ERROR };
}

fn int acquire_once(void* arg)
{
	thread_start();
	Acquirer* acquirer = arg;
	Connection? taken = acquirer.pool.acquire();
	if (catch err = taken)
	{
		acquirer.failed = true;
		acquirer.failure = err;
	}
	else
	{
		acquirer.conn = taken;
	}
	return thread_end();
}

// Releases a connection after `after`, or at once when that is zero.
struct Releaser
{
	Pool* pool;
	Connection conn;
	Duration after;
	sz failures;
}

fn int release_later(void* arg)
{
	thread_start();
	Releaser* releaser = arg;
	if (releaser.after > time::DURATION_ZERO) thread::sleep(releaser.after);
	if (catch releaser.pool.release(releaser.conn)) releaser.failures++;
	return thread_end();
}

// ---------------------------------------------------------------------------
// A driver for tests that need the database to be slow or broken
// ---------------------------------------------------------------------------
//
// Its connections are slots of a static array, not allocations: threads may
// open and close them whatever allocator a test runs with. The driver counts
// what it is asked to do, so that a test can check what the pool did.

const String FAKE_DRIVER = "fake";

// More than any pool in these tests holds, so that running out is a bug of the test.
const int FAKE_SLOTS = 16;

// One row, with one integer column.
struct FakeResult (sql::Result)
{
	bool done;
}

struct FakeConnection (sql::Connection)
{
	bool used;
	bool open;
	bool tx;
	FakeResult result;
	Allocator last_arena;
	sz closes;
}

struct FakeDriver (sql::Driver)
{
	int _unused;
}

// The driver and its connections, for the whole process.
FakeDriver fake_driver;
FakeState fake;

struct FakeState
{
	Mutex mu;
	FakeConnection[FAKE_SLOTS] conns;

	// What the database does. Set before the pool is used.
	Duration open_delay;
	Duration rollback_delay;
	bool fail_rollback;

	// What the pool did.
	sz opens;
	sz closes;
	sz open_now;
	sz highest_open;
	sz opening;
	sz rolling_back;

	// Things that must never happen, such as closing a connection twice.
	sz errors;

	// The connection that open answered last.
	FakeConnection* last_opened;
}

// Registers the driver if needed, makes it answer at once and succeed at
// everything, and forgets every connection it handed out. Call it while no
// thread is using the driver.
fn void use_fake_driver()
{
	static bool registered = false;
	if (!registered)
	{
		sql::register_driver(FAKE_DRIVER, &fake_driver);
		registered = true;
	}
	if (!fake.mu.is_initialized()) fake.mu.init()!!;
	fake.mu.lock();
	foreach (&conn : fake.conns)
	{
		*conn = {};
	}
	fake.open_delay = time::DURATION_ZERO;
	fake.rollback_delay = time::DURATION_ZERO;
	fake.fail_rollback = false;
	fake.opens = 0;
	fake.closes = 0;
	fake.open_now = 0;
	fake.highest_open = 0;
	fake.opening = 0;
	fake.rolling_back = 0;
	fake.errors = 0;
	fake.last_opened = null;
	fake.mu.unlock();
}

fn void fake_set_open_delay(Duration delay)
{
	fake.mu.lock();
	fake.open_delay = delay;
	fake.mu.unlock();
}

fn void fake_set_rollback_delay(Duration delay)
{
	fake.mu.lock();
	fake.rollback_delay = delay;
	fake.mu.unlock();
}

fn sz fake_opening()
{
	fake.mu.lock();
	sz opening = fake.opening;
	fake.mu.unlock();
	return opening;
}

fn sz fake_rolling_back()
{
	fake.mu.lock();
	sz rolling_back = fake.rolling_back;
	fake.mu.unlock();
	return rolling_back;
}

fn sql::Connection? FakeDriver.open(&self, String connection_string) @dynamic
{
	fake.mu.lock();
	Duration delay = fake.open_delay;
	fake.opening++;
	fake.mu.unlock();
	if (delay > time::DURATION_ZERO) thread::sleep(delay);

	fake.mu.lock();
	fake.opening--;
	// A new connection takes a slot that was never used before one that a
	// closed connection left, so that it is never the same as an older one.
	FakeConnection* found = null;
	foreach (&conn : fake.conns)
	{
		if (conn.used) continue;
		conn.used = true;
		conn.open = true;
		fake.opens++;
		fake.open_now++;
		if (fake.open_now > fake.highest_open) fake.highest_open = fake.open_now;
		fake.last_opened = conn;
		found = conn;
		break;
	}
	foreach (&conn : fake.conns)
	{
		if (found || conn.open) continue;
		conn.open = true;
		fake.opens++;
		fake.open_now++;
		if (fake.open_now > fake.highest_open) fake.highest_open = fake.open_now;
		fake.last_opened = conn;
		found = conn;
	}
	fake.mu.unlock();
	// Every slot is in use: the test asked for more than FAKE_SLOTS connections at once.
	if (!found) return sql::CONNECTION_FAILURE~;
	return found;
}

fn void FakeDriver.free(&self) @dynamic
{
}

fn void FakeConnection.close(&self) @dynamic
{
	fake.mu.lock();
	self.closes++;
	if (self.open)
	{
		self.open = false;
		fake.closes++;
		fake.open_now--;
	}
	else
	{
		// Closing a connection that is already closed.
		fake.errors++;
	}
	fake.mu.unlock();
}

fn void? FakeConnection.ping(&self) @dynamic
{
	if (!self.open) return sql::CONNECTION_FAILURE~;
}

fn sql::Result? FakeConnection.query(&self, String command, args...) @dynamic
{
	return self.query_in(mem, command, ...args);
}

fn sql::Result? FakeConnection.query_in(&self, Allocator arena, String command, args...) @dynamic
{
	self.last_arena = arena;
	if (!self.open)
	{
		fake.mu.lock();
		fake.errors++;
		fake.mu.unlock();
		return sql::CONNECTION_FAILURE~;
	}
	self.result.done = false;
	return &self.result;
}

fn sz? FakeConnection.exec(&self, String command, args...) @dynamic
{
	return self.exec_in(mem, command, ...args);
}

fn sz? FakeConnection.exec_in(&self, Allocator arena, String command, args...) @dynamic
{
	self.last_arena = arena;
	if (!self.open) return sql::CONNECTION_FAILURE~;
	return 0;
}

fn String FakeConnection.last_error(&self) @dynamic
{
	return "the fake driver has no details";
}

fn String FakeConnection.last_sqlstate(&self) @dynamic
{
	return "";
}

fn bool FakeConnection.is_dead(&self) @dynamic
{
	return false;
}

fn void? FakeConnection.tx_begin(&self) @dynamic
{
	if (!self.open) return sql::CONNECTION_FAILURE~;
	if (self.tx) return sql::TX_ALREADY_IN_PROGRESS~;
	self.tx = true;
}

fn void? FakeConnection.tx_commit(&self) @dynamic
{
	if (!self.open) return sql::CONNECTION_FAILURE~;
	self.tx = false;
}

fn void? FakeConnection.tx_rollback(&self) @dynamic
{
	if (!self.open) return sql::CONNECTION_FAILURE~;
	fake.mu.lock();
	Duration delay = fake.rollback_delay;
	bool fail = fake.fail_rollback;
	fake.rolling_back++;
	fake.mu.unlock();
	if (delay > time::DURATION_ZERO) thread::sleep(delay);
	fake.mu.lock();
	fake.rolling_back--;
	fake.mu.unlock();

	// As on a connection that is gone: the transaction stays open.
	if (fail) return sql::COMMAND_FAILED~;
	self.tx = false;
}

fn bool FakeConnection.tx_in_progress(&self) @dynamic
{
	return self.tx;
}

fn sz FakeResult.num_columns(&self) @dynamic
{
	return 1;
}

fn String? FakeResult.column_name(&self, sz fieldnum) @dynamic
{
	if (fieldnum != 0)
	{
		return sql::ILLEGAL_COLUMN_ACCESS~;
	}
	return "?column?";
}

fn sz? FakeResult.column_index(&self, String name) @dynamic
{
	if (name == "?column?")
	{
		return 0;
	}
	return NOT_FOUND~;
}

fn bool FakeResult.next(&self) @dynamic
{
	if (self.done) return false;
	self.done = true;
	return true;
}

fn void? FakeResult.scan(&self, dests...) @dynamic
{
	foreach (idx, dest : dests)
	{
		self.scan_field((sz)idx, dest)!;
	}
}

fn void? FakeResult.scan_field(&self, sz fieldnum, any dest) @dynamic
{
	if (fieldnum != 0) return sql::ILLEGAL_COLUMN_ACCESS~;
	if (!self.done) return sql::UNKNOWN_ERROR~;
	sql::convert_value("1", false, dest)!;
}

// The text of the one column, as `scan_field` reads it, where there is a row
// and a column to read: nothing elsewhere.
fn Maybe{String}? FakeResult.column_text(&self, sz fieldnum) @dynamic
{
	if (fieldnum != 0 || !self.done)
	{
		return sql::ILLEGAL_COLUMN_ACCESS~;
	}
	return maybe::value{String}("1");
}

fn bool? FakeResult.column_is_null(&self, sz fieldnum) @dynamic
{
	if (fieldnum != 0 || !self.done)
	{
		return sql::ILLEGAL_COLUMN_ACCESS~;
	}
	return false;
}

fn sql::AnswerSize? FakeResult.answer_size(&self) @dynamic
{
	return sql::NOT_IMPLEMENTED~;
}

fn void FakeResult.close(&self) @dynamic
{
}

// The fake database never fails while producing its row: the result ends by
// running out of rows. Required by `sql::Result`, like every method above.
fn void? FakeResult.finished(&self) @dynamic
{
	return;
}

// ---------------------------------------------------------------------------
// The server's point of view
// ---------------------------------------------------------------------------

// How many connections marked with `application_name` the server has, seen
// through a connection of its own, which carries no mark.
fn sz? backends_named(String application_name)
{
	Connection conn = sql::open("postgres", connection_string())!;
	defer conn.close();
	Result res = conn.query("SELECT count(*)::int FROM pg_stat_activity WHERE application_name = $1", application_name)!;
	defer res.close();
	if (!res.next()) return sql::COMMAND_FAILED~;
	int count;
	res.scan(count)!;
	return (sz)count;
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

const int THREADS = 16;
const int ROUNDS = 200;
const sz POOL_SIZE = 3;

// Runs THREADS threads that each do their rounds on `pool`, and waits for
// them. Every thread reports into `rounds`.
fn void run_threads(Pool* pool, sz pool_size, Rounds* rounds)
{
	Thread[THREADS] threads;
	for (int i = 0; i < THREADS; i++)
	{
		rounds[i] = new_rounds(pool, pool_size);
		threads[i].create(&run_rounds, &rounds[i], THREAD_SETTINGS)!!;
	}
	foreach (&thread : threads) thread.join()!!;
}

// The connection string of the test database, with a name that marks every
// connection opened with it on the server.
fn String marked_connection_string(char[] buffer)
{
	String url = connection_string();
	return string::bformat(buffer, "%s%sapplication_name=%s", url, url.contains("?") ? "&" : "?", MARK);
}

fn void test_pool_exec_in_forwards_the_arena() @test
{
	use_fake_driver();
	sql::Pool*? made = sql::create_pool(FAKE_DRIVER, "", 1, IDLE_TIMEOUT);
	if (catch err = made) { assert(false, "creating the fake pool failed: %s", err); }
	sql::Pool* pool = made;

	@pool()
	{
		sz? affected = sql::pool_exec_in(tmem, pool, "");
		if (catch err = affected) { assert(false, "pool_exec_in failed: %s", err); }
		sz rows = affected;
		assert(rows == 0, "The fake exec should affect zero rows, got %d", rows);
		assert(fake.last_opened != null, "The fake pool should have opened a connection");
		assert(fake.last_opened.last_arena.ptr == tmem.ptr,
			"pool_exec_in should forward the allocator to the connection");
		assert(pool.conns_inuse.len() == 0, "pool_exec_in should give the connection back");
	};

	if (catch err = pool.free()) { assert(false, "freeing the fake pool failed: %s", err); }
}

fn void test_pool_threads_share_connections() @test
{
	assert(backends_named(MARK)!! == 0, "Connections of an earlier run of this test are still open on the server");

	// The pool hands connections from one thread to another: one opens a
	// connection, another may close it. The tracker of the test would report
	// that as a leak, and crash on a free of what it did not track, so the test
	// runs on the libc allocator, which every thread shares.
	mem::@scoped(&allocators::LIBC_ALLOCATOR)
	{
		char[512] marked;
		Pool* pool = sql::create_pool_with_wait("postgres", marked_connection_string(marked[..]),
			POOL_SIZE, IDLE_TIMEOUT, WAIT)!!;

		// Every thread takes a connection, runs a statement, and gives it back.
		// With three connections for sixteen threads, most of them wait for one.
		Rounds[THREADS] rounds;
		run_threads(pool, POOL_SIZE, &rounds);
		check_rounds(&rounds, POOL_SIZE);

		assert(pool.conns_pooled() <= POOL_SIZE, "After the threads are done, the pool accounts for %d connections, for a capacity of %d", pool.conns_pooled(), POOL_SIZE);
		assert(pool.conns_inuse.len() == 0, "After the threads are done, %d connections should still be in use", pool.conns_inuse.len());

		pool.free()!!;
	};

	// Every connection is closed. A backend disappears from pg_stat_activity a
	// moment after the client closes it, so give them that moment.
	sz open = backends_named(MARK)!!;
	for (int i = 0; open > 0 && i < 30; i++)
	{
		thread::sleep_ms(100);
		open = backends_named(MARK)!!;
	}
	assert(open == 0, "%d connections of the pool are still open on the server after free", open);
}

fn void test_pool_threads_never_open_too_many() @test
{
	// Every released connection is closed and every acquire opens a new one,
	// which takes a while: threads constantly reserve a slot, connect outside
	// of the mutex, and wake each other up. The driver counts how many
	// connections were open at the same time: never more than the pool may
	// hold, however many threads race for a slot.
	use_fake_driver();
	fake_set_open_delay(time::MS);

	sz capacity = 3;
	Pool* pool = sql::create_pool_with_wait(FAKE_DRIVER, "", capacity, (Duration)0, WAIT)!!;

	Rounds[THREADS] rounds;
	run_threads(pool, capacity, &rounds);
	check_rounds(&rounds, capacity);

	// Nothing was kept: as many connections were closed as were opened.
	fake.mu.lock();
	sz opens = fake.opens;
	sz closes = fake.closes;
	sz open_now = fake.open_now;
	sz highest_open = fake.highest_open;
	sz errors = fake.errors;
	fake.mu.unlock();
	assert(pool.conns_pooled() == 0, "No connection is kept, but the pool accounts for %d", pool.conns_pooled());
	assert(highest_open <= capacity, "The driver had %d connections open at the same time, for a capacity of %d", highest_open, capacity);
	assert(opens == (sz)(THREADS * ROUNDS), "Every round opens a connection: %d were opened for %d rounds", opens, THREADS * ROUNDS);
	assert(closes == opens, "%d connections were opened and %d were closed", opens, closes);
	assert(open_now == 0, "%d connections were left open", open_now);
	assert(errors == 0, "The pool did %d things it never may, such as closing a connection twice", errors);

	pool.free()!!;
}

fn void test_pool_waits_for_release() @test
{
	// The pool is full and another thread holds the connection: acquire waits,
	// and gets the connection when the thread releases it.
	Pool* pool = sql::create_pool_with_wait("postgres", connection_string(), 1, IDLE_TIMEOUT, WAIT)!!;

	Connection conn = pool.acquire()!!;
	Releaser releaser = { .pool = pool, .conn = conn, .after = 200 * time::MS };
	Thread thread;
	thread.create(&release_later, &releaser, THREAD_SETTINGS)!!;

	Time start = time::now();
	Connection second = pool.acquire()!!;
	Duration waited = time::now() - start;
	thread.join()!!;

	assert(waited >= 150 * time::MS, "The connection is released after %d ms, but acquire answered after %d ms", releaser.after.to_ms(), waited.to_ms());
	assert(waited < 2 * time::SEC, "The connection was released after %d ms, but acquire waited %d ms", releaser.after.to_ms(), waited.to_ms());
	assert(releaser.failures == 0, "The release failed %d times", releaser.failures);
	assert(second == conn, "acquire should have gotten the connection that was released, not another one");
	assert(pool.conns_pooled() == 1, "The pool should hold the one connection, but accounts for %d", pool.conns_pooled());
	second.ping()!!;

	pool.release(second)!!;
	pool.free()!!;
}

fn void test_pool_slow_connect_does_not_block() @test
{
	// A connect may take seconds. The pool opens the connection outside of its
	// mutex, so the thread that connects holds nobody up.
	use_fake_driver();
	Pool* pool = sql::create_pool(FAKE_DRIVER, "", 2, IDLE_TIMEOUT)!!;

	Connection first = pool.acquire()!!;

	// Another thread takes the free slot, and its connect is slow.
	fake_set_open_delay(500 * time::MS);
	Acquirer acquirer = new_acquirer(pool);
	Thread thread;
	thread.create(&acquire_once, &acquirer, THREAD_SETTINGS)!!;

	// Wait for the connect to be in progress.
	Time limit = time::now() + 2 * time::SEC;
	while (fake_opening() == 0 && time::now() < limit) thread::sleep_ms(1);
	assert(fake_opening() == 1, "The thread did not start connecting");

	// Everything this thread does with the pool from here on goes while the
	// connect is in progress, and none of it may wait for it.
	Time start = time::now();
	sz pooled = pool.conns_pooled();
	sz available = pool.conns_available();
	pool.release(first)!!;
	Connection again = pool.acquire()!!;
	Duration taken = time::now() - start;

	assert(taken < 400 * time::MS, "The connect takes %d ms, and the pool kept this thread waiting for %d ms", 500, taken.to_ms());

	// The slot is reserved while the connection is opened: it is not available.
	assert(pooled == 2, "One connection is in use and one is being opened: the pool should account for 2, but accounts for %d", pooled);
	assert(available == 0, "The slot of the connection being opened should not be available");

	// The released connection was handed out again, not the one being opened.
	assert(again == first, "The released connection should be handed out again");
	assert(fake_opening() == 1, "The connect should still be in progress");

	thread.join()!!;
	assert(!acquirer.failed, "The thread did not get a connection: %s", acquirer.failure);
	assert(acquirer.conn != first, "The thread should have gotten the connection it opened");
	assert(pool.conns_pooled() == 2, "The pool should hold two connections, but accounts for %d", pool.conns_pooled());

	pool.release(again)!!;
	pool.free()!!;

	fake.mu.lock();
	sz open_now = fake.open_now;
	sz errors = fake.errors;
	fake.mu.unlock();
	assert(open_now == 0, "%d connections were left open", open_now);
	assert(errors == 0, "The pool did %d things it never may, such as closing a connection twice", errors);
}

fn void test_pool_slow_rollback_does_not_block() @test
{
	// The rollback of a transaction left open on a released connection may
	// take as long as a connect. It too runs outside of the mutex of the pool.
	use_fake_driver();
	fake_set_rollback_delay(500 * time::MS);
	Pool* pool = sql::create_pool(FAKE_DRIVER, "", 2, IDLE_TIMEOUT)!!;

	Connection with_tx = pool.acquire()!!;
	Connection plain = pool.acquire()!!;
	with_tx.tx_begin()!!;

	// Another thread gives back the connection with the open transaction.
	Releaser releaser = { .pool = pool, .conn = with_tx };
	Thread thread;
	thread.create(&release_later, &releaser, THREAD_SETTINGS)!!;

	// Wait for the rollback to be in progress.
	Time limit = time::now() + 2 * time::SEC;
	while (fake_rolling_back() == 0 && time::now() < limit) thread::sleep_ms(1);
	assert(fake_rolling_back() == 1, "The thread did not start rolling back");

	// Everything this thread does with the pool from here on goes while the
	// rollback is in progress, and none of it may wait for it.
	Time start = time::now();
	sz pooled = pool.conns_pooled();
	sz available = pool.conns_available();
	Connection? third = pool.acquire();
	pool.release(plain)!!;
	Connection again = pool.acquire()!!;
	Duration taken = time::now() - start;

	assert(taken < 400 * time::MS, "The rollback takes %d ms, and the pool kept this thread waiting for %d ms", 500, taken.to_ms());

	// The connection keeps its slot until the rollback is done: the pool is
	// full, although the caller has let go of the connection.
	assert(pooled == 2, "One connection is in use and one is being released: the pool should account for 2, but accounts for %d", pooled);
	assert(available == 0, "The slot of the connection being released should not be available");
	if (catch candidate = third)
	{
		assert(candidate == sql::POOL_EXHAUSTED, "Unexpected fault: %s", candidate);
	}
	else
	{
		assert(false, "A connection is being released: its slot is still taken, so acquire should not open a third one");
	}

	// The other connection was handed out again, not the one being released.
	assert(again == plain, "The released connection should be handed out again");
	assert(fake_rolling_back() == 1, "The rollback should still be in progress");

	thread.join()!!;
	assert(releaser.failures == 0, "The release failed %d times", releaser.failures);

	// The transaction was rolled back while the others went ahead.
	Connection clean = pool.acquire()!!;
	assert(clean == with_tx, "The released connection should be in the pool");
	assert(!clean.tx_in_progress(), "The connection came back with its transaction still open");

	pool.release(again)!!;
	pool.release(clean)!!;
	pool.free()!!;
}

fn void test_pool_discards_connection_whose_rollback_fails() @test
{
	// A connection whose transaction cannot be rolled back cannot be trusted:
	// it is closed instead of being pooled, and the thread waiting for a
	// connection gets one of its own.
	use_fake_driver();
	Pool* pool = sql::create_pool_with_wait(FAKE_DRIVER, "", 1, IDLE_TIMEOUT, WAIT)!!;

	Connection conn = pool.acquire()!!;
	conn.tx_begin()!!;
	fake.mu.lock();
	fake.fail_rollback = true;
	fake.mu.unlock();

	// Let another thread wait for the only connection of the pool.
	Acquirer waiter = new_acquirer(pool);
	Thread thread;
	thread.create(&acquire_once, &waiter, THREAD_SETTINGS)!!;
	thread::sleep_ms(100);

	// release answers the fault of the rollback, and the connection is gone.
	if (catch err = pool.release(conn))
	{
		assert(err == sql::COMMAND_FAILED, "Unexpected fault: %s", err);
	}
	else
	{
		assert(false, "The rollback failed: release should answer its fault");
	}
	assert(pool.conns_closed == 1, "The connection whose rollback failed should have been closed, %d were", pool.conns_closed);
	assert(pool.conns_pooled() == 0, "The connection whose rollback failed went back to the pool");
	assert(pool.conns_available() == 1, "The slot of the discarded connection should be free");

	// The waiting thread wakes up on the free slot, and opens a connection.
	thread.join()!!;
	assert(!waiter.failed, "The waiting thread did not get a connection: %s", waiter.failure);
	assert(waiter.conn != conn, "The waiting thread got the connection that was discarded");
	assert(!waiter.conn.tx_in_progress(), "The waiting thread got a connection with a transaction open");
	waiter.conn.ping()!!;

	pool.release(waiter.conn)!!;
	pool.free()!!;

	fake.mu.lock();
	sz open_now = fake.open_now;
	sz opens = fake.opens;
	sz closes = fake.closes;
	sz errors = fake.errors;
	fake.mu.unlock();
	assert(opens == 2, "Two connections should have been opened: the discarded one and the one of the waiting thread, but %d were", opens);
	assert(closes == 2, "Both connections should have been closed, but %d were", closes);
	assert(open_now == 0, "%d connections were left open", open_now);
	assert(errors == 0, "The pool did %d things it never may, such as closing a connection twice", errors);
}
