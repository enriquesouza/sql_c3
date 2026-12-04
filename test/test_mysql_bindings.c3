// Tests of the `mysql8` binding itself, against a live server.
//
// Set SQL_C3_TEST_MYSQL to use another database than the default one.
//
// This test was carried over to c3c 0.8 without being run against a MySQL
// server. It has not yet been verified on this version of the binding.
module mysql_binding_test @feat(MYSQL);

import std::io;
import std::net::url;
import mysql8;
import testconfig;

fn void test_connect_and_query() @test
{
	mysql8::library_init(0, null, null);

	// The connection string is a URL: mysql://user:password@host:port/database
	Url? parsed = url::tparse(testconfig::connection_string("SQL_C3_TEST_MYSQL", "mysql://root@localhost:3306/test"));
	if (catch err = parsed)
	{
		mysql8::library_end();
		assert(false, "The connection string is not a URL: %s", err);
	}
	CUInt port = parsed.port == 0 ? (CUInt)3306 : (CUInt)parsed.port;

	Mysql mysql = mysql8::init(null);
	assert(mysql != null, "mysql_init failed");

	Mysql connected = mysql8::real_connect(mysql, parsed.host.zstr_tcopy(), parsed.username.zstr_tcopy(),
		parsed.password.zstr_tcopy(), parsed.path[1..].zstr_tcopy(), port, null, 0);
	if (connected == null)
	{
		String message = mysql8::error(mysql).str_view().copy(mem);
		mysql8::close(mysql);
		mysql8::library_end();
		assert(false, "Could not connect: %s", message);
	}
	assert(mysql8::errno(connected) == 0, "Connect failed, expected error 0, got %d", mysql8::errno(connected));

	String cmd = "SELECT 'Hello, World' AS hello, 1 as world";
	CInt result = mysql8::real_query(connected, cmd.zstr_tcopy(), (CULong)cmd.len);
	assert(result == 0, "The query failed, expected 0, got %d", result);

	MysqlRes res = mysql8::use_result(connected);
	assert(res != null, "use_result failed");

	CUInt count = mysql8::num_fields(res);
	assert(count == 2, "num_fields failed, expected 2, got %d", count);

	MysqlRow row = mysql8::fetch_row(res);
	assert(row != null, "fetch_row failed");
	assert(((ZString)row[0]).str_view() == "Hello, World", "Unexpected value in the first column");
	assert(((ZString)row[1]).str_view() == "1", "Unexpected value in the second column");

	mysql8::free_result(res);
	mysql8::close(connected);
	mysql8::library_end();
}
