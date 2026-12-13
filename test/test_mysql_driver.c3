// Tests of the MySQL driver, against a live server.
//
// Set SQL_C3_TEST_MYSQL to use another database than the default one. The
// tests create and drop tables named sql_c3_test_* there, and one test creates
// and drops an account: it needs an account that is allowed to do that.
module mysqldrvtest @feat(MYSQL);

import std::io;
import std::thread;
import sql;
import testconfig;

fn String connection_string()
{
	return testconfig::connection_string("SQL_C3_TEST_MYSQL", "mysql://root@localhost:3306/test");
}

// The default stack of a thread is small, and the client library is not the
// only thing that runs on it.
const ThreadSettings THREAD_SETTINGS = { .stack_size = 4 * 1024 * 1024 };

// A text of `length` characters without a zero byte, changing at every
// character: a byte of it that is repeated or left out shows at once.
fn String changing_text(sz length)
{
	char[] buffer = mem::new_array(char, length);
	for (sz i = 0; i < length; i++)
	{
		buffer[i] = (char)('!' + (i * 7) % 90);
	}
	return (String)buffer[..];
}

// The lengths around the 1024 bytes of the chunk in which the driver reads a
// column: both sides of the limit, a second chunk of one byte, and a last
// chunk that is shorter than the first.
const sz[] COLUMN_LENGTHS = { 1, 100, 1023, 1024, 1025, 1500, 2047, 2048, 2049, 4096, 5000, 10000 };

// An open connection, and a fresh table with an integer and a text column.
fn sql::Connection open_with_table()
{
	sql::Connection? made = sql::open("mysql", connection_string());
	if (catch err = made)
	{
		unreachable("The connection should have opened: %s", err);
	}
	sql::Connection conn = made;
	if (catch err = conn.exec(`DROP TABLE IF EXISTS sql_c3_test_driver`))
	{
		unreachable("The DROP TABLE should have worked: %s", err);
	}
	if (catch err = conn.exec(`CREATE TABLE sql_c3_test_driver (id INT PRIMARY KEY, note VARCHAR(100))`))
	{
		unreachable("The CREATE TABLE should have worked: %s", err);
	}
	return conn;
}

// How many rows the table has.
fn long count_rows(sql::Connection conn)
{
	Result? made = conn.query(`SELECT count(*) FROM sql_c3_test_driver`);
	if (catch err = made)
	{
		unreachable("Counting the rows should have worked: %s", err);
	}
	Result res = made;
	defer res.close();
	assert(res.next(), "The count should have a row");
	long count;
	if (catch err = res.scan(count))
	{
		unreachable("The count should have been read: %s", err);
	}
	return count;
}

// ---------------------------------------------------------------------------
// Opening, and the connection string
// ---------------------------------------------------------------------------

fn void test_open_and_select_one() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection? made = sql::open("mysql", connection_string());
		if (catch err = made)
		{
			assert(false, "The connection should have opened: %s", err);
		}
		sql::Connection conn = made;
		defer conn.close();

		if (catch err = conn.ping())
		{
			assert(false, "The ping should have worked: %s", err);
		}

		Result? found = conn.query(`SELECT 1`);
		if (catch err = found)
		{
			assert(false, "SELECT 1 should have run: %s", err);
		}
		Result res = found;
		defer res.close();
		assert(res.num_columns() == 1, "SELECT 1 should have one column, it has %d", res.num_columns());
		assert(res.next(), "SELECT 1 should have a row");
		long one;
		if (catch err = res.scan(one))
		{
			assert(false, "The row should have been read: %s", err);
		}
		assert(one == 1, "The row should be 1, it is %d", one);
		assert(!res.next(), "SELECT 1 should have one row only");
	};
}

fn void test_malformed_connection_strings_are_refused() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		// Every one of these is refused before anything is sent. The driver used
		// to leave the port to the URL parser of the standard library, which
		// stops the program on one that is not a number.
		String[] refused = {
			"mysql://root@127.0.0.1:abc/test", // the port is not a number
			"mysql://root@127.0.0.1:70000/test", // the port is not one of TCP
			"mysql://root@127.0.0.1:0/test", // nor is zero
			"mysql://root:p%zz@127.0.0.1:3307/test", // an escape that is not hexadecimal
			"mysql://root:p%@127.0.0.1:3307/test", // an escape that is cut short
			"mysql://root:p%00@127.0.0.1:3307/test", // an escape for a zero byte
			"mysql://root@127.0.0.1:3307/te%00st",
			"mysql://root@127.0.0.1:3307/te\0st", // a zero byte in the text
			"root@127.0.0.1:3307/test", // no scheme
			"mysql:root@127.0.0.1:3307/test", // a scheme without an authority
			"mysql://root@[127.0.0.1:3307/test", // a bracket that is not closed
			"mysql://root@[::1]junk:3307/test", // text between the bracket and the port
			"",
			"   ",
		};
		foreach (bad : refused)
		{
			if (catch err = sql::open("mysql", bad))
			{
				assert(err == sql::CONNECTION_FAILURE, "Expected CONNECTION_FAILURE for '%s', got %s", bad, err);
			}
			else
			{
				assert(false, "The connection string '%s' should have been refused", bad);
			}
		}
	};
}

// `text` with its first character written as a percent escape, as in a URL:
// root is written r%6Fot.
fn String escaped_first(String text)
{
	const char[] DIGITS = "0123456789ABCDEF";
	if (text.len == 0) return text;
	char[] escape = mem::new_array(char, 3);
	escape[0] = '%';
	escape[1] = DIGITS[(text[0] >> 4) & 0xf];
	escape[2] = DIGITS[text[0] & 0xf];
	String out = ((String)escape[..]).tconcat(text[1..]);
	mem::free(escape.ptr);
	return out;
}

// The connection string of the environment, taken apart, to write other
// strings to the same server: mysql://user[:password]@host:port/database
struct ConnectionParts
{
	// The scheme, with its :// and anything that precedes it.
	String head;
	// The user, the password and the host, as written before the path.
	String authority;
	// The user alone.
	String user;
	// The host and the port, empty when the string has no @.
	String hostport;
	// The database, empty when the string has none.
	String database;
}

fn ConnectionParts connection_parts()
{
	// A range in C3 keeps its last character, so what ends before one is
	// written with a length.
	ConnectionParts parts = {};
	String base = connection_string();
	sz rest_start = (base.index_of("://") ?? 0) + 3;
	String rest = base[rest_start ..];
	sz authority_end = rest.index_of_chars("/?#") ?? rest.len;
	String tail = rest[authority_end ..];

	parts.head = base[0:rest_start];
	parts.authority = rest[0:authority_end];
	sz user_end = parts.authority.index_of_char(':') ?? parts.authority.index_of_char('@')
		?? parts.authority.len;
	parts.user = parts.authority[0:user_end];
	sz at = parts.authority.index_of_char('@') ?? (sz)-1;
	if (at >= 0)
	{
		parts.hostport = parts.authority[at + 1 ..];
	}
	sz slash = tail.index_of_char('/') ?? (sz)-1;
	if (slash >= 0)
	{
		sz database_end = tail.index_of_chars("?#") ?? tail.len;
		parts.database = tail[slash + 1 : database_end - slash - 1];
	}
	return parts;
}

<*
	The connection string of the environment with the first character of its
	user, of its host and of its database written as a percent escape. It names
	the same database as the original: mysql://root@127.0.0.1:3307/test becomes
	mysql://r%6Fot@%3127.0.0.1:3307/t%65st
*>
fn String percent_encoded_connection_string()
{
	ConnectionParts parts = connection_parts();

	// The scheme, the user escaped, and the password as written.
	String out = parts.head.tconcat(escaped_first(parts.user)).tconcat(parts.authority[parts.user.len ..]);
	// The host, escaped, after the @ that ends the user and the password.
	sz at = out.index_of_char('@') ?? (sz)-1;
	if (at >= 0)
	{
		out = out[0:at + 1].tconcat(escaped_first(out[at + 1 ..]));
	}
	// The database, escaped.
	if (parts.database.len > 0)
	{
		out = out.tconcat("/").tconcat(escaped_first(parts.database));
	}
	return out;
}

fn void test_percent_encoded_connection_string_connects() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		ConnectionParts parts = connection_parts();

		// The same database, written with escapes in the user, the host and
		// the database.
		sql::Connection? made = sql::open("mysql", percent_encoded_connection_string());
		if (catch err = made)
		{
			assert(false, "The connection with the escaped string should have opened: %s", err);
		}
		sql::Connection conn = made;
		defer conn.close();
		if (catch err = conn.ping())
		{
			assert(false, "The ping should have worked: %s", err);
		}

		// A database that is not the same one, written with an escape.
		String other = parts.head.tconcat(parts.authority).tconcat("/no_such_database_sql_c3_%31");
		if (catch err = sql::open("mysql", other))
		{
			assert(err == sql::CONNECTION_FAILURE, "Expected CONNECTION_FAILURE, got %s", err);
		}
		else
		{
			assert(false, "A database that does not exist should not have been opened");
		}
	};
}

// The driver reads the connection string apart itself. A password with the
// characters that separate its parts, @ and :, has to be escaped in it.
fn void test_password_with_url_characters() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		// To connect to the same server as the environment, without a database.
		ConnectionParts parts = connection_parts();
		String hostport = parts.hostport;

		sql::Connection? opened = sql::open("mysql", connection_string());
		if (catch err = opened)
		{
			assert(false, "The root connection should have opened: %s", err);
		}
		sql::Connection root = opened;
		defer root.close();

		// The account may not be allowed to create one: then there is nothing to
		// test here.
		if (catch root.exec(`DROP USER IF EXISTS 'sql_c3_test_password'@'%'`)) return;
		if (catch root.exec(`CREATE USER 'sql_c3_test_password'@'%' IDENTIFIED BY 'p@ss:w0rd'`)) return;
		defer (void)root.exec(`DROP USER 'sql_c3_test_password'@'%'`);

		// The password has an @ and a : in it: both are escaped.
		String escaped = "mysql://sql_c3_test_password:p%40ss%3Aw0rd@".tconcat(hostport);
		sql::Connection? made = sql::open("mysql", escaped);
		if (catch err = made)
		{
			assert(false, "The connection with the escaped password should have opened: %s", err);
		}
		sql::Connection conn = made;
		defer conn.close();
		Result? found = conn.query(`SELECT USER()`);
		if (catch err = found)
		{
			assert(false, "USER() should have run: %s", err);
		}
		Result res = found;
		defer res.close();
		assert(res.next(), "USER() should have a row");
		String user;
		if (catch err = res.scan(user))
		{
			assert(false, "The user should have been read: %s", err);
		}
		defer mem::free(user.ptr);
		assert(user.starts_with("sql_c3_test_password@"), "Expected to be sql_c3_test_password, am '%s'", user);

		// A password that is not the same one, escaped or not.
		String wrong = "mysql://sql_c3_test_password:p%40ss_w0rd@".tconcat(hostport);
		if (catch err = sql::open("mysql", wrong))
		{
			assert(err == sql::CONNECTION_FAILURE, "Expected CONNECTION_FAILURE, got %s", err);
		}
		else
		{
			assert(false, "Another password should not have been taken");
		}
	};
}

// ---------------------------------------------------------------------------
// Parameters
// ---------------------------------------------------------------------------

fn void test_parameter_with_quotes_round_trips() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = open_with_table();
		defer conn.close();
		if (catch err = conn.exec(`INSERT INTO sql_c3_test_driver VALUES (1, 'kept')`))
		{
			assert(false, "The INSERT should have worked: %s", err);
		}

		// Quotes, a semicolon and a comment, as a parameter: it reaches the
		// server whole, as data, and the table stays as it was.
		String[] texts = {
			"it's a \"quoted\" text",
			`x'; DROP TABLE sql_c3_test_driver; --`,
			`x"; UPDATE sql_c3_test_driver SET note = 'changed'; --`,
			"back\\slash \\n and %s and ?",
			"a long text with quotes ' and \" all over the place, more than one buffer of the client library",
			"",
			"; --",
		};
		foreach (text : texts)
		{
			Result? made = conn.query(`SELECT ? AS value`, text);
			if (catch err = made)
			{
				assert(false, "The query with the parameter should have run: %s", err);
			}
			Result res = made;
			defer res.close();
			assert(res.next(), "Expected a row");
			String value;
			if (catch err = res.scan(value))
			{
				assert(false, "The text should have been read: %s", err);
			}
			assert(value == text, "The text came back as '%s', it was '%s'", value, text);
			mem::free(value.ptr);
		}

		// Stored, and read back.
		sz? inserted = conn.exec(`INSERT INTO sql_c3_test_driver VALUES (?, ?)`, 2, texts[1]);
		if (catch err = inserted)
		{
			assert(false, "The INSERT should have worked: %s", err);
		}
		sz affected = inserted;
		assert(affected == 1, "The INSERT should affect 1 row, but did %d", affected);
		Result? found = conn.query(`SELECT note FROM sql_c3_test_driver WHERE id = 2`);
		if (catch err = found)
		{
			assert(false, "Reading the stored text back should have run: %s", err);
		}
		Result res = found;
		defer res.close();
		assert(res.next(), "Expected the row");
		String note;
		if (catch err = res.scan(note))
		{
			assert(false, "The stored text should have been read: %s", err);
		}
		assert(note == texts[1], "The stored text came back as '%s'", note);
		mem::free(note.ptr);
		assert(count_rows(conn) == 2, "The table should have 2 rows, it has %d", count_rows(conn));
		if (catch err = conn.exec(`DROP TABLE sql_c3_test_driver`))
		{
			assert(false, "The DROP TABLE should have worked: %s", err);
		}
	};
}

fn void test_null_pointer_parameter() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = open_with_table();
		defer conn.close();

		// A null pointer is bound as SQL NULL.
		Result? made = conn.query(`SELECT ? IS NULL AS is_null`, (int*)null);
		if (catch err = made)
		{
			assert(false, "The query with the null parameter should have run: %s", err);
		}
		Result res = made;
		defer res.close();
		assert(res.next(), "Expected a row");
		bool is_null;
		if (catch err = res.scan(is_null))
		{
			assert(false, "The flag should have been read: %s", err);
		}
		assert(is_null, "A null pointer should be bound as SQL NULL");

		// Next to a parameter that has a value, and read back as a null pointer.
		sz? inserted = conn.exec(`INSERT INTO sql_c3_test_driver VALUES (?, ?)`, 1, (String*)null);
		if (catch err = inserted)
		{
			assert(false, "The INSERT should have worked: %s", err);
		}
		sz affected = inserted;
		assert(affected == 1, "The INSERT should affect 1 row, but did %d", affected);
		// The primary key cannot be NULL: the server refuses the row.
		if (catch err = conn.exec(`INSERT INTO sql_c3_test_driver VALUES (?, ?)`, (int*)null, "a note"))
		{
			assert(err == sql::COMMAND_FAILED, "Expected COMMAND_FAILED for a NULL primary key, got %s", err);
		}
		else
		{
			assert(false, "A NULL primary key should have been refused");
		}

		Result? found = conn.query(`SELECT id, note FROM sql_c3_test_driver`);
		if (catch err = found)
		{
			assert(false, "Reading the row back should have run: %s", err);
		}
		Result stored = found;
		defer stored.close();
		assert(stored.next(), "Expected the row");
		int id;
		String* note;
		if (catch err = stored.scan(id, note))
		{
			assert(false, "The row should have been read: %s", err);
		}
		assert(id == 1, "The id should be 1, it is %d", id);
		assert(note == null, "The note should be NULL");
		assert(!stored.next(), "There should be one row");
		if (catch err = conn.exec(`DROP TABLE sql_c3_test_driver`))
		{
			assert(false, "The DROP TABLE should have worked: %s", err);
		}
	};
}

fn void test_zero_byte_in_a_parameter_is_refused() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = open_with_table();
		defer conn.close();

		// The text has three characters, the second of them a zero byte. The
		// client library would take the part before it, "a", and store it
		// without anyone noticing: the parameter is refused instead.
		if (catch err = conn.query(`SELECT ? AS value`, "a\0b"))
		{
			assert(err == sql::PARAM_BINDING_FAILED, "Expected PARAM_BINDING_FAILED, got %s", err);
		}
		else
		{
			assert(false, "A parameter with a zero byte should be refused");
		}

		// In a command that stores, and in the second parameter.
		if (catch err = conn.exec(`INSERT INTO sql_c3_test_driver VALUES (?, ?)`, 1, "a\0b"))
		{
			assert(err == sql::PARAM_BINDING_FAILED, "Expected PARAM_BINDING_FAILED, got %s", err);
		}
		else
		{
			assert(false, "An INSERT with a parameter with a zero byte should be refused");
		}
		if (catch err = conn.exec(`INSERT INTO sql_c3_test_driver VALUES (?, ?)`, "a\0b", "a note"))
		{
			assert(err == sql::PARAM_BINDING_FAILED, "Expected PARAM_BINDING_FAILED, got %s", err);
		}
		else
		{
			assert(false, "An INSERT with a zero byte in its first parameter should be refused");
		}
		assert(count_rows(conn) == 0, "A row was stored with a text cut at its zero byte");

		// The connection is still usable, and a text that merely ends like one
		// is not affected.
		if (catch err = conn.exec(`INSERT INTO sql_c3_test_driver VALUES (?, ?)`, 1, "a b"))
		{
			assert(false, "The INSERT should have worked: %s", err);
		}
		Result? made = conn.query(`SELECT note FROM sql_c3_test_driver`);
		if (catch err = made)
		{
			assert(false, "Reading the note back should have run: %s", err);
		}
		Result res = made;
		defer res.close();
		assert(res.next(), "Expected the row");
		String note;
		if (catch err = res.scan(note))
		{
			assert(false, "The note should have been read: %s", err);
		}
		assert(note == "a b", "The text should be 'a b', it is '%s'", note);
		mem::free(note.ptr);
		if (catch err = conn.exec(`DROP TABLE sql_c3_test_driver`))
		{
			assert(false, "The DROP TABLE should have worked: %s", err);
		}
	};
}

// ---------------------------------------------------------------------------
// exec, query, and the columns
// ---------------------------------------------------------------------------

fn void test_exec_insert_then_query_reads_it_back() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = open_with_table();
		defer conn.close();

		// A command that changes the structure affects no row.
		sz? dropped = conn.exec(`DROP TABLE IF EXISTS sql_c3_test_driver_gone`);
		if (catch err = dropped)
		{
			assert(false, "The DROP TABLE should have worked: %s", err);
		}
		sz affected = dropped;
		assert(affected == 0, "Dropping a table should affect no rows, but did %d", affected);
		sz? created = conn.exec(`CREATE TABLE sql_c3_test_driver_gone (x INT)`);
		if (catch err = created)
		{
			assert(false, "The CREATE TABLE should have worked: %s", err);
		}
		affected = created;
		assert(affected == 0, "Creating a table should affect no rows, but did %d", affected);

		// An INSERT with parameters, and a SELECT that reads the row back.
		sz? first_inserted = conn.exec(`INSERT INTO sql_c3_test_driver VALUES (?, ?)`, 7, "seven");
		if (catch err = first_inserted)
		{
			assert(false, "The INSERT should have worked: %s", err);
		}
		affected = first_inserted;
		assert(affected == 1, "The INSERT should affect 1 row, but did %d", affected);
		sz? second_inserted = conn.exec(`INSERT INTO sql_c3_test_driver VALUES (?, ?)`, 8, "eight");
		if (catch err = second_inserted)
		{
			assert(false, "The second INSERT should have worked: %s", err);
		}
		affected = second_inserted;
		assert(affected == 1, "The second INSERT should affect 1 row, but did %d", affected);

		// The result is closed before the table goes away, and only once.
		Result? found = conn.query(`SELECT id, note FROM sql_c3_test_driver ORDER BY id`);
		if (catch err = found)
		{
			assert(false, "The SELECT should have run: %s", err);
		}
		Result res = found;
		assert(res.num_columns() == 2, "The SELECT should have two columns, it has %d", res.num_columns());
		assert((res.column_name(0) ?? "") == "id", "The first column should be id, it is '%s'", res.column_name(0) ?? "");
		assert((res.column_name(1) ?? "") == "note", "The second column should be note, it is '%s'", res.column_name(1) ?? "");
		assert(res.column_index("note")!! == 1, "note should be the second column");

		int id;
		String note;
		assert(res.next(), "Expected the first row");
		if (catch err = res.scan(id, note))
		{
			assert(false, "The first row should have been read: %s", err);
		}
		assert(id == 7 && note == "seven", "The first row should be 7, seven: it is %d, '%s'", id, note);
		mem::free(note.ptr);
		assert(res.next(), "Expected the second row");
		if (catch err = res.scan(id, note))
		{
			assert(false, "The second row should have been read: %s", err);
		}
		assert(id == 8 && note == "eight", "The second row should be 8, eight: it is %d, '%s'", id, note);
		mem::free(note.ptr);
		assert(!res.next(), "There should be two rows");
		res.close();

		// An UPDATE and a DELETE answer what they changed.
		sz? updated = conn.exec(`UPDATE sql_c3_test_driver SET note = ? WHERE id = ?`, "SEVEN", 7);
		if (catch err = updated)
		{
			assert(false, "The UPDATE should have worked: %s", err);
		}
		affected = updated;
		assert(affected == 1, "The UPDATE should affect 1 row, but did %d", affected);
		sz? deleted = conn.exec(`DELETE FROM sql_c3_test_driver WHERE id = ?`, 99);
		if (catch err = deleted)
		{
			assert(false, "The DELETE should have worked: %s", err);
		}
		affected = deleted;
		assert(affected == 0, "The DELETE of a row that is not there should affect none, but did %d", affected);

		// A command that is refused leaves its message and its SQLSTATE on the
		// connection.
		if (catch err = conn.exec(`INSERT INTO sql_c3_test_driver VALUES (?, ?)`, 7, "again"))
		{
			assert(err == sql::COMMAND_FAILED, "Expected COMMAND_FAILED, got %s", err);
		}
		else
		{
			assert(false, "A duplicate primary key should have been refused");
		}
		assert(conn.last_error().contains("Duplicate entry"), "Expected the message of the server, got '%s'", conn.last_error());
		assert(conn.last_sqlstate() == "23000", "Expected the SQLSTATE 23000, got '%s'", conn.last_sqlstate());
		if (catch err = conn.exec(`DROP TABLE sql_c3_test_driver_gone`))
		{
			assert(false, "Dropping the second table should have worked: %s", err);
		}
		if (catch err = conn.exec(`DROP TABLE sql_c3_test_driver`))
		{
			assert(false, "The DROP TABLE should have worked: %s", err);
		}
	};
}

// A column of more than a chunk has to come back whole. The driver reads a
// column in chunks of 1024 bytes.
fn void test_long_column_is_read_whole() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = open_with_table();
		defer conn.close();

		foreach (length : COLUMN_LENGTHS)
		{
			String text = changing_text(length);
			defer mem::free(text.ptr);

			// As a parameter that the server sends back.
			Result? made = conn.query(`SELECT ? AS value`, text);
			if (catch err = made)
			{
				assert(false, "The query with the parameter should have run: %s", err);
			}
			Result res = made;
			defer res.close();
			assert(res.next(), "Expected a row for a text of %d bytes", length);
			String value;
			if (catch err = res.scan(value))
			{
				assert(false, "The text should have been read: %s", err);
			}
			assert(value.len == text.len, "A text of %d bytes came back with %d bytes", length, value.len);
			assert(value == text, "A text of %d bytes came back changed", length);
			mem::free(value.ptr);
			res.close();

			// As a column the server builds.
			Result? built = conn.query(`SELECT REPEAT('x', ?) AS value`, (long)length);
			if (catch err = built)
			{
				assert(false, "The query of the built column should have run: %s", err);
			}
			res = built;
			assert(res.next(), "Expected a row for a column of %d bytes", length);
			if (catch err = res.scan(value))
			{
				assert(false, "The built column should have been read: %s", err);
			}
			assert(value.len == length, "A column of %d bytes came back with %d bytes", length, value.len);
			foreach (c : value)
			{
				assert(c == 'x', "The column of %d bytes came back changed", length);
			}
			mem::free(value.ptr);
		}
	};
}

// ---------------------------------------------------------------------------
// Transactions
// ---------------------------------------------------------------------------

fn void test_transaction_begin_commit() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = open_with_table();
		defer conn.close();

		if (catch err = conn.tx_begin())
		{
			assert(false, "The transaction should have begun: %s", err);
		}
		// Leave the transaction, however the test ends.
		defer
		{
			if (conn.tx_in_progress()) (void)conn.tx_rollback();
		}
		assert(conn.tx_in_progress(), "The transaction should be in progress");

		// A DDL statement commits implicitly in MySQL, so the table was created
		// before the transaction began.
		sz? inserted = conn.exec(`INSERT INTO sql_c3_test_driver VALUES (?, ?)`, 1, "committed");
		if (catch err = inserted)
		{
			assert(false, "The INSERT should have worked: %s", err);
		}
		sz affected = inserted;
		assert(affected == 1, "The INSERT should affect 1 row, but did %d", affected);

		// A second begin is refused.
		if (catch err = conn.tx_begin())
		{
			assert(err == sql::TX_ALREADY_IN_PROGRESS, "Expected TX_ALREADY_IN_PROGRESS, got %s", err);
		}
		else
		{
			assert(false, "Beginning a second transaction should have failed");
		}

		if (catch err = conn.tx_commit())
		{
			assert(false, "The commit should have worked: %s", err);
		}
		assert(!conn.tx_in_progress(), "The transaction should be over");

		// The row is there after the commit, and a later rollback does not
		// remove it.
		assert(count_rows(conn) == 1, "The committed row should be there");
		if (catch err = conn.tx_begin())
		{
			assert(false, "The second transaction should have begun: %s", err);
		}
		if (catch err = conn.tx_rollback())
		{
			assert(false, "The second transaction should have been rolled back: %s", err);
		}
		assert(!conn.tx_in_progress(), "The transaction should be over");
		assert(count_rows(conn) == 1, "A rollback after the commit should leave the committed row");
		if (catch err = conn.exec(`DROP TABLE sql_c3_test_driver`))
		{
			assert(false, "The DROP TABLE should have worked: %s", err);
		}
	};
}

fn void test_transaction_rollback() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = open_with_table();
		defer conn.close();

		if (catch err = conn.tx_begin())
		{
			assert(false, "The transaction should have begun: %s", err);
		}
		defer
		{
			if (conn.tx_in_progress()) (void)conn.tx_rollback();
		}
		if (catch err = conn.exec(`INSERT INTO sql_c3_test_driver VALUES (?, ?)`, 1, "rolled back"))
		{
			assert(false, "The INSERT should have worked: %s", err);
		}
		assert(count_rows(conn) == 1, "Inside the transaction the row should be visible");

		if (catch err = conn.tx_rollback())
		{
			assert(false, "The transaction should have been rolled back: %s", err);
		}
		assert(!conn.tx_in_progress(), "The transaction should be over");
		assert(count_rows(conn) == 0, "The rolled back row should be gone");

		// The connection works as before: autocommit is back.
		if (catch err = conn.exec(`INSERT INTO sql_c3_test_driver VALUES (?, ?)`, 2, "autocommit"))
		{
			assert(false, "The INSERT outside the transaction should have worked: %s", err);
		}
		assert(count_rows(conn) == 1, "Outside a transaction an INSERT should be committed at once");
		assert(!conn.tx_in_progress(), "No transaction should be in progress");
		if (catch err = conn.exec(`DROP TABLE sql_c3_test_driver`))
		{
			assert(false, "The DROP TABLE should have worked: %s", err);
		}
	};
}

// ---------------------------------------------------------------------------
// A thread without a temp allocator
// ---------------------------------------------------------------------------

// What the thread found, read by the test after the join: a thread cannot
// assert, since that only works in the thread of the test.
struct Outcome
{
	// Set by the test, on its own thread: reading the environment uses the
	// temp allocator, which is just what this thread must not need.
	String connection_string;

	bool failed;
	long id;
	sz text_len;
}

// A thread that never says it wants a temp allocator, as a plain thread of a
// server never does, opens a connection and runs a command with parameters.
// The temp allocator is main-thread only: the thread aborts if the driver
// The text the thread stores and reads back.
const String THREAD_NOTE = "from a thread";

// needs it, in the connection string as in a parameter.
fn int open_and_run(void* arg)
{
	Outcome* outcome = arg;

	sql::Connection? opened = sql::open("mysql", outcome.connection_string);
	if (catch err = opened)
	{
		outcome.failed = true;
		return 1;
	}
	sql::Connection conn = opened;

	// A command with parameters, and a transaction.
	if (catch err = conn.exec(`INSERT INTO sql_c3_test_thread (id, note) VALUES (?, ?)`, (long)42, THREAD_NOTE))
	{
		outcome.failed = true;
	}
	if (catch err = conn.tx_begin()) outcome.failed = true;
	if (catch err = conn.tx_rollback()) outcome.failed = true;

	// A row read back, with a string copied to the heap.
	Result? found = conn.query(`SELECT id, note FROM sql_c3_test_thread`);
	if (catch err = found)
	{
		outcome.failed = true;
	}
	else
	{
		Result res = found;
		long id;
		String note;
		bool read = false;
		if (res.next() && @ok(res.scan(id, note))) read = true;
		if (read)
		{
			outcome.id = id;
			outcome.text_len = note.len;
			mem::free(note.ptr);
		}
		else
		{
			outcome.failed = true;
		}
		res.close();
	}
	conn.close();
	return 0;
}

fn void test_thread_without_temp_allocator() @test
{
	sql::Connection conn = open_with_table();
	if (catch err = conn.exec(`DROP TABLE IF EXISTS sql_c3_test_thread`))
	{
		assert(false, "Dropping the thread table should have worked: %s", err);
	}
	if (catch err = conn.exec(`CREATE TABLE sql_c3_test_thread (id INT, note VARCHAR(100))`))
	{
		assert(false, "Creating the thread table should have worked: %s", err);
	}
	conn.close();

	Outcome outcome = { .connection_string = connection_string() };

	Thread thread;
	if (catch err = thread.create(&open_and_run, &outcome, THREAD_SETTINGS))
	{
		assert(false, "The thread should have been created: %s", err);
	}
	if (catch err = thread.join())
	{
		assert(false, "The thread should have been joined: %s", err);
	}

	assert(!outcome.failed, "A thread without a temp allocator could not open a connection and run a command");
	assert(outcome.id == 42, "The row read in the thread should have id 42, and had %d", outcome.id);
	assert(outcome.text_len == THREAD_NOTE.len, "The note read in the thread should have %d characters, and had %d", THREAD_NOTE.len, outcome.text_len);

	// Leave the database as it was.
	sql::Connection? made = sql::open("mysql", connection_string());
	if (catch err = made)
	{
		assert(false, "The cleanup connection should have opened: %s", err);
	}
	sql::Connection cleanup = made;
	if (catch err = cleanup.exec(`DROP TABLE IF EXISTS sql_c3_test_thread`))
	{
		assert(false, "Dropping the thread table should have worked: %s", err);
	}
	cleanup.close();
}
