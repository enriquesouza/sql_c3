// Tests of the `pq` binding (libpq) itself, against a live server.
//
// Set SQL_C3_TEST_PG to use another database than the default one. The tests
// create a temporary table there, which goes away with the connection.
module pg_binding_test @feat(!NO_PQ);

import pq;
import testconfig;

fn void test_connect_and_query() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		assert(pq::lib_version() > 0, "The libpq version should be greater than 0");

		PGconn conn = pq::connectdb(testconfig::connection_string("SQL_C3_TEST_PG", "postgres://postgres@localhost/postgres").zstr_tcopy());
		if (pq::status(conn) != pq::ConnStatusType.OK)
		{
			String message = pq::error_message(conn).str_view().copy(mem);
			pq::finish(conn);
			assert(false, "Could not connect: %s", message);
		}

		assert(pq::db(conn).str_view() == "postgres", "Connected to the wrong database");
		assert(pq::user(conn).str_view() == "postgres", "Connected as the wrong user");
		assert(pq::host(conn).str_view() == "localhost", "Connected to the wrong host");
		pq::hostaddr(conn);
		pq::port(conn);
		pq::options(conn);

		PGresult result = pq::exec(conn, "SELECT 'Hello, World' AS hello, NULL as world");
		assert(pq::result_status(result) == pq::ExecStatusType.TUPLES_OK, "The query did not return tuples");

		CInt ntuples = pq::ntuples(result);
		assert(ntuples == 1, "Wrong number of tuples returned: expected 1, got %d", ntuples);

		CInt nfields = pq::nfields(result);
		assert(nfields == 2, "Wrong number of fields returned: expected 2, got %d", nfields);

		assert(pq::cmd_status(result).str_view() == "SELECT 1", "Unexpected command status");

		for (CInt i = 0; i < nfields; i++)
		{
			ZString fname = pq::fname(result, i);

			// A column is found back by its name, at its own position.
			assert(pq::fnumber(result, fname) == i, "Column %d was not found back by its name", i);

			assert(pq::fformat(result, i) == pq::ColumnFormatCode.TEXT, "Only the text format is in use");
			assert(pq::ftype(result, i) == pq::Oid.TEXTOID, "Both columns are text");
		}

		for (CInt i = 0; i < ntuples; i++)
		{
			for (CInt j = 0; j < nfields; j++)
			{
				bool is_null = pq::getisnull(result, i, j);
				assert(is_null == (j == 1), "Only the second column is NULL");
			}
		}

		pq::clear(result);
		pq::finish(conn);
	};
}

fn void test_cmd_tuples() @test
{
	mem::@report_heap_allocs_in_scope($feat(MEMCHECK))
	{
		PGconn conn = pq::connectdb(testconfig::connection_string("SQL_C3_TEST_PG", "postgres://postgres@localhost/postgres").zstr_tcopy());
		if (pq::status(conn) != pq::ConnStatusType.OK)
		{
			String message = pq::error_message(conn).str_view().copy(mem);
			pq::finish(conn);
			assert(false, "Could not connect: %s", message);
		}

		PGresult result = pq::exec(conn, "CREATE TEMPORARY TABLE sql_c3_test (col INT)");
		assert(pq::result_status(result) == pq::ExecStatusType.COMMAND_OK, "Creating the table failed");
		// A command that creates nothing reports an empty number of rows.
		assert(pq::cmd_tuples(result).str_view().len == 0, "CREATE TABLE reports no affected rows");
		pq::clear(result);

		result = pq::exec(conn, "INSERT INTO sql_c3_test VALUES (1)");
		assert(pq::result_status(result) == pq::ExecStatusType.COMMAND_OK, "The insert failed");
		assert(pq::cmd_tuples(result).str_view() == "1", "The insert reports one affected row");
		pq::clear(result);

		pq::finish(conn);
	};
}
