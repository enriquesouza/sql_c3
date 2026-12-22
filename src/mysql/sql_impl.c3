module sql_mysql @feat(MYSQL);

import std::collections::maybe;
import std::encoding::hex;
import std::io;
import mysql8;
import sql;

struct MysqlFieldHead
{
	ZString name;
}

extern fn ZString mysql_sqlstate(Mysql mysql) @cname("mysql_sqlstate");

struct MysqlDriver (sql::Driver)
{
	int _x;
}

struct MysqlResult (sql::Result)
{
	CUInt num_fields;
	MysqlStmt stmt;
	MysqlRes metadata;
	bool on_row;
	bool ended;
	bool failed;
	MysqlConnection* connection;
	DString value;
	Allocator allocator;
}

const CInt MYSQL_DATA_TRUNCATED = 101;

struct MysqlConnection (sql::Connection)
{
	Mysql conn;
	String _last_error;
	String _last_sqlstate;
	bool autocommit;
}

struct MysqlParams
{
	MysqlBind[] binds;
	ZString[] texts;
	bool[] nulls;
}

fn bool mysql_allocator_is_heap(Allocator allocator)
{
	return allocator.ptr == mem.ptr;
}

fn void mysql_free_if_heap(Allocator allocator, void* ptr)
{
	if (mysql_allocator_is_heap(allocator))
	{
		alloc::free(allocator, ptr);
	}
}

fn void mysql_free_dstring_if_heap(DString* text, Allocator allocator)
{
	if (mysql_allocator_is_heap(allocator))
	{
		text.free();
	}
}

fn void MysqlDriver.free(&self) @dynamic
{
	mysql8::library_end();
	mem::free(self);
}

bool client_library_started @private;

fn void register_mysql() @init @private
{
	client_library_started = mysql8::library_init(0, null, null) == 0;
	sql::register_driver("mysql", mem::new(MysqlDriver));
}

struct MysqlTarget
{
	ZString host;
	ZString user;
	ZString password;
	ZString database;
	CUInt port;
}

fn void MysqlTarget.free(&self)
{
	mem::free(self.host);
	mem::free(self.user);
	mem::free(self.password);
	mem::free(self.database);
}

<*
	A zero-ended copy of `text` on the heap, with its percent escapes decoded,
	as in any URL: p%40ss is p@ss.

	Each part of a connection string reaches the client library as a C string,
	where a zero byte would cut it short. No escape may stand for one, and a
	text that has one is refused as well.

	@param text : "The text of one part of a connection string, as written"
	@return "The decoded text, zero-ended"
	@return? sql::CONNECTION_FAILURE : "An escape is not two hexadecimal digits or stands for a zero byte, or the text has a zero byte"
*>
fn ZString? percent_decode_zstr(String text)
{
	if (text.contains_char('\0'))
	{
		return sql::CONNECTION_FAILURE~;
	}
	if (!text.contains_char('%'))
	{
		return text.zstr_copy(mem);
	}

	DString out = dstring::new_with_capacity(mem, text.len);
	defer out.free();

	String rest = text;
	while (try pct = rest.index_of_char('%'))
	{
		if (pct > 0)
		{
			out.append_string(rest[:pct]);
		}
		if (pct + 2 >= rest.len)
		{
			return sql::CONNECTION_FAILURE~;
		}
		char[1] decoded_byte;
		if (catch hex::decode_into(decoded_byte[..], rest[pct + 1 : 2]))
		{
			return sql::CONNECTION_FAILURE~;
		}
		if (decoded_byte[0] == 0)
		{
			return sql::CONNECTION_FAILURE~;
		}
		out.append_char(decoded_byte[0]);
		rest = rest[pct + 3 ..];
	}
	if (rest.len > 0)
	{
		out.append_string(rest);
	}
	return out.copy_zstr(mem);
}

<*
	Reads the parts of a connection string, which is a URL:
	    mysql://user:password@host:port/database

	The user, the password, the host and the database are percent-decoded. The
	first : ends the user and the first @ ends the password, so a password with
	either in it has to be encoded. An IPv6 address goes between brackets. The
	port is 3306 when the string has none, and a ? or a # ends the database.

	The string is read here and not with the URL parser of the standard library,
	which needs the temp allocator: that is main-thread only, and a pool opens
	its connections from the threads that use it.

	@param connection_string : "The connection string as a URL"
	@return "The parts. Release them with `free`"
	@return? sql::CONNECTION_FAILURE : "The string is not a connection string: it has no ://, a part is malformed or the port is not a port"
*>
fn MysqlTarget? read_mysql_target(String connection_string)
{
	MysqlTarget target = {};
	defer catch target.free();

	String url = connection_string.trim();
	sz? scheme_end = url.index_of("://");
	if (catch scheme_end)
	{
		return sql::CONNECTION_FAILURE~;
	}
	String rest = url[scheme_end + 3 ..];

	sz authority_end = rest.index_of_chars("/?#") ?? rest.len;
	String authority = rest[0:authority_end];
	String tail = rest[authority_end ..];

	String userinfo = authority;
	String hostport = "";
	if (try at = authority.index_of_char('@'))
	{
		userinfo = authority[0:at];
		hostport = authority[at + 1 ..];
	}
	String user = userinfo;
	String password = "";
	if (try colon = userinfo.index_of_char(':'))
	{
		user = userinfo[0:colon];
		password = userinfo[colon + 1 ..];
	}

	String host = hostport;
	String port_text = "";
	if (hostport.starts_with("["))
	{
		sz? close = hostport.index_of_char(']');
		if (catch close)
		{
			return sql::CONNECTION_FAILURE~;
		}
		host = hostport[1:close - 1];
		String after = hostport[close + 1 ..];
		if (after.len > 0)
		{
			if (after[0] != ':')
			{
				return sql::CONNECTION_FAILURE~;
			}
			port_text = after[1..];
		}
	}
	else
	{
		if (try port_colon = hostport.index_of_char(':'))
		{
			host = hostport[0:port_colon];
			port_text = hostport[port_colon + 1 ..];
		}
		else
		{
			host = hostport;
		}
	}

	int port = 3306;
	if (port_text.len > 0)
	{
		int? parsed = port_text.to_int();
		if (catch parsed)
		{
			return sql::CONNECTION_FAILURE~;
		}
		port = parsed;
		if (port < 1 || port > 65535)
		{
			return sql::CONNECTION_FAILURE~;
		}
	}
	foreach (c : host)
	{
		if (c.is_cntrl())
		{
			return sql::CONNECTION_FAILURE~;
		}
	}

	String database = "";
	if (tail.len > 0 && tail[0] == '/')
	{
		sz database_end = tail.index_of_chars("?#") ?? tail.len;
		database = tail[1 : database_end - 1];
	}

	target.host = percent_decode_zstr(host)!;
	target.user = percent_decode_zstr(user)!;
	target.password = percent_decode_zstr(password)!;
	target.database = percent_decode_zstr(database)!;
	target.port = (CUInt)port;
	return target;
}

fn sql::Connection? MysqlDriver.open(&self, String connection_string) @dynamic
{
	if (!client_library_started)
	{
		return sql::CONNECTION_FAILURE~;
	}

	MysqlTarget target = read_mysql_target(connection_string)!;
	defer target.free();

	Mysql mysql = mysql8::init(null);
	if (mysql == null)
	{
		return sql::CONNECTION_FAILURE~;
	}
	Mysql connected = mysql8::real_connect(mysql, target.host, target.user, target.password,
		target.database, target.port, null, 0);
	if (connected == null)
	{
		// mysql_init allocated a handle. It has to be closed even on failure.
		mysql8::close(mysql);
		return sql::CONNECTION_FAILURE~;
	}

	MysqlConnection* conn = mem::new(MysqlConnection);
	conn.conn = connected;
	conn.autocommit = true; // The default for a new connection
	return conn;
}

// ---------------------------------------------------------------------------
// Connection
// ---------------------------------------------------------------------------

fn void? MysqlConnection.ping(&self) @dynamic
{
	if (mysql8::ping(self.conn) != 0)
	{
		self.set_last_error();
		return sql::CONNECTION_FAILURE~;
	}
}

fn void MysqlConnection.close(&self) @dynamic
{
	mysql8::close(self.conn);
	self._last_error.free(mem);
	self._last_sqlstate.free(mem);
	mem::free(self);
}

fn String MysqlConnection.last_error(&self) @dynamic
{
	return self._last_error;
}

fn String MysqlConnection.last_sqlstate(&self) @dynamic
{
	return self._last_sqlstate;
}

fn bool MysqlConnection.is_dead(&self) @dynamic
{
	// A MySQL connection that went away is only found out by a command that
	// fails, since answering has to stay without a round trip.
	return self == null;
}

// Keeps the message and the SQLSTATE of the last failed command. libmysqlclient
// owns the original texts and overwrites them, so both are copied.
fn void MysqlConnection.set_last_error(&self)
{
	self._last_error.free(mem);
	self._last_sqlstate.free(mem);
	self._last_error = mysql8::error(self.conn).copy(mem);
	self._last_sqlstate = mysql_sqlstate(self.conn).copy(mem);
}

// Not declared by the `mysql8` binding. The message and the SQLSTATE of the
// last error of a statement, five characters or "00000". The client library
// keeps them with the statement, apart from the ones of the connection.
extern fn ZString mysql_stmt_error(MysqlStmt stmt) @cname("mysql_stmt_error");
extern fn ZString mysql_stmt_sqlstate(MysqlStmt stmt) @cname("mysql_stmt_sqlstate");

// Same as `set_last_error`, for a command that failed in its statement. The
// statement has to be open still.
fn void MysqlConnection.set_last_stmt_error(&self, MysqlStmt stmt)
{
	self._last_error.free(mem);
	self._last_sqlstate.free(mem);
	self._last_error = mysql_stmt_error(stmt).copy(mem);
	self._last_sqlstate = mysql_stmt_sqlstate(stmt).copy(mem);
}

// Binds `args` to the parameters of the statement, all of them as text.
//
// The legacy wrapper uses `mem`; the `_in` form uses its caller's allocator.
//
// @return? PARAM_BINDING_FAILED : "A parameter is a text with a zero byte in it"
// @return? UNSUPPORTED_BIND_TYPE : "The server rejected a parameter"
fn MysqlParams? bind_parameters(MysqlStmt stmt, args...)
{
	return bind_parameters_in(mem, stmt, ...args);
}

fn MysqlParams? bind_parameters_in(Allocator arena, MysqlStmt stmt, args...)
{
	MysqlBind[] binds = alloc::new_array(arena, MysqlBind, args.len);
	ZString[] texts = alloc::new_array(arena, ZString, args.len);
	bool[] nulls = alloc::new_array(bool, args.len);
	defer catch free_parameters_in(arena, binds, texts, nulls);

	foreach (idx, val : args)
	{
		MysqlBind bind = {};
		any value = sql::param_value(val);
		if (sql::param_is_null(value))
		{
			nulls[idx] = true;
			bind.is_null = &nulls[idx];
		}
		else
		{
			DString text;
			text.init(arena);
			defer mysql_free_dstring_if_heap(&text, arena);

			if (catch err = text.appendf("%s", value))
			{
				return err~;
			}

			if (text.str_view().contains_char('\0'))
			{
				return sql::PARAM_BINDING_FAILED~;
			}

			texts[idx] = text.copy_zstr(arena);
			bind.buffer_type = mysql8::FieldType.STRING;
			bind.buffer = texts[idx];
			bind.buffer_length = (CULong)texts[idx].str_view().len;
		}
		binds[idx] = bind;
	}

	if (mysql8::stmt_bind_param(stmt, binds.ptr))
	{
		return sql::UNSUPPORTED_BIND_TYPE~;
	}

	return { .binds = binds, .texts = texts, .nulls = nulls };
}

fn void free_parameters_in(Allocator arena, MysqlBind[] binds, ZString[] texts, bool[] nulls)
{
	foreach (text : texts)
	{
		mysql_free_if_heap(arena, text);
	}
	mysql_free_if_heap(arena, texts.ptr);
	mysql_free_if_heap(arena, nulls.ptr);
	mysql_free_if_heap(arena, binds.ptr);
}

fn void free_parameters(MysqlBind[] binds, ZString[] texts, bool[] nulls)
{
	free_parameters_in(mem, binds, texts, nulls);
}

fn void release_statement(MysqlStmt stmt, MysqlRes metadata, Maybe{MysqlParams} params = {})
{
	release_statement_in(mem, stmt, metadata, params);
}

fn void release_statement_in(Allocator arena, MysqlStmt stmt, MysqlRes metadata, Maybe{MysqlParams} params = {})
{
	if (try p = params.get())
	{
		free_parameters_in(arena, p.binds, p.texts, p.nulls);
	}
	mysql8::stmt_free_result(stmt);
	if (metadata != null)
	{
		mysql8::free_result(metadata);
	}
	mysql8::stmt_close(stmt);
}

// Prepares `command`, binds `args` and executes it.
//
// The parameters are released as soon as the statement was executed: the
// client library reads them during the execution, and the statement is not
// executed a second time. On success the statement is left open, and the
// caller closes it with `release_statement`. On failure the statement is
// already closed.
//
// @return? PREPARE_FAILED : "The server could not prepare the command"
// @return? COMMAND_FAILED : "The server rejected the command"
// @return? PARAM_BINDING_FAILED : "A parameter is a text with a zero byte in it"
// @return? UNSUPPORTED_BIND_TYPE : "The server rejected a parameter"
fn MysqlStmt? MysqlConnection.prepare_bind_and_execute(&self, String command, args...)
{
	return self.prepare_bind_and_execute_in(mem, command, ...args);
}

fn MysqlStmt? MysqlConnection.prepare_bind_and_execute_in(&self, Allocator arena, String command, args...)
{
	MysqlStmt stmt = mysql8::stmt_init(self.conn);
	if (stmt == null)
	{
		return sql::PREPARE_FAILED~;
	}

	ZString command_copy = command.zstr_copy(arena);
	defer mysql_free_if_heap(arena, command_copy);
	if (mysql8::stmt_prepare(stmt, command_copy, (CULong)command.len) != 0)
	{
		self.set_last_stmt_error(stmt);
		mysql8::stmt_close(stmt);
		return sql::PREPARE_FAILED~;
	}

	MysqlParams? bound = bind_parameters_in(arena, stmt, ...args);
	if (catch err = bound)
	{
		mysql8::stmt_close(stmt);
		return err~;
	}
	MysqlParams params = bound;

	if (mysql8::stmt_execute(stmt) != 0)
	{
		self.set_last_stmt_error(stmt);
		free_parameters_in(arena, params.binds, params.texts, params.nulls);
		mysql8::stmt_close(stmt);
		return sql::COMMAND_FAILED~;
	}
	free_parameters_in(arena, params.binds, params.texts, params.nulls);

	return stmt;
}

fn sql::Result? MysqlConnection.query(&self, String command, args...) @dynamic
{
	return self.query_in(mem, command, ...args);
}

fn sql::Result? MysqlConnection.query_in(&self, Allocator arena, String command, args...) @dynamic
{
	MysqlStmt? prepared = self.prepare_bind_and_execute_in(arena, command, ...args);
	if (catch err = prepared)
	{
		return err~;
	}
	MysqlStmt stmt = prepared;

	MysqlRes metadata = null;
	MysqlResult* result = null;
	bool keep = false;
	defer
	{
		if (!keep)
		{
			release_statement_in(arena, stmt, metadata);
			mysql_free_if_heap(arena, result);
		}
	};

	result = alloc::new(arena, MysqlResult);
	result.allocator = arena;
	result.stmt = stmt;
	result.num_fields = mysql8::stmt_field_count(stmt);
	result.metadata = mysql8::stmt_result_metadata(stmt);
	metadata = result.metadata;
	result.connection = self;

	MysqlBind[] empty_bind = alloc::new_array(arena, MysqlBind, (sz)result.num_fields);
	bool bound = mysql8::stmt_bind_result(stmt, empty_bind.ptr);
	mysql_free_if_heap(arena, empty_bind.ptr);
	if (bound)
	{
		self.set_last_stmt_error(stmt);
		return sql::PARAM_BINDING_FAILED~;
	}

	if (result.num_fields > 0 && mysql8::stmt_store_result(stmt) != 0)
	{
		self.set_last_stmt_error(stmt);
		return sql::COMMAND_FAILED~;
	}

	keep = true;
	return result;
}

fn sz? MysqlConnection.exec(&self, String command, args...) @dynamic
{
	return self.exec_in(mem, command, ...args);
}

fn sz? MysqlConnection.exec_in(&self, Allocator arena, String command, args...) @dynamic
{
	MysqlStmt? prepared = self.prepare_bind_and_execute_in(arena, command, ...args);
	if (catch err = prepared)
	{
		return err~;
	}
	MysqlStmt stmt = prepared;
	defer release_statement_in(arena, stmt, null);

	CULong rows = mysql8::stmt_affected_rows(stmt);
	// libmysqlclient answers (CULong)-1 for a command that affects no rows.
	if (rows == (CULong)(-1)) return 0;
	return (sz)rows;
}

fn void? MysqlConnection.tx_begin(&self) @dynamic
{
	if (!self.autocommit)
	{
		return sql::TX_ALREADY_IN_PROGRESS~;
	}
	if (mysql8::autocommit(self.conn, mysql8::Autocommit.AUTOCOMMIT_OFF))
	{
		self.set_last_error();
		return sql::COMMAND_FAILED~;
	}
	self.autocommit = false;
}

fn void? MysqlConnection.tx_commit(&self) @dynamic
{
	// The transaction is over when this returns, whatever the server answered.
	defer self.leave_transaction();
	if (mysql8::commit(self.conn))
	{
		self.set_last_error();
		return sql::COMMAND_FAILED~;
	}
}

fn void? MysqlConnection.tx_rollback(&self) @dynamic
{
	defer self.leave_transaction();
	if (mysql8::rollback(self.conn))
	{
		self.set_last_error();
		return sql::COMMAND_FAILED~;
	}
}

// Ends the transaction by switching autocommit back on. The connection is only
// counted as out of the transaction when the server agreed to that: otherwise
// its statements would still run inside a transaction that no one would
// commit. `tx_in_progress` then keeps answering true, and the pool rolls the
// connection back again, closing it when that fails as well.
fn void MysqlConnection.leave_transaction(&self)
{
	if (mysql8::autocommit(self.conn, mysql8::Autocommit.AUTOCOMMIT_ON))
	{
		self.set_last_error();
		return;
	}
	self.autocommit = true;
}

fn bool MysqlConnection.tx_in_progress(&self) @dynamic
{
	return !self.autocommit;
}

// ---------------------------------------------------------------------------
// Result
// ---------------------------------------------------------------------------

fn sz MysqlResult.num_columns(&self) @dynamic
{
	return (sz)self.num_fields;
}

// The name points into the metadata of the statement: read it before `close`.
fn String? MysqlResult.column_name(&self, sz fieldnum) @dynamic
{
	if (self.metadata == null || fieldnum < 0 || fieldnum >= (sz)self.num_fields)
	{
		return sql::ILLEGAL_COLUMN_ACCESS~;
	}
	MysqlFieldHead* field = mysql8::fetch_field_direct(self.metadata, (CUInt)fieldnum);
	return field.name.str_view();
}

fn sz? MysqlResult.column_index(&self, String name) @dynamic
{
	for (sz i = 0; i < (sz)self.num_fields; i++)
	{
		if (try col = self.column_name(i) && col == name)
		{
			return i;
		}
	}
	return NOT_FOUND~;
}

fn bool MysqlResult.next(&self) @dynamic
{
	// A result ends once: nothing is fetched again after that.
	if (self.ended)
	{
		return false;
	}

	// 0 means a row was fetched; so does MYSQL_DATA_TRUNCATED, which is what
	// the empty buffers of `query` make the library answer for every row.
	// MYSQL_NO_DATA means there are no more rows. Anything else is a failure,
	// which `next` answers like the end of the rows: `finished` tells it
	// apart.
	CInt outcome = mysql8::stmt_fetch(self.stmt);
	if (outcome == 0 || outcome == MYSQL_DATA_TRUNCATED)
	{
		self.on_row = true;
		return true;
	}

	self.on_row = false;
	self.ended = true;
	self.failed = (outcome != mysql8::MYSQL_NO_DATA);
	// The connection is told of the failure now, while its message is still
	// the one of this fetch. `finished` only answers the fault.
	if (self.failed)
	{
		self.connection.set_last_error();
	}
	return false;
}

<*
	Answers whether the result ended by failing, for the loop over `next`.

	The connection was told of the failure by the `next` that met it, so
	`last_error` and `last_sqlstate` describe it here.

	@return? sql::COMMAND_FAILED : "The statement failed while producing its rows: the rows read are a truncated result"
*>
fn void? MysqlResult.finished(&self) @dynamic
{
	if (self.failed) return sql::COMMAND_FAILED~;
	return;
}

<*
	Fetches the column `fieldnum` of the current row into `self.value`.

	The size of the column is not known upfront, so it is fetched in chunks.
	The value is kept from one column to the next: its buffer is reused and
	lives in the allocator of the result.

	@return "The fetched text, or EMPTY when the column is NULL"
	@return? sql::ILLEGAL_COLUMN_ACCESS : "The result has no such column"
	@return? sql::UNKNOWN_ERROR : "libmysqlclient could not fetch the column"
*>
fn Maybe{String}? MysqlResult.fetch_text(&self, sz fieldnum)
{
	if (!self.on_row || fieldnum < 0 || fieldnum >= (sz)self.num_fields)
	{
		return sql::ILLEGAL_COLUMN_ACCESS~;
	}

	if (!self.value)
	{
		self.value.init(self.allocator);
	}
	else
	{
		self.value.clear();
	}

	const sz CHUNK = 1024;
	char[CHUNK] buffer;

	CULong fetched = 0;
	bool is_null = false;

	MysqlBind bind = {};
	bind.buffer_type = mysql8::FieldType.STRING;
	bind.buffer = (void*)&buffer;
	bind.buffer_length = (CULong)CHUNK;
	bind.length = &fetched;
	bind.is_null = &is_null;

	while (true)
	{
		if (mysql8::stmt_fetch_column(self.stmt, &bind, (CUInt)fieldnum, bind.offset) != 0)
		{
			return sql::UNKNOWN_ERROR~;
		}
		sz remaining = (sz)fetched - (sz)bind.offset;
		if (remaining == 0)
		{
			break;
		}
		sz copied = min(remaining, CHUNK);
		self.value.append_bytes(buffer[0 : copied]);
		bind.offset += (CULong)copied;
		if ((sz)bind.offset >= (sz)fetched)
		{
			break;
		}
	}

	if (is_null)
	{
		return maybe::EMPTY{String};
	}
	return maybe::value{String}(self.value.str_view());
}

fn void? MysqlResult.scan_field(&self, sz fieldnum, any dest) @dynamic
{
	Maybe{String} value = self.fetch_text(fieldnum)!;
	if (try text = value.get())
	{
		sql::convert_value(text, false, dest)!;
	}
	else
	{
		sql::convert_value("", true, dest)!;
	}
}

fn Maybe{String}? MysqlResult.column_text(&self, sz fieldnum) @dynamic
{
	return self.fetch_text(fieldnum);
}

fn bool? MysqlResult.column_is_null(&self, sz fieldnum) @dynamic
{
	Maybe{String} value = self.fetch_text(fieldnum)!;
	return !@ok(value.get());
}

fn sql::AnswerSize? MysqlResult.answer_size(&self) @dynamic
{
	(void)self;
	return sql::NOT_IMPLEMENTED~;
}

fn void? MysqlResult.scan(&self, dests...) @dynamic
{
	foreach (idx, dest : dests)
	{
		self.scan_field((sz)idx, dest)!;
	}
}

fn void MysqlResult.close(&self) @dynamic
{
	release_statement_in(self.allocator, self.stmt, self.metadata);
	if (mysql_allocator_is_heap(self.allocator))
	{
		self.value.free();
	}
	mysql_free_if_heap(self.allocator, self);
}
