module sql_pq @feat(!NO_PQ);

import std::collections::maybe;
import std::io;
import pq;
import sql;

struct Postgres (sql::Driver)
{
	int _x;
}

struct PostgresResult (sql::Result)
{
	PGresult result;
	CInt current_row;
	CInt row_count;
	CInt col_count;
	Allocator allocator;
}

struct PostgresConnection (sql::Connection)
{
	PGconn conn;
	String _last_error;
	String _last_sqlstate;
	bool _tx_in_progress;

	PreparedMark[MAX_PREPARED_STATEMENTS] prepared_marks;
}

fn bool sql_allocator_is_the_heap(Allocator allocator)
{
	return allocator.ptr == mem.ptr;
}

fn void sql_free_if_the_heap(Allocator allocator, void* ptr)
{
	if (sql_allocator_is_the_heap(allocator))
	{
		alloc::free(allocator, ptr);
	}
}

fn void sql_free_dstring_if_the_heap(DString* text, Allocator allocator)
{
	if (sql_allocator_is_the_heap(allocator))
	{
		text.free();
	}
}

fn void Postgres.free(&self) @dynamic
{
	mem::free(self);
}

fn void register_postgres() @init @private
{
	sql::register_driver("postgres", mem::new(Postgres));
}

fn sql::Connection? Postgres.open(&self, String connection_string) @dynamic
{
	(void)self;
	PGconn? opened = open_pg_connection(connection_string);
	if (catch err = opened)
	{
		if (err == CONNECT_TIMED_OUT)
		{
			return sql::CONNECTION_FAILURE~;
		}
		return err~;
	}
	PGconn conn = opened;

	PostgresConnection* c = mem::new(PostgresConnection);
	c.conn = conn;
	c.reset_session();
	return c;
}

fn void? PostgresConnection.ping(&self) @dynamic
{
	PGresult res = pq::exec(self.conn, "");
	defer pq::clear(res);
	if (res == null || pq::result_status(res) != pq::ExecStatusType.EMPTY_QUERY)
	{
		return sql::CONNECTION_FAILURE~;
	}
}

fn void PostgresConnection.close(&self) @dynamic
{
	pq::finish(self.conn);
	self._last_error.free(mem);
	self._last_sqlstate.free(mem);
	mem::free(self);
}

fn String PostgresConnection.last_error(&self) @dynamic
{
	return self._last_error;
}

fn String PostgresConnection.last_sqlstate(&self) @dynamic
{
	return self._last_sqlstate;
}

<*
	Answers whether the connection is known to be broken.

	`PQstatus` reads the state libpq keeps of the connection, which it sets to
	BAD when it cannot reach the server any more, or when the server closed the
	connection. Nothing is sent. That is the only sign of a broken connection
	without a round trip: a connection whose socket died without the driver
	hearing of it answers false here, until one of its commands fails.
*>
fn bool PostgresConnection.is_dead(&self) @dynamic
{
	if (self == null)
	{
		return true;
	}
	return !self.connected();
}

fn bool PostgresConnection.connected(&self)
{
	return pq::status(self.conn) == pq::ConnStatusType.OK;
}

<*
	Keeps the message and the SQLSTATE of the last failed command on this
	connection.

	Both come from `res`, which is about to be released, so they are copied. A
	null result carries no message: then the connection is the problem, and its
	message is kept.
*>
fn void PostgresConnection.set_last_error(&self, PGresult res)
{
	self._last_error.free(mem);
	self._last_sqlstate.free(mem);

	ZString message = pq::result_error_message(res);
	if (res == null || message.str_view().len == 0)
	{
		message = pq::error_message(self.conn);
	}
	self._last_error = message.str_view().copy(mem);

	if (try sqlstate = result_sqlstate(res) && sqlstate.len > 0)
	{
		self._last_sqlstate = sqlstate.copy(mem);
	}
	else
	{
		self._last_sqlstate = {};
	}

	if (!self.connected())
	{
		self._tx_in_progress = false;
	}
}

fn void PostgresConnection.reset_session(&self)
{
	self._tx_in_progress = false;
	self.prepared_marks[..] = PreparedMark.NOT_PREPARED;
}

// Answers a result the server accepted: COMMAND_OK or TUPLES_OK. Any other
// result is released, leaves its error on the connection, and answers
// COMMAND_FAILED.
fn PGresult? PostgresConnection.checked_result(&self, PGresult res)
{
	if (res == null)
	{
		self.set_last_error(res);
		return sql::COMMAND_FAILED~;
	}

	ExecStatusType status = pq::result_status(res);
	if (status != pq::ExecStatusType.TUPLES_OK && status != pq::ExecStatusType.COMMAND_OK)
	{
		self.set_last_error(res);
		pq::clear(res);
		return sql::COMMAND_FAILED~;
	}

	return res;
}

// Sends `command` with `param_values` as its parameters, the server inferring
// their types.
fn PGresult? PostgresConnection.run_params(&self, String command, ZString[] param_values)
{
	return self.run_params_in(mem, command, param_values);
}

fn PGresult? PostgresConnection.run_params_in(&self, Allocator arena, String command, ZString[] param_values)
{
	ZString command_copy = command.zstr_copy(arena);
	defer sql_free_if_the_heap(arena, command_copy);
	PGresult res = pq::exec_params(self.conn, command_copy, (CInt)param_values.len,
		null, param_values.ptr, null, null, 0); // 0 = TEXT
	return self.checked_result(res);
}

// Runs `command` with `args` bound to its parameters, $1, $2, ...
//
// Every parameter is sent as text, or as NULL when it was passed as a null
// pointer. Its type is left to the server, which infers it from where the
// parameter is used in the command, unless the command is a registered
// statement with declared parameter types.
//
// A parameter of a native type — a timestamp, a real number, an array or a
// list — is sent in the binary format of PostgreSQL instead, see
// native_params.c3; a command with any such parameter does not run as a
// prepared statement.
//
// A command that is registered as a prepared statement is run as one, see
// `register_prepared`. Any other command is sent as it is.
//
// @return? COMMAND_FAILED : "The server rejected the command, or the connection is gone"
fn PGresult? PostgresConnection.bind_parameters_and_exec(&self, String command, args...)
{
	return self.bind_parameters_and_exec_in(mem, command, ...args);
}

fn PGresult? PostgresConnection.bind_parameters_and_exec_in(&self, Allocator arena, String command, args...)
{
	if (sql_pq::argument_list_holds_a_native(...args))
	{
		return self.bind_native_and_exec_in(arena, command, ...args);
	}

	ZString[] param_values = alloc::new_array(arena, ZString, args.len);

	DString[] texts = alloc::new_array(arena, DString, args.len);
	defer
	{
		foreach (&text : texts)
		{
			sql_free_dstring_if_the_heap(text, arena);
		}
		sql_free_if_the_heap(arena, texts.ptr);
		sql_free_if_the_heap(arena, param_values.ptr);
	}

	foreach (idx, val : args)
	{
		any value = sql::param_value(val);
		if (sql::param_is_null(value))
		{
			continue;
		}
		texts[idx].init(arena);
		if (catch texts[idx].appendf("%s", value))
		{
			return sql::PARAM_BINDING_FAILED~;
		}

		// A text parameter reaches libpq as a zero-ended string: a zero byte
		// inside it would cut it short, without anyone noticing.
		if (texts[idx].str_view().contains_char('\0'))
		{
			return sql::PARAM_BINDING_FAILED~;
		}
		param_values[idx] = texts[idx].zstr_view();
	}

	// The registry is walked by the pointers of its commands, which costs one
	// comparison per registered statement.
	RegisteredStatement*? statement = find_registered(command);
	if (catch statement)
	{
		return self.run_params_in(arena, command, param_values);
	}
	return self.run_prepared_in(arena, statement, command, param_values);
}

fn sql::Result? PostgresConnection.query(&self, String command, args...) @dynamic
{
	return self.query_in(mem, command, ...args);
}

fn sql::Result? PostgresConnection.query_in(&self, Allocator arena, String command, args...) @dynamic
{
	PGresult result = self.bind_parameters_and_exec_in(arena, command, ...args)!;

	PostgresResult* res = alloc::new(arena, PostgresResult);
	res.allocator = arena;
	res.result = result;
	res.row_count = pq::ntuples(result);
	res.col_count = pq::nfields(result);
	res.current_row = -1;

	return res;
}

fn sz? PostgresConnection.exec(&self, String command, args...) @dynamic
{
	return self.exec_in(mem, command, ...args);
}

fn sz? PostgresConnection.exec_in(&self, Allocator arena, String command, args...) @dynamic
{
	PGresult? executed = self.bind_parameters_and_exec_in(arena, command, ...args);
	if (catch err = executed)
	{
		return err~;
	}
	PGresult result = executed;
	defer pq::clear(result);

	// The answer is the count of the command tag. A write — INSERT, UPDATE,
	// DELETE or MERGE — carries how many rows it wrote in its tag, with or
	// without RETURNING. Any other tag answers zero, a count in it or not:
	// SELECT, whose rows are `query`'s to read, and commands such as CREATE
	// and SET. What the verb is, the tag itself says.
	String tag = pq::cmd_status(result).str_view();
	if (!tag.starts_with("INSERT ") && !tag.starts_with("UPDATE ")
		&& !tag.starts_with("DELETE ") && !tag.starts_with("MERGE "))
	{
		return 0;
	}

	// The count is the last number of the tag.
	String affected = pq::cmd_tuples(result).str_view();
	if (affected.len == 0)
	{
		return 0;
	}
	ulong? parsed = affected.to_ulong();
	if (catch parsed)
	{
		return sql::PARSE_ERROR~;
	}
	return (sz)parsed;
}

// Runs a transaction statement, which has to answer COMMAND_OK.
//
// @return? COMMAND_FAILED : "The server rejected the statement, or the connection is gone"
fn void? PostgresConnection.run_tx_statement(&self, ZString statement)
{
	PGresult res = pq::exec(self.conn, statement);
	defer pq::clear(res);
	if (res == null || pq::result_status(res) != pq::ExecStatusType.COMMAND_OK)
	{
		self.set_last_error(res);
		return sql::COMMAND_FAILED~;
	}
}

fn void? PostgresConnection.tx_begin(&self) @dynamic
{
	if (self._tx_in_progress)
	{
		return sql::TX_ALREADY_IN_PROGRESS~;
	}

	PostgresConnection.run_tx_statement(self, "BEGIN")!;
	self._tx_in_progress = true;
}

<*
	Commits the transaction.

	The server answers COMMAND_OK whether it committed the transaction or
	rolled it back, so the tag of the answer is what tells them apart. A
	failed statement aborts the transaction it ran in, and the server then
	answers the commit with the tag ROLLBACK, having written nothing. Taking
	that answer for a commit would report a transaction as committed of which
	nothing remains: TX_ROLLED_BACK is answered instead.

	The transaction is over when this returns, whatever the server answered.
*>
fn void? PostgresConnection.tx_commit(&self) @dynamic
{
	defer self._tx_in_progress = false;

	PGresult res = pq::exec(self.conn, "COMMIT");
	defer pq::clear(res);
	if (res == null || pq::result_status(res) != pq::ExecStatusType.COMMAND_OK)
	{
		self.set_last_error(res);
		return sql::COMMAND_FAILED~;
	}

	// Only the tag COMMIT says that the transaction was committed.
	if (pq::cmd_status(res).str_view() != "COMMIT")
	{
		return sql::TX_ROLLED_BACK~;
	}
}

// The transaction is over when this returns, whatever the server answered.
fn void? PostgresConnection.tx_rollback(&self) @dynamic
{
	defer self._tx_in_progress = false;
	PostgresConnection.run_tx_statement(self, "ROLLBACK")!;
}

fn bool PostgresConnection.tx_in_progress(&self) @dynamic
{
	// The server ended the transaction when the connection went away, even if
	// the driver did not see it happen.
	return self._tx_in_progress && self.connected();
}

// ---------------------------------------------------------------------------
// Result
// ---------------------------------------------------------------------------

fn sz PostgresResult.num_columns(&self) @dynamic
{
	return (sz)self.col_count;
}

fn String? PostgresResult.column_name(&self, sz fieldnum) @dynamic
{
	if (fieldnum < 0 || fieldnum >= (sz)self.col_count)
	{
		return sql::ILLEGAL_COLUMN_ACCESS~;
	}
	return pq::fname(self.result, (CInt)fieldnum).str_view();
}

fn sz? PostgresResult.column_index(&self, String name) @dynamic
{
	if (name.len == 0)
	{
		return NOT_FOUND~;
	}

	if (name.contains_char('"'))
	{
		String wanted = name.strip_prefix("\"").strip_suffix("\"");
		if (wanted.len == 0)
		{
			return NOT_FOUND~;
		}
		for (CInt i = 0; i < self.col_count; i++)
		{
			if (pq::fname(self.result, i).str_view() == wanted)
			{
				return (sz)i;
			}
		}
		return NOT_FOUND~;
	}

	for (CInt i = 0; i < self.col_count; i++)
	{
		String column = pq::fname(self.result, i).str_view();
		if (column.len != name.len)
		{
			continue;
		}
		if (column.compare_to_ignore_case(name) == 0)
		{
			return (sz)i;
		}
	}
	return NOT_FOUND~;
}

fn bool PostgresResult.next(&self) @dynamic
{
	self.current_row++;
	return self.current_row < self.row_count;
}

<*
	Answers nothing, always.

	The driver receives a whole command before it answers a result: `query`
	answers one only for a command the server completed, TUPLES_OK or
	COMMAND_OK, with every row in memory. A command that failed, at its first
	row as at its last, answered COMMAND_FAILED from `query` instead. `next`
	walks rows that are already there, so a result ends by running out of
	rows and in no other way.
*>
fn void? PostgresResult.finished(&self) @dynamic
{
	(void)self;
	return;
}

fn void? PostgresResult.scan_field(&self, sz fieldnum, any dest) @dynamic
{
	// Before the first row, past the last one, or on a column the result does
	// not have: libpq would hand out nothing, and the read would crash.
	if (self.current_row < 0 || self.current_row >= self.row_count
		|| fieldnum < 0 || fieldnum >= (sz)self.col_count)
	{
		return sql::ILLEGAL_COLUMN_ACCESS~;
	}

	bool is_null = pq::getisnull(self.result, self.current_row, (CInt)fieldnum);
	String raw = "";
	if (!is_null)
	{
		raw = pq::getvalue(self.result, self.current_row, (CInt)fieldnum).str_view();
	}
	sql::convert_value(raw, is_null, dest)!;
}

// True when the result is on a row that has the column `fieldnum`: what
// `column_text` and `column_is_null` ask before they read, as `scan_field` does.
fn bool PostgresResult.has_field(&self, sz fieldnum)
{
	return self.current_row >= 0 && self.current_row < self.row_count
		&& fieldnum >= 0 && fieldnum < (sz)self.col_count;
}

// A view into the result, which libpq keeps until the result is cleared.
fn Maybe{String}? PostgresResult.column_text(&self, sz fieldnum) @dynamic
{
	if (!self.has_field(fieldnum))
	{
		return sql::ILLEGAL_COLUMN_ACCESS~;
	}
	if (pq::getisnull(self.result, self.current_row, (CInt)fieldnum))
	{
		return maybe::EMPTY{String};
	}
	return maybe::value{String}(pq::getvalue(self.result, self.current_row, (CInt)fieldnum).str_view());
}

fn bool? PostgresResult.column_is_null(&self, sz fieldnum) @dynamic
{
	if (!self.has_field(fieldnum))
	{
		return sql::ILLEGAL_COLUMN_ACCESS~;
	}
	return pq::getisnull(self.result, self.current_row, (CInt)fieldnum);
}

// The answer is whole in the client by the time a query returns — libpq
// buffered it — so its size is known before any row is read.
fn sql::AnswerSize? PostgresResult.answer_size(&self) @dynamic
{
	sql::AnswerSize size = { .rows = (sz)self.row_count, .bytes = 0 };
	for (CInt row = 0; row < self.row_count; row++)
	{
		for (CInt column = 0; column < self.col_count; column++)
		{
			size.bytes += (sz)pq::getlength(self.result, row, column);
		}
	}
	return size;
}

fn void? PostgresResult.scan(&self, dests...) @dynamic
{
	foreach (idx, dest : dests)
	{
		self.scan_field((sz)idx, dest)!;
	}
}

fn void PostgresResult.close(&self) @dynamic
{
	pq::clear(self.result);
	sql_free_if_the_heap(self.allocator, self);
}
