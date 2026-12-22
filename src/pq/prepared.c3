// Prepared statements of the PostgreSQL driver.
//
// The server parses and plans a command every time the command is sent. A
// command that is registered here is prepared once on every connection, under
// its name, and is then run by that name: the server binds the parameters and
// executes the plan it kept.
//
// The registry is filled once, at the start of the program. It is not
// synchronized: registering a statement while other threads run commands is a
// data race.
module sql_pq @feat(!NO_PQ);

import std::collections::fixedlist;
import pq;
import sql;

// How many statements the registry holds at most.
const MAX_PREPARED_STATEMENTS = 128;

// How many declared parameter types the registry holds at most, all of its
// statements together.
const MAX_PREPARED_PARAM_TYPES = 1024;

// The registry has no more room: neither for another statement, nor for the
// parameter types another one declares.
excuse PREPARED_REGISTRY_FULL;

// The name is that of a registered statement already, or the command is
// registered already under another name, or with other parameter types.
excuse PREPARED_ALREADY_REGISTERED;

// The name is empty, which names the statement that every command overwrites,
// or it has no zero byte at its end, as a string literal has.
excuse PREPARED_INVALID_NAME;

// A statement of the registry.
struct RegisteredStatement
{
	// Its position in the registry, which is the index of its mark on a
	// connection.
	usz index;

	// The name of the statement on the server: a zero-ended copy, since libpq
	// takes it as a C string. The registry lives as long as the program.
	ZString name;

	// The command, kept by reference. A command is found in the registry by
	// the pointer of its text.
	String command;

	// The declared types of the parameters, in the order of $1, $2, ... A
	// zero leaves the type to the server. Empty when none was declared.
	CUInt[] param_types;
}

FixedList{RegisteredStatement, MAX_PREPARED_STATEMENTS} registered;
FixedList{CUInt, MAX_PREPARED_PARAM_TYPES} param_type_pool;

<*
	Registers `command`, to be run as a prepared statement on every connection.

	The command is found again by the pointer of its text, and not by comparing
	the text: looking it up is one walk over the pointers of the registry,
	however long the commands are. Pass the very same string literal to
	`register_prepared` and to `query` and `exec`, or a constant that holds
	it. A command built at runtime, or a copy of the text at another address,
	is not found and runs as any command that is not registered.

	`name` and `command` are kept by reference, not copied: they have to live
	as long as the program. The name has to be unique among the statements of
	the registry, and is what the statement is called on the server.

	The first time a connection runs the command, it prepares it under `name`.
	Each connection does that for itself, since a prepared statement belongs to
	one connection. The connection then runs the statement by its name, with
	the parameters bound as text, exactly as they are for any other command.

	When the server refuses to prepare the command, the connection remembers
	the refusal and runs the command as if it was not registered, from then on.
	The refusal is forgotten when it says nothing about the command: the
	connection is gone, or the transaction is aborted and refuses everything
	until it is rolled back. A statement that the connection lost, by
	`DEALLOCATE` or `DISCARD ALL` or because the server evicted it, is prepared
	again when it is next run.

	`parameter_type_oids` declares the type of each parameter, in the order of
	$1, $2, ...: the Oids of the `pq` binding, such as `pq::Oid.INT4OID`. A
	zero leaves the type to the server, which infers it from where the
	parameter is used, as it does when nothing is declared. Declare the types
	when the numbering has gaps. A command that uses $1 and $3 but not $2
	cannot be prepared with inferred types, since the server cannot tell the
	type of $2. When types are declared, the statement has one parameter for
	each of them, and every run has to pass as many arguments, for the unused
	ones too.

	Example:

	```c3
	import sql;
	import sql_pq;
	import pq;

	const String INSERT_VISIT = `INSERT INTO visit (site, path) VALUES ($1, $2)`;
	const String VISITS_OF = `SELECT count(*) FROM visit WHERE site = $1 AND hour = $2`;

	fn void? start()
	{
		sql_pq::register_prepared("insert_visit", INSERT_VISIT)!;
		sql_pq::register_prepared("visits_of", VISITS_OF, { pq::Oid.TEXTOID, pq::Oid.INT4OID })!;

		sql::Connection conn = sql::open("postgres", "postgres://postgres@localhost/app")!;
		defer conn.close();

		// Prepared on this connection here, and run by name from now on.
		conn.exec(INSERT_VISIT, "example.com", "/")!;
	}
	```

	@param name : "What the statement is called on the server, unique in the registry"
	@param command : "The command: the same string literal that is passed to `query` and `exec`"
	@param parameter_type_oids : "The Oid of each parameter, in order; empty to let the server infer them"
	@return? PREPARED_INVALID_NAME : "`name` is empty"
	@return? PREPARED_ALREADY_REGISTERED : "`name` is taken, or `command` is registered with another name or other parameter types"
	@return? PREPARED_REGISTRY_FULL : "The registry has no more room for the statement or for its parameter types"
*>
fn void? register_prepared(String name, String command, int[] parameter_type_oids = {})
{
	if (name.len == 0) return PREPARED_INVALID_NAME~;

	int[] declared = parameter_type_oids;

	foreach (&statement : registered)
	{
		bool same_command = statement.command.ptr == command.ptr;
		if (same_command)
		{
			if (statement.name.str_view() == name && same_types(statement.param_types, declared))
			{
				return;
			}
			return PREPARED_ALREADY_REGISTERED~;
		}
		if (statement.name.str_view() == name)
		{
			return PREPARED_ALREADY_REGISTERED~;
		}
	}

	if (registered.is_full())
	{
		return PREPARED_REGISTRY_FULL~;
	}
	if (declared.len > MAX_PREPARED_PARAM_TYPES - (usz)param_type_pool.len())
	{
		return PREPARED_REGISTRY_FULL~;
	}

	CUInt[] types = {};
	if (declared.len > 0)
	{
		sz start = param_type_pool.len();
		foreach (oid : declared)
		{
			param_type_pool.push((CUInt)oid);
		}
		types = param_type_pool.entries[start : declared.len];
	}

	ZString name_copy = name.zstr_copy(mem);
	RegisteredStatement statement = {
		.index = (usz)registered.len(),
		.name = name_copy,
		.command = command,
		.param_types = types,
	};
	registered.push(statement);
}

// Whether both slices hold the same Oids.
fn bool same_types(CUInt[] stored, int[] declared)
{
	if (stored.len != declared.len) return false;
	foreach (idx, oid : stored)
	{
		if ((int)oid != declared[idx]) return false;
	}
	return true;
}

<*
	The registered statement whose text is at `text`, or null when there is
	none: the command at that address is not registered.
*>
fn RegisteredStatement*? find_registered(String command)
{
	foreach (&statement : registered)
	{
		if (statement.command.ptr == command.ptr)
		{
			return statement;
		}
	}
	return NOT_FOUND~;
}

// ---------------------------------------------------------------------------
// Running a registered statement on a connection
// ---------------------------------------------------------------------------

// What a connection did about a statement of the registry.
enum PreparedMark : char
{
	// The connection has not tried to prepare the statement yet.
	NOT_PREPARED,
	// The server prepared it on this connection, which runs it by its name.
	PREPARED,
	// The server refused to prepare it on this connection, which runs it like
	// any command that is not registered.
	REFUSED,
}

fn String? result_sqlstate(PGresult res)
{
	if (res == null)
	{
		return NOT_FOUND~;
	}
	ZString sqlstate = pq::result_error_field(res, pq::DiagFieldCode.SQLSTATE);
	if (sqlstate == null)
	{
		return NOT_FOUND~;
	}
	return sqlstate.str_view();
}

enum PostgresSqlState : char (String code) @local
{
	IN_FAILED_SQL_TRANSACTION { "25P02" },
	INVALID_SQL_STATEMENT_NAME { "26000" },
}

<*
	Prepares `statement` on this connection, unless that was done before.
	Answers whether the statement is prepared now.

	A refusal is kept until the connection goes away, unless it says nothing
	about the statement: the connection is gone, or the transaction is aborted,
	which refuses everything until it is rolled back. Keeping a refusal then
	would leave the statement unprepared for the rest of the connection.
*>
fn bool PostgresConnection.ensure_prepared(&self, PreparedMark* mark,
                                           RegisteredStatement* statement, String command)
{
	return self.ensure_prepared_in(mem, mark, statement, command);
}

fn bool PostgresConnection.ensure_prepared_in(&self, Allocator arena, PreparedMark* mark,
                                           RegisteredStatement* statement, String command)
{
	if (*mark != PreparedMark.NOT_PREPARED) return *mark == PreparedMark.PREPARED;

	ZString command_copy = command.zstr_copy(arena);
	defer sql_free_if_the_heap(arena, command_copy);
	PGresult res = pq::prepare(self.conn, statement.name, command_copy,
	                           (CInt)statement.param_types.len, statement.param_types.ptr);
	defer pq::clear(res);

	if (res != null && pq::result_status(res) == pq::ExecStatusType.COMMAND_OK)
	{
		*mark = PreparedMark.PREPARED;
		return true;
	}

	if (res != null && self.connected())
	{
		bool in_failed_tx = false;
		if (try sqlstate = result_sqlstate(res))
		{
			if (try state = PostgresSqlState::lookup_field(code, sqlstate))
			{
				switch (state)
				{
					case IN_FAILED_SQL_TRANSACTION:
						in_failed_tx = true;
					case INVALID_SQL_STATEMENT_NAME:
						break;
				}
			}
		}
		if (!in_failed_tx)
		{
			*mark = PreparedMark.REFUSED;
		}
	}
	return false;
}

<*
	Runs `statement`, a command of the registry, with `param_values` bound to
	its parameters.

	@return? sql::COMMAND_FAILED : "The server rejected the command, or the connection is gone"
*>
fn PGresult? PostgresConnection.run_prepared(&self, RegisteredStatement* statement, String command,
                                             ZString[] param_values)
{
	return self.run_prepared_in(mem, statement, command, param_values);
}

fn PGresult? PostgresConnection.run_prepared_in(&self, Allocator arena, RegisteredStatement* statement, String command,
                                             ZString[] param_values)
{
	PreparedMark* mark = &self.prepared_marks[statement.index];

	// Not prepared, or refused: the command runs like any other.
	if (!self.ensure_prepared_in(arena, mark, statement, command))
	{
		return self.run_params_in(arena, command, param_values);
	}

	PGresult res = pq::exec_prepared(self.conn, statement.name, (CInt)param_values.len,
		param_values.ptr, null, null, pq::ColumnFormatCode.TEXT.ordinal);

	if (try sqlstate = result_sqlstate(res))
	{
		if (try state = PostgresSqlState::lookup_field(code, sqlstate))
		{
			switch (state)
			{
				case INVALID_SQL_STATEMENT_NAME:
					pq::clear(res);
					*mark = PreparedMark.NOT_PREPARED;
					if (!self.ensure_prepared_in(arena, mark, statement, command))
					{
						return self.run_params_in(arena, command, param_values);
					}
					res = pq::exec_prepared(self.conn, statement.name, (CInt)param_values.len,
						param_values.ptr, null, null, pq::ColumnFormatCode.TEXT.ordinal);
				case IN_FAILED_SQL_TRANSACTION:
					break;
			}
		}
	}

	return self.checked_result(res);
}
