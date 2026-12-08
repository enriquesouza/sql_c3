// Making a PostgreSQL connection with a deadline, and the session settings
// that every connection is given when it is made.
//
// libpq's blocking connect (PQconnectdb) waits for the server as long as the
// server makes it: while its accept queue is full, or after it stopped
// answering, and a `connect_timeout` in the connection string does not cover
// every step of the way. A connection is therefore started without waiting
// and driven from here, step by step, with every wait on the socket bounded
// by one deadline. A database that does not answer costs one bounded attempt.
//
// The settings travel in libpq's startup message, as its `options` parameter,
// so they cost no round trip and hold from the first statement of the
// connection.
module sql_pq @feat(!NO_PQ);

import pq;
import sql;
import std::net::os;
import std::thread;
import std::time;

// The connect was given up: the database did not answer within the time
// given to one connect.
excuse CONNECT_TIMED_OUT;

// How long one connect may take unless the program says otherwise.
const Duration DEFAULT_CONNECT_TIMEOUT = 15 * time::SEC;

// <*
// 	What every connection is given when it is made.
//
// 	Change it once, when the program starts, before any connection is opened:
// 	the pool and `sql::open` read it on every connect, and it is not
// 	synchronized.
// *>
struct ConnectSettings
{
	// How long one connect may take before it is given up.
	Duration connect_timeout;

	// How long any one statement may run, in milliseconds: the server cancels
	// a statement that runs longer. Zero leaves the server's default.
	int statement_timeout_ms;

	// How long a transaction may sit idle, in milliseconds: the server ends
	// one that sits longer, so that a transaction left open by a bug does not
	// hold its locks and its connection forever. Zero leaves the default.
	int idle_in_transaction_timeout_ms;

	// The time zone of the session, such as "UTC". The offsets that the
	// server writes in its timestamps are the ones of this zone, and the
	// functions of the server that read the clock of the session answer in
	// it. Empty leaves the server's default.
	String timezone;
}

ConnectSettings settings = {
	DEFAULT_CONNECT_TIMEOUT,
	0,
	0,
	"",
};

<*
	Answers the settings every connection is made with, to be changed once,
	at the start of the program:

	    sql_pq::connect_settings().statement_timeout_ms = 15000;
	    sql_pq::connect_settings().idle_in_transaction_timeout_ms = 30000;
	    sql_pq::connect_settings().timezone = "UTC";

	@return "The settings; change its fields before the first connection is opened"
*>
fn ConnectSettings* connect_settings()
{
	return &settings;
}

// ---------------------------------------------------------------------------
// Why the last connect failed
// ---------------------------------------------------------------------------

// The text is kept in a buffer of a fixed size, and not on the heap: a
// connect may fail on any thread, and a message that is cut is better than a
// message that leaks.
const sz LAST_FAILURE_SIZE = 256;
char[LAST_FAILURE_SIZE] last_failure_buffer = {};
sz last_failure_len = 0;

fn void note_failure(String text)
{
	last_failure_len = text.len < LAST_FAILURE_SIZE ? text.len : LAST_FAILURE_SIZE;
	mem::copy(&last_failure_buffer, text.ptr, last_failure_len);
}

// Keeps the message libpq gives for `conn`, before the connection is released.
fn void note_failure_of(PGconn conn)
{
	note_failure(pq::error_message(conn).str_view());
}

<*
	Answers why the last connect failed, for the log of the program: "the
	database did not answer within 300 ms", or the message of the server when
	it refused the connection. Empty after a connect that worked.

	@return "The text, which stays valid until the next connect"
*>
fn String last_connect_error()
{
	char[] view = last_failure_buffer[..];
	return (String)(view[0 : last_failure_len]);
}

// ---------------------------------------------------------------------------
// The connect
// ---------------------------------------------------------------------------

// The startup options of the settings that are set, as libpq takes them, or
// null when none is.
fn ZString? startup_options()
{
	DString text;
	text.init(mem, 64);
	defer text.free();
	if (settings.statement_timeout_ms > 0)
	{
		if (catch text.appendf("-c statement_timeout=%d", settings.statement_timeout_ms)) return sql::CONNECTION_FAILURE~;
	}
	if (settings.idle_in_transaction_timeout_ms > 0)
	{
		if (text.len() > 0) text.append_string(" ");
		if (catch text.appendf("-c idle_in_transaction_session_timeout=%d", settings.idle_in_transaction_timeout_ms)) return sql::CONNECTION_FAILURE~;
	}
	if (settings.timezone.len > 0)
	{
		if (text.len() > 0) text.append_string(" ");
		if (catch text.appendf("-c timezone=%s", settings.timezone)) return sql::CONNECTION_FAILURE~;
	}
	if (text.len() == 0)
	{
		return null;
	}
	return text.str_view().zstr_copy(mem);
}

<*
	Makes a PostgreSQL connection with a deadline and the session settings in
	force. It is what `Postgres.open` answers a connection from, so the pool
	and `sql::open` get both from it.

	The connection string goes in libpq's `dbname` parameter with the expansion
	on, so it may be a URI or a keyword/value list, and the settings go in its
	`options` parameter: both travel in the startup message.

	The connect is started without waiting and driven until it is made, the
	server refuses it, or `ConnectSettings.connect_timeout` passes. That
	setting is the one deadline: the `connect_timeout` of the connection string
	is not read, since only the blocking connect of libpq ever used it.

	@param connection_string : "The connection string: a URI, or a keyword/value list"
	@return "The connection, made"
	@return? sql::CONNECTION_FAILURE : "The database refused the connection, or the wait for it failed; `last_connect_error` says which"
	@return? CONNECT_TIMED_OUT : "The database did not answer within `ConnectSettings.connect_timeout`"
*>
fn PGconn? open_pg_connection(String connection_string)
{
	// A zero-ended copy: the temporary allocator is main-thread only, so the
	// drivers never use it.
	ZString connect_text = connection_string.zstr_copy(mem);
	defer mem::free(connect_text);
	ZString? made = startup_options();
	if (catch err = made)
	{
		note_failure("libpq could not write the session settings");
		return sql::CONNECTION_FAILURE~;
	}
	ZString options = made;
	defer mem::free(options);

	// Both arrays end with a null pointer, as libpq expects.
	ZString[] keywords = { "dbname", null, null };
	ZString[] values = { connect_text, null, null };
	if (options != null)
	{
		keywords[1] = "options";
		values[1] = options;
	}

	PGconn conn = pq::connect_start_params(keywords.ptr, values.ptr, 1);
	if (conn == null)
	{
		note_failure("libpq could not start the connect");
		return sql::CONNECTION_FAILURE~;
	}
	// libpq hands out a connection object even when it could not start.
	if (pq::status(conn) == pq::ConnStatusType.BAD)
	{
		note_failure_of(conn);
		pq::finish(conn);
		return sql::CONNECTION_FAILURE~;
	}
	if (catch err = drive_connect(conn, settings.connect_timeout))
	{
		pq::finish(conn);
		return err~;
	}

	note_failure("");
	return conn;
}

// Drives the making of `conn` until it is made, the server refuses it, or
// `timeout` passes.
fn void? drive_connect(PGconn conn, Duration timeout)
{
	return drive_polling(conn, timeout, false);
}

// The one poll loop of the driver, for a connection being made and for one
// being re-established: it drives `conn` by `connect_poll` or by
// `reset_poll`, until the connection is made, the server refuses it, or
// `timeout` passes. What ends the loop is the status of the connection, and
// not the value of the poll, whose number for "made" changed from libpq 17
// to libpq 18.
fn void? drive_polling(PGconn conn, Duration timeout, bool resetting) @private
{
	Clock started = time::clock::now();

	// libpq asks for the socket to be written to first. Every step asks it
	// what to wait for next; what ends the loop is the status of the
	// connection, and not the value of the poll, whose number for "made"
	// changed from libpq 17 to libpq 18.
	CInt status = pq::ConnectPoll.WRITING;
	while (pq::status(conn) != pq::ConnStatusType.OK && pq::status(conn) != pq::ConnStatusType.BAD)
	{
		if (status != pq::ConnectPoll.READING && status != pq::ConnectPoll.WRITING)
		{
			// FAILED, or a value this driver does not know: the connection is
			// looked at one step further on, and given up if it is not made.
			break;
		}
		bool writable = status == pq::ConnectPoll.WRITING;
		if (catch err = wait_for_socket(conn, writable, started, timeout)) return err~;
		status = resetting ? pq::reset_poll(conn) : pq::connect_poll(conn);
	}

	// A connection that is not OK by now was refused: by the server, at the
	// password or the database, or at every address it has.
	if (pq::status(conn) != pq::ConnStatusType.OK)
	{
		note_failure_of(conn);
		return sql::CONNECTION_FAILURE~;
	}
}

// Waits until the socket of `conn` may be read, or written, or the `timeout`
// counted from `started` passes.
fn void? wait_for_socket(PGconn conn, bool writable, Clock started, Duration timeout)
{
	while (true)
	{
		Duration left = timeout - started.to_now().to_duration();
		if (left <= (Duration)0)
		{
			DString text;
			text.init(mem, 64);
			defer text.free();
			if (catch text.appendf("the database did not answer within %d ms", (long)(timeout / time::MS)))
			{
				note_failure("the database did not answer within the connect timeout");
			}
			else
			{
				note_failure(text.str_view());
			}
			return CONNECT_TIMED_OUT~;
		}

		// The socket is asked for at every step: libpq may change it when it
		// moves to the next address of the connection string.
		CInt fd = pq::socket(conn);
		if (fd < 0)
		{
			note_failure("the connection has no socket");
			return sql::CONNECTION_FAILURE~;
		}

		// Never sleep past the deadline, and never for long: a socket that is
		// ready early is noticed right away.
		int wait_ms = left < 100 * time::MS ? (int)(left / time::MS) : 100;
		os::Posix_pollfd socket = { .fd = fd, .events = writable ? os::POLLOUT : os::POLLIN };
		CInt ready = os::poll(&socket, 1, wait_ms);

		if (ready > 0) return;
		if (ready == 0) continue;
		// A wait that was interrupted by a signal, typically by a timer, is
		// taken up again; the pause keeps a failing socket from being asked
		// in a tight loop until the deadline.
		thread::sleep(time::MS);
	}
}

// ---------------------------------------------------------------------------
// The revive
//
// A connection whose socket died is re-established on the server, within the
// connect deadline, without giving the caller up to a blocking wait: the
// same law the connect runs under, applied to the connection that is back.
// The blocking PQreset parks its caller in poll() for as long as the server
// makes it — behind a full accept queue, for one — so it is never used.
// ---------------------------------------------------------------------------

<*
	Re-establishes `conn` on the server, within `timeout`: `PQresetStart`
	starts the reset without waiting, and the connection is then driven by
	`PQresetPoll`, with every wait on the socket bounded by the one deadline,
	exactly as `open_pg_connection` drives a connect.

	The re-established connection is a new session: it holds no transaction
	and no prepared statement of the one it replaces. A `PostgresConnection`
	therefore clears its session marks in `PostgresConnection.revive`, which
	is the door a caller of the driver wants.

	@param conn : "The connection to re-establish, made by `open_pg_connection`"
	@param timeout : "How long the re-establishing may take"
	@return? sql::CONNECTION_FAILURE : "The connection cannot be reset, or the server refused it; `last_connect_error` says which"
	@return? CONNECT_TIMED_OUT : "The server did not answer within `timeout`"
*>
fn void? revive_pg_connection(PGconn conn, Duration timeout)
{
	// A connection that is not open, or never was to a server, cannot be
	// reset: libpq says so at once.
	if (pq::reset_start(conn) == 0)
	{
		note_failure("libpq could not start the reset of the connection");
		return sql::CONNECTION_FAILURE~;
	}
	return drive_polling(conn, timeout, true);
}

<*
	Re-establishes this connection on the server, within the connect deadline
	of the settings, and clears the session it had: the transaction it held
	open is forgotten, and every statement of the registry is prepared again
	when it is next run on the new session.

	This is the active answer to a dead socket, next to the passive one of
	`is_dead`: a checkout that finds the connection dead calls this, and
	keeps the connection when the server answers, instead of paying a whole
	new connect. When it fails, the connection is worse than it was: its
	`last_error` carries the message of libpq, and the caller closes it.

	@return? sql::CONNECTION_FAILURE : "The connection cannot be reset, or the server refused it; `last_error` says which"
	@return? CONNECT_TIMED_OUT : "The server did not answer within the connect deadline of the settings"
*>
fn void? PostgresConnection.revive(&self)
{
	return self.revive_within(settings.connect_timeout);
}

// Same as `revive`, with the deadline of the caller.
fn void? PostgresConnection.revive_within(&self, Duration timeout)
{
	if (catch err = revive_pg_connection(self.conn, timeout))
	{
		// The reset failed: nothing of the old session holds any more, and
		// the message of libpq goes on the connection, like the error of a
		// failed command. The marks are cleared either way: they belong to a
		// session that is gone.
		self.set_last_error(null);
		self.reset_session();
		return err~;
	}

	// A new session: nothing of the old one holds, so its marks go.
	self.reset_session();
}
