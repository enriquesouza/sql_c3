module sql_pq @feat(!NO_PQ);

import pq;
import sql;
import std::math;
import std::net::os;
import std::thread;
import std::time;

excuse CONNECT_TIMED_OUT;

const Duration DEFAULT_CONNECT_TIMEOUT = 15 * time::SEC;

struct ConnectSettings
{
	Duration connect_timeout;
	int statement_timeout_ms;
	int idle_in_transaction_timeout_ms;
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

const sz LAST_FAILURE_SIZE = 256;
char[LAST_FAILURE_SIZE] last_failure_buffer = {};
sz last_failure_len = 0;

fn void note_failure(String text)
{
	last_failure_len = math::min(text.len, LAST_FAILURE_SIZE);
	mem::copy(&last_failure_buffer, text.ptr, last_failure_len);
}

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

fn ZString? startup_options()
{
	DString text;
	text.init(mem, 64);
	defer text.free();
	if (settings.statement_timeout_ms > 0)
	{
		if (catch text.appendf("-c statement_timeout=%d", settings.statement_timeout_ms))
		{
			return sql::CONNECTION_FAILURE~;
		}
	}
	if (settings.idle_in_transaction_timeout_ms > 0)
	{
		if (text.len() > 0)
		{
			text.append_string(" ");
		}
		if (catch text.appendf("-c idle_in_transaction_session_timeout=%d", settings.idle_in_transaction_timeout_ms))
		{
			return sql::CONNECTION_FAILURE~;
		}
	}
	if (settings.timezone.len > 0)
	{
		if (text.len() > 0)
		{
			text.append_string(" ");
		}
		if (catch text.appendf("-c timezone=%s", settings.timezone))
		{
			return sql::CONNECTION_FAILURE~;
		}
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

fn void? drive_connect(PGconn conn, Duration timeout)
{
	return drive_polling(conn, timeout, false);
}

fn void? drive_polling(PGconn conn, Duration timeout, bool resetting) @private
{
	Clock started = time::clock::now();

	CInt status = pq::ConnectPoll.WRITING;
	while (pq::status(conn) != pq::ConnStatusType.OK && pq::status(conn) != pq::ConnStatusType.BAD)
	{
		if (status != pq::ConnectPoll.READING && status != pq::ConnectPoll.WRITING)
		{
			break;
		}
		bool writable = status == pq::ConnectPoll.WRITING;
		if (catch err = wait_for_socket(conn, writable, started, timeout))
		{
			return err~;
		}
		if (resetting)
		{
			status = pq::reset_poll(conn);
		}
		else
		{
			status = pq::connect_poll(conn);
		}
	}

	if (pq::status(conn) != pq::ConnStatusType.OK)
	{
		note_failure_of(conn);
		return sql::CONNECTION_FAILURE~;
	}
}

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
			if (catch text.appendf("the database did not answer within %d ms", timeout.to_ms()))
			{
				note_failure("the database did not answer within the connect timeout");
			}
			else
			{
				note_failure(text.str_view());
			}
			return CONNECT_TIMED_OUT~;
		}

		CInt fd = pq::socket(conn);
		if (fd < 0)
		{
			note_failure("the connection has no socket");
			return sql::CONNECTION_FAILURE~;
		}

		int wait_ms = (int)math::min(left.to_ms(), (long)100);
		CUShort events = os::POLLIN;
		if (writable)
		{
			events = os::POLLOUT;
		}
		os::Posix_pollfd socket = { .fd = fd, .events = events };
		CInt ready = os::poll(&socket, 1, wait_ms);

		if (ready > 0)
		{
			return;
		}
		if (ready == 0)
		{
			continue;
		}
		thread::sleep(time::MS);
	}
}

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

fn void? PostgresConnection.revive_within(&self, Duration timeout)
{
	if (catch err = revive_pg_connection(self.conn, timeout))
	{
		self.set_last_error(null);
		self.reset_session();
		return err~;
	}

	self.reset_session();
}
