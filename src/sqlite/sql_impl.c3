// SQLite driver, on top of the `sqlite3` binding.
//
// The module is compiled unless the feature NO_SQLITE is set. That makes it
// possible to use sql_c3 on a machine without SQLite:
//     c3c build -D NO_SQLITE
module sql_sqlite @feat(!NO_SQLITE);

import std::collections::maybe;
import std::io;
import sqlite3;
import sql;

// Not declared by the `sqlite3` binding yet.
extern fn ZString sqlite3_column_name(SqliteStmt stmt, CInt col) @cname("sqlite3_column_name");
// Answers the result code of the last failed call, with its extension: which
// constraint was violated, for instance.
extern fn int sqlite3_extended_errcode(SqliteHandle db) @cname("sqlite3_extended_errcode");
// Not declared by the `sqlite3` binding. Closes the handle, or defers the
// close until every statement of it is finalized: see `SqliteConnection.close`.
extern fn int sqlite3_close_v2(SqliteHandle db) @cname("sqlite3_close_v2");

// The extensions of SQLITE_CONSTRAINT, which the binding does not declare. An
// extended result code is a primary one, with the reason in its upper bits.
constdef SqliteConstraint : inline int
{
	CHECK = (int)sqlite3::SqliteResult.CONSTRAINT | (1 << 8),
	COMMITHOOK = (int)sqlite3::SqliteResult.CONSTRAINT | (2 << 8),
	FOREIGNKEY = (int)sqlite3::SqliteResult.CONSTRAINT | (3 << 8),
	FUNCTION = (int)sqlite3::SqliteResult.CONSTRAINT | (4 << 8),
	NOTNULL = (int)sqlite3::SqliteResult.CONSTRAINT | (5 << 8),
	PRIMARYKEY = (int)sqlite3::SqliteResult.CONSTRAINT | (6 << 8),
	TRIGGER = (int)sqlite3::SqliteResult.CONSTRAINT | (7 << 8),
	UNIQUE = (int)sqlite3::SqliteResult.CONSTRAINT | (8 << 8),
	VTAB = (int)sqlite3::SqliteResult.CONSTRAINT | (9 << 8),
	ROWID = (int)sqlite3::SqliteResult.CONSTRAINT | (10 << 8),
	PINNED = (int)sqlite3::SqliteResult.CONSTRAINT | (11 << 8),
}

<*
	Answers the SQLSTATE of a SQLite result code, for `last_sqlstate`.

	SQLite has no SQLSTATE. The codes that have a clear equivalent keep it, so
	that a command refused for the same reason answers the same code here as on
	a server that has them: 23505 for a duplicate key, above all. The other
	codes answer an empty string, since a guess would be worse than nothing.
*>
fn String sqlite_sqlstate(SqliteHandle handle)
{
	int extended = sqlite3_extended_errcode(handle);
	switch (extended & 0xff)
	{
		case (int)sqlite3::SqliteResult.BUSY:
		case (int)sqlite3::SqliteResult.LOCKED:
			// lock_not_available
			return "55P03";
		case (int)sqlite3::SqliteResult.CONSTRAINT:
			switch (extended)
			{
				case (int)SqliteConstraint.UNIQUE:
				case (int)SqliteConstraint.PRIMARYKEY:
				case (int)SqliteConstraint.ROWID:
					return "23505"; // unique_violation
				case (int)SqliteConstraint.NOTNULL:
					return "23502"; // not_null_violation
				case (int)SqliteConstraint.FOREIGNKEY:
					return "23503"; // foreign_key_violation
				case (int)SqliteConstraint.CHECK:
					return "23514"; // check_violation
				default:
					return "23000"; // integrity_constraint_violation
			}
		case (int)sqlite3::SqliteResult.PERM:
		case (int)sqlite3::SqliteResult.AUTH:
			// insufficient_privilege
			return "42501";
		case (int)sqlite3::SqliteResult.READONLY:
			// read_only_sql_transaction
			return "25006";
		default:
			return "";
	}
}

// Destructor value that makes SQLite copy the bound text, instead of keeping
// the pointer. The text comes from temporary memory, so SQLite must not keep it.
fn void* sqlite_transient()
{
	return bitcast((iptr)-1, void*);
}

struct SqliteDriver (sql::Driver)
{
	int _x;
}

struct SqliteResult (sql::Result)
{
	SqliteStmt stmt;
	sz column_count;

	// Set by `next`: whether there is a row to read.
	bool on_row;

	// Set by `next` when the statement ended, because there are no more rows
	// or because it failed. From then on `next` answers false without stepping
	// again, and `finished` answers a fault when `failed` is set.
	bool ended;
	bool failed;

	// The connection of the statement, which `next` tells of a failure.
	SqliteConnection* connection;
	Allocator allocator;
}

struct SqliteConnection (sql::Connection)
{
	SqliteHandle conn;
	String _last_error;
	// Always a string literal or empty, so there is nothing to free.
	String _last_sqlstate;
	bool _tx_in_progress;
}

fn bool sqlite_allocator_is_heap(Allocator allocator)
{
	return allocator.ptr == mem.ptr;
}

fn void sqlite_free_if_heap(Allocator allocator, void* ptr)
{
	if (sqlite_allocator_is_heap(allocator))
	{
		alloc::free(allocator, ptr);
	}
}

fn void sqlite_free_dstring_if_heap(DString* text, Allocator allocator)
{
	if (sqlite_allocator_is_heap(allocator))
	{
		text.free();
	}
}

// ---------------------------------------------------------------------------
// Driver
// ---------------------------------------------------------------------------

fn void SqliteDriver.free(&self) @dynamic
{
	mem::free(self);
}

fn void register_sqlite() @init @private
{
	sql::register_driver("sqlite", mem::new(SqliteDriver));
}

fn sql::Connection? SqliteDriver.open(&self, String connection_string) @dynamic
{
	(void)self;
	SqliteHandle handle;
	ZString connect_text = connection_string.zstr_copy(mem);
	defer mem::free(connect_text);
	if (sqlite3::open(connect_text, &handle) != sqlite3::SqliteResult.OK)
	{
		// SQLite hands out a handle even when it could not open the database.
		// Close it, or it would leak.
		sqlite3::close(handle);
		return sql::CONNECTION_FAILURE~;
	}

	SqliteConnection* conn = mem::new(SqliteConnection);
	conn.conn = handle;
	return conn;
}

// ---------------------------------------------------------------------------
// Connection
// ---------------------------------------------------------------------------

fn void? SqliteConnection.ping(&self) @dynamic
{
	(void)self;
	// SQLite runs in the process, without a server to reach. An open handle
	// is a working connection, so there is nothing to check.
	return;
}

fn void SqliteConnection.close(&self) @dynamic
{
	// sqlite3_close fails with SQLITE_BUSY while a statement of the connection
	// is still open, and leaves the handle open: a result that outlived this
	// connection could never be closed through it, and the handle would leak.
	// sqlite3_close_v2 defers the real close until every statement is
	// finalized, so closing the connection first, and the result after, is
	// safe: the result's finalize is what closes the connection for real.
	sqlite3_close_v2(self.conn);
	self._last_error.free(mem);
	mem::free(self);
}

fn String SqliteConnection.last_error(&self) @dynamic
{
	return self._last_error;
}

// SQLite has no SQLSTATE of its own: the ones its result codes map to are
// in `sqlite_sqlstate`.
fn String SqliteConnection.last_sqlstate(&self) @dynamic
{
	return self._last_sqlstate;
}

fn bool SqliteConnection.is_dead(&self) @dynamic
{
	// SQLite runs in the process, without a server that could go away, so an
	// open handle is a working connection.
	return self == null;
}

// Keeps the message and the result code of the last failed command. SQLite
// owns the message and reuses it, so it is copied.
fn void SqliteConnection.set_last_error(&self)
{
	mem::free(self._last_error.ptr);
	self._last_error = sqlite3::errmsg(self.conn).str_view().copy(mem);
	self._last_sqlstate = sqlite_sqlstate(self.conn);
}

fn void? SqliteConnection.bind_parameters(&self, SqliteStmt stmt, args...)
{
	return self.bind_parameters_in(mem, stmt, ...args);
}

fn void? SqliteConnection.bind_parameters_in(&self, Allocator arena, SqliteStmt stmt, args...)
{
	foreach (idx, val : args)
	{
		sqlite3::SqliteResult ret;
		any value = sql::param_value(val);
		if (sql::param_is_null(value))
		{
			ret = sqlite3::bind_null(stmt, (CInt)idx + 1);
		}
		else
		{
			DString text;
			text.init(arena);
			defer sqlite_free_dstring_if_heap(&text, arena);
			if (catch text.appendf("%s", value)) return sql::PARAM_BINDING_FAILED~;
			// The text reaches SQLite ended by a NUL: a zero byte inside it
			// would cut it short, without anyone noticing.
			if (text.str_view().contains_char('\0'))
			{
				self.set_last_error();
				return sql::PARAM_BINDING_FAILED~;
			}
			// -1: the text ends at its NUL. Every parameter is sent as text.
			ret = sqlite3::bind_text(stmt, (CInt)idx + 1, text.zstr_view(), -1, sqlite_transient());
		}

		if (ret != sqlite3::SqliteResult.OK)
		{
			self.set_last_error();
			return sql::COMMAND_FAILED~;
		}
	}
}

// Compiles `command`, leaving the prepared statement in `stmt`.
//
// @return? COMMAND_FAILED : "SQLite could not compile the command"
fn SqliteStmt? SqliteConnection.prepare(&self, String command)
{
	return self.prepare_in(mem, command);
}

fn SqliteStmt? SqliteConnection.prepare_in(&self, Allocator arena, String command)
{
	ZString command_copy = command.zstr_copy(arena);
	defer sqlite_free_if_heap(arena, command_copy);
	SqliteStmt stmt;
	if (sqlite3::prepare_v2(self.conn, command_copy, -1, &stmt, null) != sqlite3::SqliteResult.OK)
	{
		self.set_last_error();
		return sql::COMMAND_FAILED~;
	}
	return stmt;
}

fn sql::Result? SqliteConnection.query(&self, String command, args...) @dynamic
{
	return self.query_in(mem, command, ...args);
}

// Keeps a message of the driver itself, for a command it refused that SQLite
// would have taken. The message is copied, since closing the connection frees
// it. The SQLSTATE is the one PostgreSQL answers for the same refusal.
fn void SqliteConnection.set_driver_error(&self, String message)
{
	mem::free(self._last_error.ptr);
	self._last_error = message.copy(mem);
	self._last_sqlstate = "42601"; // syntax_error
}

<*
	Compiles `command`, which has parameters and so has to be a single
	statement, leaving it in `stmt`.

	SQLite compiles the first statement of a text and ignores the rest, which
	would not run without anyone noticing. Here the rest is compiled too: that
	tells a blank, a comment or a semicolon from a second statement. A command
	with a second statement is refused, and as nothing was run yet, nothing ran.

	@param command : "The text of one statement"
	@return "The compiled statement"
	@return? sql::COMMAND_FAILED : "SQLite could not compile the command, the command is empty, or a second statement follows the first"
*>
fn SqliteStmt? SqliteConnection.prepare_single(&self, String command)
{
	return self.prepare_single_in(mem, command);
}

fn SqliteStmt? SqliteConnection.prepare_single_in(&self, Allocator arena, String command)
{
	ZString command_copy = command.zstr_copy(arena);
	defer sqlite_free_if_heap(arena, command_copy);
	SqliteStmt stmt;
	ZString tail;
	if (sqlite3::prepare_v2(self.conn, command_copy, -1, &stmt, &tail) != sqlite3::SqliteResult.OK)
	{
		self.set_last_error();
		return sql::COMMAND_FAILED~;
	}

	if (stmt == null)
	{
		self.set_driver_error("A command with parameters is empty: there is no statement to bind them to");
		return sql::COMMAND_FAILED~;
	}

	SqliteStmt next = null;
	sqlite3::SqliteResult status = sqlite3::prepare_v2(self.conn, tail, -1, &next, null);
	if (next != null)
	{
		sqlite3::finalize(next);
	}
	if (status != sqlite3::SqliteResult.OK || next != null)
	{
		sqlite3::finalize(stmt);
		self.set_driver_error("A command with parameters must be a single statement: SQLite would run the first one only, so none was run");
		return sql::COMMAND_FAILED~;
	}
	return stmt;
}

fn sql::Result? SqliteConnection.query_in(&self, Allocator arena, String command, args...) @dynamic
{
	SqliteStmt? prepared = self.prepare_in(arena, command);
	if (catch err = prepared)
	{
		return err~;
	}
	SqliteStmt stmt = prepared;

	if (catch err = self.bind_parameters_in(arena, stmt, ...args))
	{
		sqlite3::finalize(stmt);
		return err~;
	}

	SqliteResult* res = alloc::new(arena, SqliteResult);
	res.allocator = arena;
	res.stmt = stmt;
	res.column_count = (sz)sqlite3::column_count(stmt);
	res.connection = self;

	return res;
}

fn sz? SqliteConnection.exec(&self, String command, args...) @dynamic
{
	return self.exec_in(mem, command, ...args);
}

fn sz? SqliteConnection.exec_in(&self, Allocator arena, String command, args...) @dynamic
{
	// Without parameters the command goes through sqlite3_exec, which runs a
	// script of several statements.
	if (args.len == 0)
	{
		bool returned_rows = false;
		ZString command_copy = command.zstr_copy(arena);
		defer sqlite_free_if_heap(arena, command_copy);
		if (sqlite3::exec(self.conn, command_copy, &note_rows, &returned_rows, null) != sqlite3::SqliteResult.OK)
		{
			self.set_last_error();
			return sql::COMMAND_FAILED~;
		}
		// A command that returns rows affects none: `query` is for those.
		if (returned_rows) return 0;
		return (sz)sqlite3::changes64(self.conn);
	}

	// With parameters the command is one statement: several would not all run.
	SqliteStmt? prepared = self.prepare_single_in(arena, command);
	if (catch err = prepared)
	{
		return err~;
	}
	SqliteStmt stmt = prepared;
	defer sqlite3::finalize(stmt);

	if (catch err = self.bind_parameters_in(arena, stmt, ...args))
	{
		return err~;
	}
	sqlite3::SqliteResult status = sqlite3::step(stmt);
	// A command that returns rows affects none: `query` is for those.
	if (status == sqlite3::SqliteResult.ROW) return 0;
	if (status != sqlite3::SqliteResult.DONE)
	{
		self.set_last_error();
		return sql::COMMAND_FAILED~;
	}

	return (sz)sqlite3::changes64(self.conn);
}

// Callback of sqlite3_exec that only notes that the command returned a row.
fn sqlite3::SqliteResult note_rows(void* context, CInt num_columns, ZString* result, ZString* col_names)
{
	(void)num_columns;
	(void)result;
	(void)col_names;
	*(bool*)context = true;
	return sqlite3::SqliteResult.OK;
}

fn void? SqliteConnection.run_tx_statement(&self, ZString statement)
{
	if (sqlite3::exec(self.conn, statement, null, null, null) != sqlite3::SqliteResult.OK)
	{
		self.set_last_error();
		return sql::COMMAND_FAILED~;
	}
}

fn void? SqliteConnection.tx_begin(&self) @dynamic
{
	if (self._tx_in_progress)
	{
		return sql::TX_ALREADY_IN_PROGRESS~;
	}

	SqliteConnection.run_tx_statement(self, "BEGIN")!;
	self._tx_in_progress = true;
}

fn void? SqliteConnection.tx_commit(&self) @dynamic
{
	// The transaction is over when this returns, whatever the server answered.
	defer self._tx_in_progress = false;
	SqliteConnection.run_tx_statement(self, "COMMIT")!;
}

fn void? SqliteConnection.tx_rollback(&self) @dynamic
{
	SqliteConnection.run_tx_statement(self, "ROLLBACK")!;
	self._tx_in_progress = false;
}

fn bool SqliteConnection.tx_in_progress(&self) @dynamic
{
	return self._tx_in_progress;
}

// ---------------------------------------------------------------------------
// Result
// ---------------------------------------------------------------------------

fn sz SqliteResult.num_columns(&self) @dynamic
{
	return self.column_count;
}

// The name points into the statement: read it before `close`.
fn String? SqliteResult.column_name(&self, sz fieldnum) @dynamic
{
	if (fieldnum < 0 || fieldnum >= self.column_count)
	{
		return sql::ILLEGAL_COLUMN_ACCESS~;
	}
	return sqlite3_column_name(self.stmt, (CInt)fieldnum).str_view();
}

fn sz? SqliteResult.column_index(&self, String name) @dynamic
{
	for (sz i = 0; i < self.column_count; i++)
	{
		if (sqlite3_column_name(self.stmt, (CInt)i).str_view() == name)
		{
			return i;
		}
	}
	return NOT_FOUND~;
}

fn bool SqliteResult.next(&self) @dynamic
{
	// A result ends once. Stepped again after that, SQLite would run the
	// statement from its start and answer its rows a second time.
	if (self.ended) return false;

	// ROW means there is a row to read. DONE means there are no more.
	sqlite3::SqliteResult outcome = sqlite3::step(self.stmt);
	self.on_row = (outcome == sqlite3::SqliteResult.ROW);
	if (!self.on_row)
	{
		self.ended = true;
		self.failed = (outcome != sqlite3::SqliteResult.DONE);
		// The connection is told of the failure now, while its message is
		// still the one of this step: the next command on the connection
		// replaces it. `finished` only answers the fault.
		if (self.failed) self.connection.set_last_error();
	}
	return self.on_row;
}

<*
	Answers whether the result ended by failing, for the loop over `next`.

	The connection was told of the failure by the `next` that met it, so
	`last_error` and `last_sqlstate` describe it here.

	@return? sql::COMMAND_FAILED : "The statement failed while producing its rows: the rows read are a truncated result"
*>
fn void? SqliteResult.finished(&self) @dynamic
{
	if (self.failed) return sql::COMMAND_FAILED~;
	return;
}

fn void? SqliteResult.scan_field(&self, sz fieldnum, any dest) @dynamic
{
	// Before the first row, past the last one, or on a column the result does
	// not have: the column functions would answer nothing.
	if (!self.on_row || fieldnum < 0 || fieldnum >= self.column_count)
	{
		return sql::ILLEGAL_COLUMN_ACCESS~;
	}

	bool is_null = sqlite3::column_type(self.stmt, (CInt)fieldnum) == sqlite3::SqliteColumnType.NULL;
	String raw = "";
	if (!is_null)
	{
		// The text is taken with the length SQLite gives: a view would stop at
		// the first zero byte, and the rest of the text would be lost.
		ZString text = sqlite3::column_text(self.stmt, (CInt)fieldnum);
		sz len = (sz)sqlite3::column_bytes(self.stmt, (CInt)fieldnum);
		raw = (String)((char*)text)[0 : len];
	}
	sql::convert_value(raw, is_null, dest)!;
}

fn void? SqliteResult.scan(&self, dests...) @dynamic
{
	foreach (idx, dest : dests)
	{
		self.scan_field((sz)idx, dest)!;
	}
}

// True when the result is on a row that has the column `fieldnum`: what
// `column_text` and `column_is_null` ask before they read, as `scan_field` does.
fn bool SqliteResult.has_field(&self, sz fieldnum)
{
	return self.on_row && fieldnum >= 0 && fieldnum < self.column_count;
}

// A view into the text SQLite keeps for the statement, until the next step.
fn Maybe{String}? SqliteResult.column_text(&self, sz fieldnum) @dynamic
{
	if (!self.has_field(fieldnum))
	{
		return sql::ILLEGAL_COLUMN_ACCESS~;
	}
	if (sqlite3::column_type(self.stmt, (CInt)fieldnum) == sqlite3::SqliteColumnType.NULL)
	{
		return maybe::EMPTY{String};
	}

	ZString text = sqlite3::column_text(self.stmt, (CInt)fieldnum);
	sz len = (sz)sqlite3::column_bytes(self.stmt, (CInt)fieldnum);
	return maybe::value{String}((String)((char*)text)[0 : len]);
}

fn bool? SqliteResult.column_is_null(&self, sz fieldnum) @dynamic
{
	if (!self.has_field(fieldnum))
	{
		return sql::ILLEGAL_COLUMN_ACCESS~;
	}
	return sqlite3::column_type(self.stmt, (CInt)fieldnum) == sqlite3::SqliteColumnType.NULL;
}

fn sql::AnswerSize? SqliteResult.answer_size(&self) @dynamic
{
	(void)self;
	return sql::NOT_IMPLEMENTED~;
}

fn void SqliteResult.close(&self) @dynamic
{
	sqlite3::finalize(self.stmt);
	sqlite_free_if_heap(self.allocator, self);
}
