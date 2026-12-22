module sql;

import std::collections::maybe;

<*
	The Driver interface defines the methods that a SQL driver must implement
	for managing connections. These are managed by the `sql` module and should
	not be used directly.
*>
interface Driver
{
	fn Connection? open(String connection_string);
	fn void free();
}

<*
	The Connection interface defines the methods that a SQL connection must
	implement for executing queries.

	Arguments bound with `query` / `exec` are passed as parameters to the
	database; they are never interpolated into the command text.
*>
interface Connection
{
	// Closes the connection. Close a result of the connection before the
	// connection when you can; a result that outlives it is still closed
	// safely: PostgreSQL buffers its results in the client, and SQLite defers
	// the close of the handle until every statement is finalized. The MySQL
	// client library has no deferred close: with MySQL, always close the
	// result first.
	fn void         close();
	fn void?        ping();
	fn Result?      query(String command, args...);
	fn Result?      query_in(Allocator arena, String command, args...);
	// Runs a command and answers how many rows it wrote. PostgreSQL answers
	// the count of the command tag: INSERT, UPDATE, DELETE and MERGE count
	// their rows with or without RETURNING, and every other command answers
	// zero, a read above all. SQLite answers zero for any command that
	// returns rows, a write with RETURNING among them: read rows with
	// `query`.
	fn sz?         exec(String command, args...);
	fn sz?         exec_in(Allocator arena, String command, args...);

	// The error message of the last failed command on this connection.
	fn String       last_error();

	// The SQLSTATE of the last failed command on this connection: five
	// characters, such as 23505 for a duplicate key. It is empty when there
	// was no failed command, or when the driver has no such code. Like
	// `last_error`, it stays until another command fails.
	fn String       last_sqlstate();

	// True when the connection is known to be broken, without a round trip.
	// False only means that nothing has shown it broken so far: a connection
	// whose socket died is found out by its next command failing.
	fn bool         is_dead();

	// Optionally, start, commit or rollback transactions
	// @return? TX_ALREADY_IN_PROGRESS : "A transaction is open already"
	fn void?        tx_begin();
	// Commits the transaction. When a statement has failed in it, the server
	// rolls it back instead of committing it, and nothing is written.
	// @return? TX_ROLLED_BACK : "Nothing was written: the transaction was rolled back instead of being committed"
	// @return? COMMAND_FAILED : "The server rejected the commit"
	fn void?        tx_commit();
	// Ends the transaction, whatever the server answers.
	// @return? COMMAND_FAILED : "The server rejected the rollback"
	fn void?        tx_rollback();
	// Whether a transaction is open on the connection.
	fn bool         tx_in_progress();
}

<*
	The Result interface defines the methods that a SQL result must implement
	for iterating over rows.

	A result owns native resources until `close` is called.
*>
interface Result
{
	fn sz          num_columns();

	// Name of a column, by its zero-based position.
	fn String?      column_name(sz fieldnum);

	// Zero-based position of the first column with this name, or NOT_FOUND~
	// if the result has no such column. Used by `@scan_struct` to match
	// struct fields to columns by name.
	fn sz?          column_index(String name);

	// Moves to the next row, the first one included, and answers whether
	// there is a row to read. It answers false when there are no more rows,
	// and just the same when the driver failed: `finished`, after the loop,
	// tells which.
	fn bool         next();
	fn void?        scan(dests...);
	fn void?        scan_field(sz fieldnum, any dest);

	// The text of a column of the current row, as a view into the memory of
	// the result: it is not a copy. The view is valid until the next `next`,
	// and until `close`: copy it to keep it. Empty `Maybe` when the column is
	// NULL; `ILLEGAL_COLUMN_ACCESS~` when the result has no such column or
	// there is no current row.
	fn Maybe{String}? column_text(sz fieldnum);

	// Whether the column of the current row is NULL. `ILLEGAL_COLUMN_ACCESS~`
	// when the result has no such column or there is no current row.
	fn bool?          column_is_null(sz fieldnum);

	// The size of the answer, when the driver knows it before any row is
	// read: `rows` is how many rows the answer holds, `bytes` the sum of
	// the text of every column of every row. `NOT_IMPLEMENTED~` when the
	// driver cannot tell — a result that is not whole in the client yet
	// cannot be sized. `collect_rows` makes one block of it; otherwise its
	// arena grows a page at a time.
	fn AnswerSize?  answer_size();

	// Closes the result and releases what it holds. Close it before its
	// connection when you can; a result that outlives its connection is
	// still closed safely, except with MySQL: the MySQL client library has
	// no deferred close, so with MySQL always close the result first.
	fn void         close();

	// Call it after the loop over `next()`: it answers a fault when the
	// result ended because the driver failed (BUSY, IOERR, CORRUPT,
	// INTERRUPT…), with `Connection.last_error()` describing it, and nothing
	// when it ended because there are no more rows. Call it once, before
	// `close`; calling it before the end answers nothing.
	// @return? COMMAND_FAILED : "The rows read are only a part of the result: the driver failed while producing the rest"
	fn void?        finished();
}

// The size of an answer, for making one block for it — see
// `Result.answer_size`. Zero rows and zero bytes say "not known upfront".
struct AnswerSize
{
	sz rows;
	sz bytes;
}

<*
	A user-defined type can be scanned from a column by implementing this
	interface with a `@dynamic` method. `decode` is not called for SQL NULL.

	`raw_value` is the text of the column, zero-ended. It lives only for the
	call: it is released right after `decode` returns. A decoder that keeps
	the text, or a part of it, makes its own copy — the driver will not keep
	it alive. A text that is not a value of the type is refused with
	PARSE_ERROR, as the built-in types do.
*>
interface Scannable
{
	fn void?        decode(String raw_value);
}

<*
	Common faults.

	PARSE_ERROR is answered when the text of a column is not a value of the
	type it is scanned into.
*>
excuse CONNECTION_FAILURE, NOT_IMPLEMENTED, COMMAND_FAILED, PARAM_BINDING_FAILED,
	UNSUPPORTED_SCAN_TYPE, UNSUPPORTED_BIND_TYPE, ILLEGAL_COLUMN_ACCESS, PREPARE_FAILED,
	UNKNOWN_ERROR, TX_ALREADY_IN_PROGRESS, UNKNOWN_DRIVER, POOL_EXHAUSTED, TYPE_MISMATCH,
	PARSE_ERROR,
	// A transaction was not committed: a statement had failed in it, which
	// aborted it, so the server rolled it back on `tx_commit` instead.
	TX_ROLLED_BACK;
