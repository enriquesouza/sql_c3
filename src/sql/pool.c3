module sql;

import std::collections::list;
import std::thread;
import std::time;

// A connection waiting in the pool, with the moment it was released.
struct ConnLastUsed
{
	Connection conn;
	Time last_used;
}

<*
	Pool of connections to a single database.

	Connections are opened lazily, up to `max_open_conns`. A released connection
	goes back to the pool and is reused by the next `acquire`. A connection that
	stays idle for longer than `max_idle_timeout` is closed.

	The first `acquire` need not open anything: `warm_up` opens connections
	ahead of time and leaves them idle in the pool, and `create_pool_fixed`
	creates a pool with its connections already open. A connect that fails
	while warming up is not an error. Its slot stays empty, and the next
	`acquire` that needs a connection connects again. A pool therefore comes up
	with the connections it could open.

	When every connection is in use, `acquire` waits for one to be released, for
	at most `wait_timeout`, and answers POOL_EXHAUSTED when none is in that time.
	A pool created with `create_pool` does not wait: its timeout is zero.

	The pool has no thread of its own. Expired connections are closed by the
	thread that uses the pool, as part of its next `acquire`, `release` or
	`warm_up`. An idle pool therefore keeps its connections until it is used
	again, or until `free` is called.

	Threads may share a pool. Its state is guarded by a mutex, which is never
	held across the two calls into the driver that talk to the database: opening
	a connection, and rolling back the transaction left open on a released
	connection. Either may take as long as the database or the network makes
	it, without holding up the other threads that use the pool. Nothing else is
	done to a connection under the mutex, apart from closing it, which is local
	and brief.

	The state of the pool changes only under the mutex, and so does the wake-up
	of a waiting thread: a thread that finds the pool full, and then goes to
	sleep, cannot miss the release of a connection in between.

	Sharing a pool requires an allocator that every thread may use at the same
	time, which `mem` is. A connection is allocated by the thread that opens it
	and freed by the thread that closes it, which may be another one.

	The drivers never use the temporary allocator — only the main thread has
	one — so a pool works on any thread, as it is.

	Call `free` only after every user of the pool is done: no thread may be
	inside `acquire`, `release` or `warm_up`, or still hold a connection.
*>
struct Pool
{
	Mutex mu;

	// Signalled, under `mu`, once for every slot that frees up: a connection
	// is back in the idle list, or was closed. Threads that wait in `acquire`
	// sleep on it.
	ConditionVariable slot_free;
	String driver_id;
	String connection_string;
	List{Connection} conns_inuse;

	// Connections that were released and are not back in the idle list yet,
	// because their open transaction is being rolled back outside of the
	// mutex. They still take their slot.
	List{Connection} conns_releasing;
	List{ConnLastUsed} conns_unused;

	// Set when the pool is created. Do not change them while it is in use.
	sz max_open_conns;
	Duration max_idle_timeout;

	// How long `acquire` waits for a connection to be released when every
	// connection of the pool is in use. Zero, or less, means it does not wait.
	Duration wait_timeout;

	// Slots taken by threads that are opening a connection outside of the
	// mutex. They count as connections, and keep the pool from opening more
	// than `max_open_conns`.
	sz conns_opening;

	// How many connections the pool itself has closed so far: idle ones that
	// had expired, and ones that were discarded when released, because the
	// rollback of their transaction failed.
	sz conns_closed;
}

<*
	Creates an empty connection pool whose `acquire` does not wait: it answers
	POOL_EXHAUSTED at once when every connection is in use. See
	`create_pool_with_wait` for one that waits.
	@param driver_id : "The id of the driver to use: postgres, mysql or sqlite"
	@param connection_string : "The connection string as a URL"
	@param max_open_conns : "The greatest number of connections the pool opens"
	@param max_idle_timeout : "How long a released connection may stay unused before the pool closes it. Zero closes every connection as soon as it is released."
*>
fn Pool*? create_pool(String driver_id, String connection_string, sz max_open_conns, Duration max_idle_timeout)
{
	return create_pool_with_wait(driver_id, connection_string, max_open_conns, max_idle_timeout, (Duration)0);
}

<*
	Creates an empty connection pool.
	@param driver_id : "The id of the driver to use: postgres, mysql or sqlite"
	@param connection_string : "The connection string as a URL"
	@param max_open_conns : "The greatest number of connections the pool opens"
	@param max_idle_timeout : "How long a released connection may stay unused before the pool closes it. Zero closes every connection as soon as it is released."
	@param wait_timeout : "How long `acquire` waits for a connection to be released when every connection of the pool is in use. Zero, or less, makes it answer POOL_EXHAUSTED at once."
*>
fn Pool*? create_pool_with_wait(String driver_id, String connection_string, sz max_open_conns, Duration max_idle_timeout, Duration wait_timeout)
{
	Pool* pool = mem::new(Pool);
	defer catch mem::free(pool);
	if (catch err = pool.mu.init()) return err~;
	if (catch err = pool.slot_free.init())
	{
		pool.mu.destroy();
		return err~;
	}
	// The pool keeps its own copy, so the caller's strings may be temporary.
	pool.driver_id = driver_id.copy(mem);
	pool.connection_string = connection_string.copy(mem);
	pool.max_open_conns = max_open_conns;
	pool.max_idle_timeout = max_idle_timeout;
	pool.wait_timeout = wait_timeout;

	pool.conns_inuse.init(mem);
	pool.conns_releasing.init(mem);
	pool.conns_unused.init(mem);

	return pool;
}

<*
	Creates a connection pool with up to `open_at_start` of its connections
	already open.

	The pool is the one `create_pool_with_wait` makes, warmed up by `warm_up`
	before it is returned: the connections are opened right here, and the first
	`acquire` finds them idle in the pool.

	A connect that fails is not an error here, and the pool is returned all the
	same, with the connections it could open. The slot of a failed connect stays
	empty, and every later `acquire` that needs it connects again.

	The call returns when the connects are over, one after the other, so it takes
	as long as they take together. Nothing bounds a connect here: bound it in the
	connection string when the pool may come up before its database does, such
	as with connect_timeout for PostgreSQL. With a zero `max_idle_timeout`
	nothing is opened, since the pool would close it at once.
	@param driver_id : "The id of the driver to use: postgres, mysql or sqlite"
	@param connection_string : "The connection string as a URL"
	@param max_open_conns : "The greatest number of connections the pool opens"
	@param max_idle_timeout : "How long a released connection may stay unused before the pool closes it. Zero closes every connection as soon as it is released."
	@param wait_timeout : "How long `acquire` waits for a connection to be released when every connection of the pool is in use. Zero, or less, makes it answer POOL_EXHAUSTED at once."
	@param open_at_start : "How many connections to open before the call returns. More than `max_open_conns` opens `max_open_conns`. Zero opens none, which is what `create_pool_with_wait` does."
*>
fn Pool*? create_pool_fixed(String driver_id, String connection_string, sz max_open_conns, Duration max_idle_timeout, Duration wait_timeout, sz open_at_start)
{
	Pool* pool = create_pool_with_wait(driver_id, connection_string, max_open_conns, max_idle_timeout, wait_timeout)!;
	pool.warm_up(open_at_start);
	return pool;
}

<*
	Closes every connection and frees the pool.

	Call it only after every user of the pool is done: no thread may be inside
	`acquire`, `release` or `warm_up`, or still hold a connection. Nothing may be
	done with the pool afterwards.
*>
fn void? Pool.free(&self)
{
	self.mu.lock();
	self.close_all();
	self.conns_inuse.free();
	self.conns_releasing.free();
	self.conns_unused.free();
	self.slot_free.destroy();
	self.mu.unlock();
	self.mu.destroy();

	mem::free(self.driver_id.ptr);
	mem::free(self.connection_string.ptr);
	mem::free(self);
}

// Closes the idle connections that have been idle for too long, and wakes one
// waiting thread for each slot that frees up. The caller holds the mutex.
fn void Pool.close_expired(&self)
{
	Time now = time::now();
	sz freed = 0;
	sz i = 0;
	while (i < self.conns_unused.len())
	{
		if (self.conns_unused[i].last_used + self.max_idle_timeout <= now)
		{
			self.conns_unused[i].conn.close();
			self.conns_unused.remove_at(i);
			self.conns_closed++;
			freed++;
		}
		else
		{
			i++;
		}
	}
	self.wake(freed);
}

<*
	Takes a connection out of the pool.

	Reuses an idle connection if there is one. Otherwise it opens a new one,
	unless the pool is full: it then has `max_open_conns` connections, counting
	the ones other threads are opening.

	A new connection is opened without holding the mutex of the pool, so a
	slow connect never holds up the other threads that use the pool. The pool
	still never opens more than `max_open_conns` connections: the thread takes
	its slot before it releases the mutex, and gives the slot back when the
	connect fails.

	When the pool is full, `acquire` waits for a connection to be released, for
	at most `wait_timeout`, and answers POOL_EXHAUSTED when none is in that
	time. It does not wait at all when the timeout is zero. The deadline starts
	when the pool is found full, and bounds the wait for a slot, not the time
	it then takes to open a connection.

	Waiting keeps a caller from failing while every connection is briefly taken;
	it does not make the pool hold more connections. Release every connection
	back in the scope it was taken in, for instance with `defer`.

	@return? POOL_EXHAUSTED : "Every connection of the pool was in use for longer than `wait_timeout`"
	@return? UNKNOWN_DRIVER, CONNECTION_FAILURE : "A new connection could not be opened"
*>
fn Connection? Pool.acquire(&self)
{
	// The moment the wait must end, taken the first time the pool is found full.
	Time deadline = (Time)0;
	bool has_deadline = false;

	self.mu.lock();
	while (true)
	{
		self.close_expired();

		// First reuse an unused, open connection
		ConnLastUsed? idle = self.conns_unused.pop();
		if (try reused = idle)
		{
			if (reused.conn.is_dead())
			{
				// Its socket died while it waited. Closing it is local and
				// brief; a new connection takes its place below.
				reused.conn.close();
				self.conns_closed++;
			}
			else
			{
				self.conns_inuse.push(reused.conn);
				self.mu.unlock();
				return reused.conn;
			}
		}

		// None is idle: reserve a slot and open a new one, unless the pool is full
		if (self.slots_taken() < self.max_open_conns)
		{
			// The slot is reserved while the mutex is still held, so that no
			// other thread can take it, or open past max_open_conns, while this
			// one is connecting.
			self.conns_opening++;
			self.mu.unlock();

			// Outside the mutex: connecting may take seconds.
			Connection? opened = open(self.driver_id, self.connection_string);

			self.mu.lock();
			self.conns_opening--;
			if (catch err = opened)
			{
				// Give the slot back, and wake a thread that may use it.
				self.wake(1);
				self.mu.unlock();
				return err~;
			}
			self.conns_inuse.push(opened);
			self.mu.unlock();
			return opened;
		}

		// The pool is full
		if (self.wait_timeout <= time::DURATION_ZERO)
		{
			self.mu.unlock();
			return POOL_EXHAUSTED~;
		}
		if (!has_deadline)
		{
			deadline = time::now() + self.wait_timeout;
			has_deadline = true;
		}

		// Sleep until a slot frees up or the deadline passes. Waking up is no
		// guarantee of getting a connection: the wake-up may have been for a
		// connection that another thread took first, or for nothing at all. So
		// look again from the top, and wait again for the time that is left.
		// The same goes for a wait that timed out: the pool is looked at once
		// more before this thread gives up.
		Duration remaining = deadline - time::now();
		if (remaining > time::DURATION_ZERO)
		{
			(void)self.slot_free.wait_timeout(&self.mu, remaining);
			continue;
		}

		// The time to wait is over, and the loop has just found nothing to take.
		self.mu.unlock();
		return POOL_EXHAUSTED~;
	}
}

<*
	Gives a connection back to the pool, which reuses it from then on. Releasing
	a connection that the pool does not hold does nothing.

	A transaction left open on the connection is rolled back first, so that the
	next borrower does not find itself inside it. When the rollback fails, the
	connection is closed instead of being pooled: one that cannot be trusted is
	never handed out again. Either way a thread waiting in `acquire` is woken
	up, since a slot is free afterwards.

	The rollback is run without holding the mutex of the pool, so a slow one
	never holds up the other threads that use the pool. The connection keeps
	its slot until it is back in the idle list.

	@return? COMMAND_FAILED : "The transaction could not be rolled back. The connection was closed, not pooled. This is the fault that tx_rollback answered"
*>
fn void? Pool.release(&self, Connection conn)
{
	self.mu.lock();
	self.close_expired();

	// The connection is no longer in use from here on, and still takes its
	// slot until it is back in the idle list or closed.
	bool held = take_connection(&self.conns_inuse, conn);
	if (held) self.conns_releasing.push(conn);
	self.mu.unlock();

	// Not the connection of this pool: nothing to do.
	if (!held) return;

	// Outside the mutex: the rollback is a round trip to the database.
	if (conn.tx_in_progress())
	{
		if (catch err = conn.tx_rollback())
		{
			// The connection may still be in a transaction, or be broken.
			// Closing it is the only safe thing to do with it.
			conn.close();
			self.mu.lock();
			take_connection(&self.conns_releasing, conn);
			self.conns_closed++;
			self.wake(1);
			self.mu.unlock();
			return err~;
		}
	}

	// A broken connection is never handed out again.
	if (conn.is_dead())
	{
		conn.close();
		self.mu.lock();
		take_connection(&self.conns_releasing, conn);
		self.conns_closed++;
		self.wake(1);
		self.mu.unlock();
		return;
	}

	self.mu.lock();
	take_connection(&self.conns_releasing, conn);
	if (self.max_idle_timeout <= time::DURATION_ZERO)
	{
		// Nothing is kept: the connection is closed as soon as it is released.
		conn.close();
		self.conns_closed++;
	}
	else
	{
		self.conns_unused.push({ .conn = conn, .last_used = time::now() });
	}
	// Pooled or closed, the slot is free for the next acquire.
	self.wake(1);
	self.mu.unlock();
}

<*
	Opens connections ahead of time, so that the next `acquire` does not have to.

	Opens up to `count` connections and leaves them idle in the pool, ready to
	be taken. Call it right after creating a pool at startup: its first
	requests then find their connections open.

	`count` says how many connections to open, not how many the pool must hold.
	The connections it has already, idle or in use, are left alone, and only
	free slots are filled. The call stops when none is, so `warm_up` never makes
	the pool exceed `max_open_conns`, whatever the other threads do.

	The slot is reserved under the mutex and the connect runs outside of it,
	exactly as in `acquire`: a slow connect holds up no other thread, and a
	thread that calls `acquire` in the meantime finds the slot taken. A thread
	that waits in `acquire` is woken up when the connection is in the pool, and
	again when a connect has failed and its slot is free.

	The connects run one after the other, on the calling thread. The call
	therefore takes as long as they take together, and nothing here bounds a
	connect: bound it in the connection string when the pool may come up before
	its database does, such as with connect_timeout for PostgreSQL.

	A connect that fails is not an error, and does not stop the ones after it.
	Each connection gets one attempt, and no more are made than the pool may
	hold. The slot of a failed connect stays empty, and the next `acquire` that
	needs it connects again.

	A warmed connection is an idle connection like any other: the next
	`acquire`, `release` or `warm_up` closes it once it has been idle for
	`max_idle_timeout`, so a pool that is warmed up and then left alone is cold
	again by then. With a zero `max_idle_timeout` the pool keeps nothing idle,
	and warming it up is pointless: `warm_up` then opens nothing and answers zero.

	@param count : "How many connections to open at most"
	@return "How many connections were opened. Less than `count` when the pool had fewer free slots, or when connects failed. It is not how many are idle once the call returns: another thread may have taken one, and one may have expired."
*>
fn sz Pool.warm_up(&self, sz count)
{
	// Nothing may stay idle: a connection opened now would be closed by the
	// next acquire. Leave the connecting to the acquire that needs it.
	if (self.max_idle_timeout <= time::DURATION_ZERO) return 0;

	// No more attempts than the pool has slots. A failed connect leaves its
	// slot empty, so without this a warm-up against a database that is down
	// would try, and fail, until `count` runs out.
	if (count > self.max_open_conns) count = self.max_open_conns;

	// Connections opened so far, and connects attempted so far, successful or
	// not: each connection gets one attempt.
	sz opened_count = 0;
	sz attempts = 0;
	while (attempts < count)
	{
		self.mu.lock();
		self.close_expired();

		// Every slot is taken, by connections of the pool or by threads that
		// are opening one: the pool is as warm as it may get.
		if (self.slots_taken() >= self.max_open_conns)
		{
			self.mu.unlock();
			break;
		}

		// The slot is reserved while the mutex is still held, so that no other
		// thread can take it, or open past max_open_conns, while this one is
		// connecting.
		self.conns_opening++;
		self.mu.unlock();

		// Outside the mutex: connecting may take seconds.
		Connection? opened = open(self.driver_id, self.connection_string);

		self.mu.lock();
		self.conns_opening--;
		attempts++;
		if (catch failed = opened)
		{
			// Not an error: the slot stays empty for the next acquire that
			// needs it. Give it back, and wake a thread that may use it.
			self.wake(1);
			self.mu.unlock();
			continue;
		}

		// Idle from now on, like a connection that was just released.
		self.conns_unused.push({ .conn = opened, .last_used = time::now() });
		// A connection is back in the idle list, and a thread that waits in
		// acquire may have been waiting for the slot this one took.
		self.wake(1);
		self.mu.unlock();
		opened_count++;
	}
	return opened_count;
}

// Takes `conn` out of `list`, answering false when the list does not hold it.
// The caller holds the mutex of the pool.
fn bool take_connection(List{Connection}* list, Connection conn) @private
{
	sz i = 0;
	while (i < list.len())
	{
		if (list.get(i) == conn)
		{
			list.remove_at(i);
			return true;
		}
		i++;
	}
	return false;
}

// How many of the `max_open_conns` slots are taken, by a connection of the
// pool or by a thread that is opening one. The caller holds the mutex.
fn sz Pool.slots_taken(&self)
{
	return self.conns_inuse.len() + self.conns_releasing.len() + self.conns_unused.len() + self.conns_opening;
}

// Wakes `slots` threads that wait in `acquire`, one for each slot that freed
// up. The caller holds the mutex: the freed slot is visible to a woken thread,
// and to one that is about to sleep, before either can look at the pool.
fn void Pool.wake(&self, sz slots)
{
	for (sz i = 0; i < slots; i++)
	{
		self.slot_free.signal();
	}
}

// Closes every connection, in use or idle. The caller holds the mutex, and no
// other thread may be using the pool.
fn void Pool.close_all(&self)
{
	foreach (conn : self.conns_inuse)
	{
		conn.close();
	}
	self.conns_inuse.clear();

	foreach (conn : self.conns_releasing)
	{
		conn.close();
	}
	self.conns_releasing.clear();

	foreach (candidate : self.conns_unused)
	{
		candidate.conn.close();
	}
	self.conns_unused.clear();
}

<*
	How many connections the pool accounts for: the ones in use, the idle ones,
	and the ones on their way from one state to the other. A connection that a
	thread is opening counts from the moment its slot is reserved, and one that
	is being released counts until it is back in the idle list. The number never
	exceeds `max_open_conns`.
	@return "The number of connections the pool has open, or is opening"
*>
fn sz Pool.conns_pooled(&self)
{
	self.mu.lock();
	sz taken = self.slots_taken();
	self.mu.unlock();
	return taken;
}

<*
	@return "The number of connections the pool may still open: max_open_conns minus conns_pooled"
*>
fn sz Pool.conns_available(&self)
{
	self.mu.lock();
	sz taken = self.slots_taken();
	self.mu.unlock();
	return taken < self.max_open_conns ? self.max_open_conns - taken : 0;
}

// ---------------------------------------------------------------------------
// One query, one checkout
//
// The doors below take a connection out of the pool, run one command on it,
// and give it back before they answer: the checkout lives and dies inside
// the door, on every exit path, and a caller cannot hold a connection by
// forgetting it. The answer of a command is whole in the client when the
// door returns — PostgreSQL buffers its results, and these doors copy or
// scan the answer before the connection goes back — so the caller reads
// what it received after the release, as it must.
//
// A multi-statement scope holds the checkout through one of the body doors
// at the end of this section, which give the connection back on every exit
// path, whatever the body answers.
// ---------------------------------------------------------------------------

<*
	Runs `command` on a connection of `pool`, which is given back before this
	answers: one query, one checkout. It is `Connection.exec` on a connection
	that is taken and released here.

	@return "How many rows the command affected"
	@return? COMMAND_FAILED, PARAM_BINDING_FAILED : "The command failed, or a parameter could not be bound"
	@return? POOL_EXHAUSTED, UNKNOWN_DRIVER, CONNECTION_FAILURE : "No connection could be taken, or none could be opened"
*>
fn sz? pool_exec(Pool* pool, String command, args...)
{
	Connection conn = pool.acquire()!;
	defer (void)pool.release(conn);
	return conn.exec(command, ...args);
}

<*
	Runs `command` on a connection of `pool`, which is given back before this
	answers, and reads its first row as a `Row`. The strings and the arrays
	of the row are on the heap, and stay valid after the release: the caller
	releases them with `@free_scanned`.

	@return "The first row of the result"
	@return? NOT_FOUND : "The result has no row"
	@return? COMMAND_FAILED, PARSE_ERROR, UNSUPPORTED_SCAN_TYPE : "The command failed, or the row could not be scanned"
	@return? POOL_EXHAUSTED, UNKNOWN_DRIVER, CONNECTION_FAILURE : "No connection could be taken, or none could be opened"
*>
fn Row? pool_query_row(Pool* pool, String command, args...) <Row>
{
	Connection conn = pool.acquire()!;
	defer (void)pool.release(conn);
	return query_row{Row}(conn, command, ...args);
}

<*
	Runs `command` on a connection of `pool`, which is given back before this
	answers, and reads every row of its result as a `Row`. The strings and
	the arrays of the rows are on the heap, and stay valid after the release:
	the caller releases each row with `@free_scanned`, and the list with
	`free`.

	@return "Every row of the result, in order"
	@return? COMMAND_FAILED, PARSE_ERROR, UNSUPPORTED_SCAN_TYPE : "The command failed, or a row could not be scanned"
	@return? POOL_EXHAUSTED, UNKNOWN_DRIVER, CONNECTION_FAILURE : "No connection could be taken, or none could be opened"
*>
fn List{Row}? pool_query_rows(Pool* pool, String command, args...) <Row>
{
	Connection conn = pool.acquire()!;
	defer (void)pool.release(conn);
	return query_rows{Row}(conn, command, ...args);
}

<*
	Runs `command` on a connection of `pool`, which is given back before this
	answers, and answers every row in one block of memory, as `collect_rows`
	does. The block is the caller's to release, with `Rows.free`, and stays
	valid after the release.

	@return "Every row of the result, in order"
	@return? COMMAND_FAILED, PARSE_ERROR, UNSUPPORTED_SCAN_TYPE : "The command failed, or a row could not be scanned"
	@return? POOL_EXHAUSTED, UNKNOWN_DRIVER, CONNECTION_FAILURE : "No connection could be taken, or none could be opened"
*>
fn Rows{Row}? pool_collect_rows(Pool* pool, String command, args...) <Row>
{
	Connection conn = pool.acquire()!;
	defer (void)pool.release(conn);
	return collect_rows{Row}(conn, command, ...args);
}

<*
	Runs `command` on a connection of `pool`, which is given back before this
	answers, and reads its first row as a `Row`, taken from `allocator`.

	This reads the row as `query_row_in` does: with an arena, the row, its
	strings and its arrays go with the arena, and nothing is left to release.

	@return "The first row of the result"
	@return? NOT_FOUND : "The result has no row"
	@return? COMMAND_FAILED, PARSE_ERROR, UNSUPPORTED_SCAN_TYPE : "The command failed, or the row could not be scanned"
	@return? POOL_EXHAUSTED, UNKNOWN_DRIVER, CONNECTION_FAILURE : "No connection could be taken, or none could be opened"
*>
fn Row? pool_query_row_in(Allocator allocator, Pool* pool, String command, args...) <Row>
{
	Connection conn = pool.acquire()!;
	defer (void)pool.release(conn);
	return query_row_in{Row}(allocator, conn, command, ...args);
}

<*
	Runs `command` on a connection of `pool`, which is given back before this
	answers, and reads every row of its result as a `Row`, taken from
	`allocator`.

	This reads the rows as `query_rows_in` does: with an arena, the rows,
	their strings and their arrays go with the arena, and nothing is left to
	release.

	@return "Every row of the result, in order"
	@return? COMMAND_FAILED, PARSE_ERROR, UNSUPPORTED_SCAN_TYPE : "The command failed, or a row could not be scanned"
	@return? POOL_EXHAUSTED, UNKNOWN_DRIVER, CONNECTION_FAILURE : "No connection could be taken, or none could be opened"
*>
fn List{Row}? pool_query_rows_in(Allocator allocator, Pool* pool, String command, args...) <Row>
{
	Connection conn = pool.acquire()!;
	defer (void)pool.release(conn);
	return query_rows_in{Row}(allocator, conn, command, ...args);
}

// ---------------------------------------------------------------------------
// The scopes that hold a checkout
//
// One door per statement is what most callers want, above. A caller that
// needs several commands on one connection — a transaction, mostly — hands
// a body to one of the doors here: the checkout is taken before the body
// runs and given back after it answers, whether it answers with a value or
// with a fault. The give-back is the door's, and not the caller's to
// remember.
//
//     fn void? book_the_stories(void* context, Connection conn)
//     {
//         conn.exec(`INSERT INTO totals VALUES (1)`)?;
//         conn.tx_commit()?;          // A scope that writes commits.
//         return;
//     }
//
//     pool.in_transaction(book_the_stories, null)?;
//
// A body that exits before the commit — a fault, or no commit at all —
// leaves the transaction open, and the release reads the open flag of the
// connection itself: what was not proven committed is rolled back, and the
// connection is never pooled as one that is in a transaction.
// ---------------------------------------------------------------------------

// What a scope body runs on the connection the pool checked out for it.
alias ConnectionBody = fn void?(void* context, Connection conn);

<*
	Takes a connection out of the pool, runs `body` on it, and gives it back
	on every exit path: when `body` answers, and when it answers with a
	fault. For a scope that runs several commands on one connection, without
	a transaction.

	The connection is the body's for the call, and the body's fault passes
	through. A body that wants the connection for longer than the call has
	to take the checkout itself, with `acquire` and `release`.

	@param body : "What runs on the connection"
	@param context : "Handed to the body, for whatever it carries"
	@return? POOL_EXHAUSTED, UNKNOWN_DRIVER, CONNECTION_FAILURE : "No connection could be taken, or none could be opened"
*>
fn void? Pool.with_connection(&self, ConnectionBody body, void* context)
{
	Connection conn = self.acquire()!;
	// A release that cannot roll the transaction back closes the connection
	// itself, which is the best the give-back can do: its fault has nowhere
	// to go at scope exit, and says nothing the caller could act on.
	defer (void)self.release(conn);
	body(context, conn)!;
}

<*
	Takes a connection out of the pool, begins a transaction on it, runs
	`body`, and gives the connection back on every exit path: when `body`
	answers, and when it answers with a fault. The release rolls back a
	transaction still open, so a body that skips `tx_commit`, or faults
	before it, writes nothing — the open flag of the connection itself is
	what release reads, not what the body claims.

	@param body : "What runs in the transaction"
	@param context : "Handed to the body, for whatever it carries"
	@return? POOL_EXHAUSTED, UNKNOWN_DRIVER, CONNECTION_FAILURE : "No connection could be taken, or none could be opened"
	@return? COMMAND_FAILED : "The server refused the BEGIN, or the body's fault was one of its own"
	@return? TX_ALREADY_IN_PROGRESS : "The connection came out of the pool in a transaction"
*>
fn void? Pool.in_transaction(&self, ConnectionBody body, void* context)
{
	Connection conn = self.acquire()!;
	// See `with_connection`: the give-back discards what release answers.
	defer (void)self.release(conn);
	conn.tx_begin()!;
	body(context, conn)!;
}
