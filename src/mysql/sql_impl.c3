// MySQL driver, on top of the `mysql8` binding (libmysqlclient).
//
// The module is only compiled when the feature MYSQL is set, which also
// requires the `mysql8` binding among the dependencies of the project:
//     c3c build -D MYSQL
// That keeps sql_c3 usable on a machine without libmysqlclient.
module sql_mysql @feat(MYSQL);

import std::io;
import mysql8;
import sql;

// Start of the MYSQL_FIELD structure of libmysqlclient. Its first member is
// the name of the column. The binding returns a pointer to it as `void*`.
struct MysqlFieldHead
{
	ZString name;
}

// Not declared by the `mysql8` binding. Answers the SQLSTATE of the last
// error, five characters, or "00000" when there was none.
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

	// Set by `next` when the fetch ended the rows, or failed. From then on
	// `next` answers false without fetching again, and `finished` answers a
	// fault when `failed` is set.
	bool ended;
	bool failed;

	// The connection of the statement, which `next` tells of a failure.
	MysqlConnection* connection;

	// The text of the column fetched last. `column_text` is a view of it,
	// which lives until another column is fetched, or until `close`.
	DString value;
}

// What `stmt_fetch` answers for a row that was fetched from the server but
// does not fit the bound result buffers: MYSQL_DATA_TRUNCATED from mysql.h.
// The buffers of `query` are empty on purpose, since every value is read one
// at a time with `stmt_fetch_column`, so the library answers this for every
// row of a result.
const CInt MYSQL_DATA_TRUNCATED = 101;

struct MysqlConnection (sql::Connection)
{
	Mysql conn;
	String _last_error;
	String _last_sqlstate;
	bool autocommit;
}

// The parameters bound to a statement, together with the memory that keeps
// them valid until the statement has been executed.
struct MysqlParams
{
	MysqlBind* binds;
	ZString[] texts;
	bool[] nulls;
}

// ---------------------------------------------------------------------------
// Driver
// ---------------------------------------------------------------------------

fn void MysqlDriver.free(&self) @dynamic
{
	mysql8::library_end();
	mem::free(self);
}

// Whether the client library started. It is found out once, when the program
// loads: mysql_library_init is not thread safe, so it cannot be left to the
// threads that open connections.
bool client_library_started @private;

fn void register_mysql() @init @private
{
	// Zero is success. On anything else the library is not usable, and
	// `MysqlDriver.open` refuses every connection.
	client_library_started = mysql8::library_init(0, null, null) == 0;
	sql::register_driver("mysql", mem::new(MysqlDriver));
}

// The parts of a connection string that a connection is made with, each a
// zero-ended copy on the heap, which `free` releases:
//     mysql://user:password@host:port/database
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
	// The length is counted first, so that the copy is made in one piece.
	sz len = 0;
	sz i = 0;
	while (i < text.len)
	{
		char c = text[i];
		if (c == '%')
		{
			if (i + 2 >= text.len || !text[i + 1].is_xdigit() || !text[i + 2].is_xdigit())
			{
				return sql::CONNECTION_FAILURE~;
			}
			if (text[i + 1] == '0' && text[i + 2] == '0') return sql::CONNECTION_FAILURE~;
			i += 3;
		}
		else
		{
			if (c == 0) return sql::CONNECTION_FAILURE~;
			i++;
		}
		len++;
	}

	char[] decoded = mem::new_array(char, len + 1);
	decoded[len] = 0;
	i = 0;
	sz written = 0;
	while (i < text.len)
	{
		char c = text[i];
		if (c == '%')
		{
			c = (char)(text[i + 1].from_hex() * 16 + text[i + 2].from_hex());
			i += 3;
		}
		else
		{
			i++;
		}
		decoded[written++] = c;
	}
	return (ZString)decoded.ptr;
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

	@param self : "Receives the parts. Release them with `free`"
	@param connection_string : "The connection string as a URL"
	@return? sql::CONNECTION_FAILURE : "The string is not a connection string: it has no ://, a part is malformed or the port is not a port"
*>
fn void? MysqlTarget.read(MysqlTarget* self, String connection_string)
{
	*self = {};
	defer catch self.free();

	// Only blanks, or no scheme before ://: there is no host to connect to.
	String url = connection_string.trim();
	sz? scheme_end = url.index_of("://");
	if (catch scheme_end) return sql::CONNECTION_FAILURE~;
	String rest = url[scheme_end + 3 ..];

	// The authority ends where the path, the query or the fragment begins. A
	// range in C3 keeps its last character, so what ends before one is written
	// with a length.
	sz authority_end = rest.index_of_chars("/?#") ?? rest.len;
	String authority = rest[0:authority_end];
	String tail = rest[authority_end ..];

	String userinfo = authority;
	String hostport = "";
	sz at = authority.index_of_char('@') ?? authority.len;
	if (at < authority.len)
	{
		userinfo = authority[0:at];
		hostport = authority[at + 1 ..];
	}
	String user = userinfo;
	String password = "";
	sz colon = userinfo.index_of_char(':') ?? userinfo.len;
	if (colon < userinfo.len)
	{
		user = userinfo[0:colon];
		password = userinfo[colon + 1 ..];
	}

	String host = hostport;
	String port_text = "";
	if (hostport.starts_with("["))
	{
		sz close = hostport.index_of_char(']') ?? 0;
		if (close == 0) return sql::CONNECTION_FAILURE~;
		host = hostport[1:close - 1];
		String after = hostport[close + 1 ..];
		if (after.len > 0)
		{
			if (after[0] != ':') return sql::CONNECTION_FAILURE~;
			port_text = after[1..];
		}
	}
	else
	{
		sz port_colon = hostport.index_of_char(':') ?? hostport.len;
		host = hostport[0:port_colon];
		if (port_colon < hostport.len) port_text = hostport[port_colon + 1 ..];
	}

	int port = 3306;
	if (port_text.len > 0)
	{
		int? parsed = port_text.to_int();
		if (catch parsed) return sql::CONNECTION_FAILURE~;
		port = parsed;
		if (port < 1 || port > 65535) return sql::CONNECTION_FAILURE~;
	}
	foreach (c : host)
	{
		if (c.is_cntrl()) return sql::CONNECTION_FAILURE~;
	}

	// The path is the database name, without its leading slash.
	String database = "";
	if (tail.len > 0 && tail[0] == '/')
	{
		sz database_end = tail.index_of_chars("?#") ?? tail.len;
		database = tail[1 : database_end - 1];
	}

	self.host = percent_decode_zstr(host)!;
	self.user = percent_decode_zstr(user)!;
	self.password = percent_decode_zstr(password)!;
	self.database = percent_decode_zstr(database)!;
	self.port = (CUInt)port;
}

fn sql::Connection? MysqlDriver.open(&self, String connection_string) @dynamic
{
	// The client library did not start when the program loaded.
	if (!client_library_started)
	{
		return sql::CONNECTION_FAILURE~;
	}

	// The connection string is a URL: mysql://user:password@host:port/database.
	// Its parts have to live until the client library has read them.
	MysqlTarget target = {};
	MysqlTarget.read(&target, connection_string)!;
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
	mem::free(self._last_error.ptr);
	mem::free(self._last_sqlstate.ptr);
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
	mem::free(self._last_error.ptr);
	mem::free(self._last_sqlstate.ptr);
	self._last_error = mysql8::error(self.conn).str_view().copy(mem);
	self._last_sqlstate = mysql_sqlstate(self.conn).str_view().copy(mem);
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
	mem::free(self._last_error.ptr);
	mem::free(self._last_sqlstate.ptr);
	self._last_error = mysql_stmt_error(stmt).str_view().copy(mem);
	self._last_sqlstate = mysql_stmt_sqlstate(stmt).str_view().copy(mem);
}

// Binds `args` to the parameters of the statement, all of them as text.
//
// Nothing here uses the temp allocator, which is main-thread only: the text
// of a parameter is built and kept with `mem`.
//
// @return? PARAM_BINDING_FAILED : "A parameter is a text with a zero byte in it"
// @return? UNSUPPORTED_BIND_TYPE : "The server rejected a parameter"
fn MysqlParams? bind_parameters(MysqlStmt stmt, args...)
{
	MysqlBind[] binds = mem::new_array(MysqlBind, args.len);
	ZString[] texts = mem::new_array(ZString, args.len);
	bool[] nulls = mem::new_array(bool, args.len);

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
			text.init(mem);
			defer (void)text.free();

			if (catch err = text.appendf("%s", value))
			{
				free_parameters(binds.ptr, texts, nulls);
				return err~;
			}

			// A text parameter reaches the client library as a zero-ended
			// string: a zero byte inside it would cut it short, without anyone
			// noticing. The parameter is refused instead.
			foreach (c : text.str_view())
			{
				if (c == 0)
				{
					free_parameters(binds.ptr, texts, nulls);
					return sql::PARAM_BINDING_FAILED~;
				}
			}

			// The text is copied, since it has to outlive the call that
			// binds it: the statement is executed later.
			texts[idx] = text.copy_zstr(mem);
			bind.buffer_type = mysql8::FieldType.STRING;
			bind.buffer = texts[idx];
			bind.buffer_length = (CULong)texts[idx].str_view().len;
		}
		binds[idx] = bind;
	}

	// The library answers zero for success, which as a bool is false.
	if (mysql8::stmt_bind_param(stmt, binds.ptr))
	{
		free_parameters(binds.ptr, texts, nulls);
		return sql::UNSUPPORTED_BIND_TYPE~;
	}

	return { .binds = binds.ptr, .texts = texts, .nulls = nulls };
}

fn void free_parameters(MysqlBind* binds, ZString[] texts, bool[] nulls)
{
	foreach (text : texts)
	{
		mem::free(text);
	}
	mem::free(texts.ptr);
	mem::free(nulls.ptr);
	mem::free(binds);
}

// Releases the parameters and the statement of a command that was executed.
// `params` may be null: the parameters are usually released as soon as the
// command was executed, which `prepare_bind_and_execute` does.
fn void release_statement(MysqlStmt stmt, MysqlRes metadata, MysqlParams* params)
{
	if (params != null)
	{
		free_parameters(params.binds, params.texts, params.nulls);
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
	MysqlStmt stmt = mysql8::stmt_init(self.conn);
	if (stmt == null)
	{
		return sql::PREPARE_FAILED~;
	}

	// Zero-ended, since the client library takes a C string. The copy lives
	// until the statement was prepared: the temporary allocator is main-thread
	// only, so it is made with `mem`.
	ZString command_copy = command.zstr_copy(mem);
	defer mem::free(command_copy);
	if (mysql8::stmt_prepare(stmt, command_copy, (CULong)command.len) != 0)
	{
		self.set_last_stmt_error(stmt);
		mysql8::stmt_close(stmt);
		return sql::PREPARE_FAILED~;
	}

	MysqlParams? bound = bind_parameters(stmt, ...args);
	if (catch err = bound)
	{
		mysql8::stmt_close(stmt);
		return err~;
	}

	if (mysql8::stmt_execute(stmt) != 0)
	{
		self.set_last_stmt_error(stmt);
		free_parameters(bound.binds, bound.texts, bound.nulls);
		mysql8::stmt_close(stmt);
		return sql::COMMAND_FAILED~;
	}
	free_parameters(bound.binds, bound.texts, bound.nulls);

	return stmt;
}

fn sql::Result? MysqlConnection.query(&self, String command, args...) @dynamic
{
	MysqlStmt stmt = self.prepare_bind_and_execute(command, ...args)!;

	// Every way out below releases the command, except the successful one.
	MysqlRes metadata = null;
	bool keep = false;
	defer
	{
		if (!keep) release_statement(stmt, metadata, null);
	};

	MysqlResult* result = mem::new(MysqlResult);
	result.stmt = stmt;
	result.num_fields = mysql8::stmt_field_count(stmt);
	result.metadata = mysql8::stmt_result_metadata(stmt);
	metadata = result.metadata;
	result.connection = self;

	// Bind to empty buffers. This is required to tell MySQL that the columns
	// will be fetched one at a time, with `stmt_fetch_column`.
	MysqlBind[] empty_bind = mem::new_array(MysqlBind, (sz)result.num_fields);
	bool bound = mysql8::stmt_bind_result(stmt, empty_bind.ptr);
	mem::free(empty_bind.ptr);
	// Zero for success, again: a true here is the failure.
	if (bound)
	{
		self.set_last_stmt_error(stmt);
		mem::free(result);
		return sql::PARAM_BINDING_FAILED~;
	}

	// The whole result is brought to the client at once, as the other drivers
	// do theirs. The rows are then read from the client library, and not from
	// the server: a result that is still open holds nothing on the connection,
	// and the connection takes the next command while it is being read. A
	// command that returns no columns has no result to store.
	if (result.num_fields > 0 && mysql8::stmt_store_result(stmt) != 0)
	{
		self.set_last_stmt_error(stmt);
		mem::free(result);
		return sql::COMMAND_FAILED~;
	}

	keep = true;
	return result;
}

fn sz? MysqlConnection.exec(&self, String command, args...) @dynamic
{
	MysqlStmt stmt = self.prepare_bind_and_execute(command, ...args)!;
	defer release_statement(stmt, null, null);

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
fn String MysqlResult.column_name(&self, sz fieldnum) @dynamic
{
	if (self.metadata == null || fieldnum >= (sz)self.num_fields)
	{
		return "";
	}
	MysqlFieldHead* field = mysql8::fetch_field_direct(self.metadata, (CUInt)fieldnum);
	return field.name.str_view();
}

fn int MysqlResult.column_index(&self, String name) @dynamic
{
	for (sz i = 0; i < (sz)self.num_fields; i++)
	{
		if (self.column_name(i) == name)
		{
			return (int)i;
		}
	}
	return -1;
}

fn bool MysqlResult.next(&self) @dynamic
{
	// A result ends once: nothing is fetched again after that.
	if (self.ended) return false;

	// 0 means a row was fetched; so does MYSQL_DATA_TRUNCATED, which is what
	// the empty buffers of `query` make the library answer for every row.
	// MYSQL_NO_DATA means there are no more rows. Anything else is a failure,
	// which `next` answers like the end of the rows: `finished` tells it
	// apart.
	CInt outcome = mysql8::stmt_fetch(self.stmt);
	if (outcome == 0 || outcome == MYSQL_DATA_TRUNCATED) return true;

	self.ended = true;
	self.failed = (outcome != mysql8::MYSQL_NO_DATA);
	// The connection is told of the failure now, while its message is still
	// the one of this fetch. `finished` only answers the fault.
	if (self.failed) self.connection.set_last_error();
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
	The value is kept from one column to the next: its buffer is reused, and
	lives on the heap — not on the temporary allocator, which a thread other
	than the main one does not have.

	@param is_null : "Set when the column is NULL"
	@return? sql::ILLEGAL_COLUMN_ACCESS : "The result has no such column"
	@return? sql::UNKNOWN_ERROR : "libmysqlclient could not fetch the column"
*>
fn void? MysqlResult.fetch_text(&self, sz fieldnum, bool* is_null)
{
	if (fieldnum >= (sz)self.num_fields)
	{
		return sql::ILLEGAL_COLUMN_ACCESS~;
	}

	// The buffer is reused: it is cleared here, and grows after the first
	// long value.
	if (!self.value)
	{
		self.value.init(mem);
	}
	else
	{
		self.value.clear();
	}

	// One chunk of the column is read into this buffer on the stack: most
	// values fit in it, and no allocation is made for them at all.
	const sz CHUNK = 1024;
	char[CHUNK] buffer;

	CULong fetched = 0;
	*is_null = false;

	MysqlBind bind = {};
	bind.buffer_type = mysql8::FieldType.STRING;
	bind.buffer = (void*)&buffer;
	bind.buffer_length = (CULong)CHUNK;
	bind.length = &fetched;
	bind.is_null = is_null;

	// The length answers the size of the whole value on every call, and what
	// was copied is the chunk that starts at the offset.
	while (true)
	{
		if (mysql8::stmt_fetch_column(self.stmt, &bind, (CUInt)fieldnum, bind.offset) != 0)
		{
			return sql::UNKNOWN_ERROR~;
		}
		sz remaining = (sz)fetched - (sz)bind.offset;
		if (remaining == 0) break;
		sz copied = remaining < CHUNK ? remaining : CHUNK;
		self.value.append((String)buffer[0 : copied]);
		bind.offset += (CULong)copied;
		if ((sz)bind.offset >= (sz)fetched) break;
	}
}

fn void? MysqlResult.scan_field(&self, sz fieldnum, any dest) @dynamic
{
	bool is_null = false;
	self.fetch_text(fieldnum, &is_null)!;
	sql::convert_value(self.value.str_view(), is_null, dest)!;
}

// A view of the text fetched last, which lives until the next column is read.
fn String MysqlResult.column_text(&self, sz fieldnum) @dynamic
{
	// A column the result does not have, or that could not be fetched, has
	// nothing to view.
	bool is_null = false;
	if (catch err = self.fetch_text(fieldnum, &is_null)) return "";
	if (is_null) return "";
	return self.value.str_view();
}

fn bool MysqlResult.column_is_null(&self, sz fieldnum) @dynamic
{
	bool is_null = false;
	if (catch err = self.fetch_text(fieldnum, &is_null)) return false;
	return is_null;
}

// The rows are buffered in the client after `store_result`, but the text of
// each value only exists as it is fetched: the size of the answer is not
// known upfront, and whoever asks gets zeros.
fn sql::AnswerSize MysqlResult.answer_size(&self) @dynamic
{
	sql::AnswerSize none = { .rows = 0, .bytes = 0 };
	return none;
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
	MysqlParams none = {};
	release_statement(self.stmt, self.metadata, &none);
	self.value.free();
	mem::free(self);
}
