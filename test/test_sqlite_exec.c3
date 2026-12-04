// Tests of `exec` on the SQLite driver.
//
// A command that has parameters is one statement. SQLite compiles only the
// first statement of a text and ignores the rest, so the driver refuses a
// command of several before anything runs. Without parameters a command is a
// script, and every statement of it runs.
module sqliteexectest @feat(!NO_SQLITE);

import std::io;
import sql;

// The database of these tests: a file of its own, under the build directory.
const String SQLITE_FILE = "build/sqlite_exec_test.sqlite";

// The text SQLite would run of a command that has several statements: the
// first one only. Both statements are INSERTs, so the count of the rows says
// whether one of them ran.
const String TWO_STATEMENTS = `INSERT INTO sql_c3_test VALUES (?); INSERT INTO sql_c3_test VALUES (?)`;

// A SQLite connection to an empty database under the build directory.
fn sql::Connection open_db()
{
	(void)io::file::delete(SQLITE_FILE);
	sql::Connection? made = sql::open("sqlite", SQLITE_FILE);
	if (catch err = made)
	{
		unreachable("Opening the database failed: %s", err);
	}
	sql::Connection conn = made;
	if (catch err = conn.exec(`CREATE TABLE sql_c3_test (x INT)`))
	{
		unreachable("Creating the table failed: %s", err);
	}
	return conn;
}

fn long count_rows(sql::Connection conn)
{
	Result? made = conn.query(`SELECT count(*) FROM sql_c3_test`);
	if (catch err = made)
	{
		unreachable("Counting the rows failed: %s", err);
	}
	Result res = made;
	defer res.close();
	assert(res.next(), "The count should have a row");
	long count;
	if (catch err = res.scan(count))
	{
		unreachable("Scanning the count failed: %s", err);
	}
	return count;
}

fn void test_two_statements_with_parameters_are_refused() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = open_db();
		defer conn.close();
		if (catch err = conn.exec(`INSERT INTO sql_c3_test VALUES (?)`, 1))
		{
			assert(false, "The INSERT failed: %s", err);
		}

		// SQLite would run the first statement and ignore the second. The
		// driver refuses the command, and the first one does not run either.
		if (catch err = conn.exec(TWO_STATEMENTS, 2, 3))
		{
			assert(err == sql::COMMAND_FAILED, "Expected COMMAND_FAILED, got %s", err);
		}
		else
		{
			assert(false, "A command with parameters and two statements should have been refused");
		}
		assert(count_rows(conn) == 1, "The first statement ran: the table has %d rows, it should have 1", count_rows(conn));
		assert(conn.last_error().contains("single statement"), "Expected the reason of the refusal, got '%s'", conn.last_error());
		assert(conn.last_sqlstate() == "42601", "Expected the SQLSTATE PostgreSQL answers for the same refusal, got '%s'", conn.last_sqlstate());

		// The connection is still usable.
		if (catch err = conn.exec(`INSERT INTO sql_c3_test VALUES (?)`, 10))
		{
			assert(false, "The INSERT on the still usable connection failed: %s", err);
		}
		assert(count_rows(conn) == 2, "The table should have 2 rows, it has %d", count_rows(conn));
	};
}

fn void test_second_statement_is_refused_in_every_shape() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = open_db();
		defer conn.close();
		if (catch err = conn.exec(`INSERT INTO sql_c3_test VALUES (?)`, 1))
		{
			assert(false, "The INSERT failed: %s", err);
		}

		// A second statement without parameters, on a new line.
		String[] commands = {
			`INSERT INTO sql_c3_test VALUES (?);
				INSERT INTO sql_c3_test VALUES (99)`,
			// A second statement that removes everything.
			`INSERT INTO sql_c3_test VALUES (?); DELETE FROM sql_c3_test`,
			// A second statement that does not even compile.
			`INSERT INTO sql_c3_test VALUES (?); SELCT 1`,
			// A comment between them does not hide the second one.
			`INSERT INTO sql_c3_test VALUES (?); /* in between */ UPDATE sql_c3_test SET x = 99`,
		};
		foreach (command : commands)
		{
			if (catch err = conn.exec(command, 2))
			{
				assert(err == sql::COMMAND_FAILED, "Expected COMMAND_FAILED, got %s", err);
			}
			else
			{
				assert(false, "The command should have been refused: %s", command);
			}
			assert(count_rows(conn) == 1, "A statement of the command ran: the table has %d rows", count_rows(conn));
		}

		// The row is the one inserted before, untouched.
		Result? made = conn.query(`SELECT x FROM sql_c3_test`);
		if (catch err = made)
		{
			assert(false, "The SELECT of the row failed: %s", err);
		}
		Result res = made;
		assert(res.next(), "Expected the row");
		int x;
		if (catch err = res.scan(x))
		{
			assert(false, "Scanning the row failed: %s", err);
		}
		res.close();
		assert(x == 1, "The row should still be 1, it is %d", x);
	};
}

fn void test_one_statement_with_parameters_runs() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = open_db();
		defer conn.close();

		sz? made = conn.exec(`INSERT INTO sql_c3_test VALUES (?)`, 1);
		if (catch err = made)
		{
			assert(false, "The INSERT failed: %s", err);
		}
		sz affected = made;
		assert(affected == 1, "The INSERT should affect 1 row, but did %d", affected);

		// A semicolon and comments around a single statement are not a second one.
		sz? with_comment = conn.exec(`INSERT INTO sql_c3_test VALUES (?); -- a comment to the end of the line`, 2);
		if (catch err = with_comment)
		{
			assert(false, "The INSERT with a comment failed: %s", err);
		}
		affected = with_comment;
		assert(affected == 1, "The INSERT with a comment should affect 1 row, but did %d", affected);
		sz? between_comments = conn.exec(`/* before */ INSERT INTO sql_c3_test VALUES (?) /* after */ ; ;`, 3);
		if (catch err = between_comments)
		{
			assert(false, "The INSERT between comments failed: %s", err);
		}
		affected = between_comments;
		assert(affected == 1, "The INSERT between comments should affect 1 row, but did %d", affected);
		assert(count_rows(conn) == 3, "The table should have 3 rows, it has %d", count_rows(conn));

		sz? updated = conn.exec(`UPDATE sql_c3_test SET x = ? WHERE x = ?`, 30, 3);
		if (catch err = updated)
		{
			assert(false, "The UPDATE failed: %s", err);
		}
		affected = updated;
		assert(affected == 1, "The UPDATE should affect 1 row, but did %d", affected);

		// Every row has the value it was given.
		long[] expected = { 1, 2, 30 };
		Result? rows = conn.query(`SELECT x FROM sql_c3_test ORDER BY x`);
		if (catch err = rows)
		{
			assert(false, "The SELECT of the rows failed: %s", err);
		}
		Result res = rows;
		foreach (want : expected)
		{
			assert(res.next(), "Expected a row with %d", want);
			long x;
			if (catch err = res.scan(x))
			{
				assert(false, "Scanning the row failed: %s", err);
			}
			assert(x == want, "The row should be %d, it is %d", want, x);
		}
		assert(!res.next(), "There should be no more rows");
		res.close();
	};
}

fn void test_script_without_parameters_runs_whole() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = open_db();
		defer conn.close();

		// Without parameters a command is a script: both statements run. The
		// count is the one of the last statement, as in any script.
		sz? made = conn.exec(`INSERT INTO sql_c3_test VALUES (1); INSERT INTO sql_c3_test VALUES (2)`);
		if (catch err = made)
		{
			assert(false, "The script of two INSERTs failed: %s", err);
		}
		sz affected = made;
		assert(affected == 1, "The last INSERT of the script should affect 1 row, but did %d", affected);
		assert(count_rows(conn) == 2, "Both statements of the script should have run: the table has %d rows", count_rows(conn));

		// A longer script: every statement of it runs.
		if (catch err = conn.exec(`INSERT INTO sql_c3_test VALUES (10); INSERT INTO sql_c3_test VALUES (11); INSERT INTO sql_c3_test VALUES (12)`))
		{
			assert(false, "The script of three INSERTs failed: %s", err);
		}
		assert(count_rows(conn) == 5, "Every statement of the script should have run: the table has %d rows", count_rows(conn));

		// A parameter makes the same text a command of several statements.
		if (catch err = conn.exec(`INSERT INTO sql_c3_test VALUES (?); INSERT INTO sql_c3_test VALUES (2)`, 3))
		{
			assert(err == sql::COMMAND_FAILED, "Expected COMMAND_FAILED, got %s", err);
		}
		else
		{
			assert(false, "The command with a parameter and two statements should have been refused");
		}
		assert(count_rows(conn) == 5, "Nothing of the refused command should have run: the table has %d rows", count_rows(conn));
	};
}

fn void test_empty_command_with_parameters_is_refused() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = open_db();
		defer conn.close();

		// Only blanks: there is no statement to bind the parameter to.
		if (catch err = conn.exec(`   `, 1))
		{
			assert(err == sql::COMMAND_FAILED, "Expected COMMAND_FAILED, got %s", err);
		}
		else
		{
			assert(false, "An empty command with a parameter should have been refused");
		}
		assert(conn.last_error().contains("empty"), "Expected the reason of the refusal, got '%s'", conn.last_error());
	};
}

fn void test_zero_byte_in_a_parameter_is_refused() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		sql::Connection conn = open_db();
		defer conn.close();
		if (catch err = conn.exec(`CREATE TABLE texts (v TEXT)`))
		{
			assert(false, "Creating the table of texts failed: %s", err);
		}

		// The text has three characters, the second of them a zero byte. SQLite
		// would store the part before it, "a", without anyone noticing.
		if (catch err = conn.exec(`INSERT INTO texts VALUES (?)`, "a\0b"))
		{
			assert(err == sql::PARAM_BINDING_FAILED, "Expected PARAM_BINDING_FAILED, got %s", err);
		}
		else
		{
			assert(false, "A parameter with a zero byte should have been refused");
		}

		// Nothing was stored, in either table.
		Result? made = conn.query(`SELECT count(*) FROM texts`);
		if (catch err = made)
		{
			assert(false, "Counting the rows of texts failed: %s", err);
		}
		Result res = made;
		assert(res.next(), "The count should have a row");
		long count;
		if (catch err = res.scan(count))
		{
			assert(false, "Scanning the count failed: %s", err);
		}
		res.close();
		assert(count == 0, "A row was stored with a text cut at its zero byte");
		assert(count_rows(conn) == 0, "The table should be empty, it has %d rows", count_rows(conn));

		// The connection is still usable, and a text that merely ends like one
		// is not affected.
		if (catch err = conn.exec(`INSERT INTO texts VALUES (?)`, "a b"))
		{
			assert(false, "The INSERT of the text failed: %s", err);
		}
		Result? rows = conn.query(`SELECT v FROM texts`);
		if (catch err = rows)
		{
			assert(false, "The SELECT of the text failed: %s", err);
		}
		res = rows;
		assert(res.next(), "Expected the row");
		String v;
		if (catch err = res.scan(v))
		{
			assert(false, "Scanning the text failed: %s", err);
		}
		res.close();
		assert(v == "a b", "The text should be 'a b', it is '%s'", v);
		mem::free(v.ptr);
	};
}