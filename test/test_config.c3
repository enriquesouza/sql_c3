// Connection strings for the tests.
//
// Each one can be overridden with an environment variable, so that the tests
// run unmodified against another database:
//
//   SQL_C3_TEST_PG      PostgreSQL, default postgres://postgres@localhost/postgres
//   SQL_C3_TEST_MYSQL   MySQL,      default mysql://root@localhost:3306/test
//   SQL_C3_TEST_SQLITE  SQLite,     default test.sqlite, a file in the working directory
//
// The PostgreSQL and the MySQL tests create and drop a table named
// sql_c3_test in that database.
module testconfig;

import std::os::env;

<*
	@param variable : "Name of the environment variable that overrides the default"
	@param default_value : "The connection string to use when the variable is not set"
	@return "The connection string to the test database"
*>
fn String connection_string(ZString variable, ZString default_value)
{
	String? configured = env::tget_var(variable.str_view());
	if (try value = configured)
	{
		return value;
	}
	return default_value.str_view();
}
