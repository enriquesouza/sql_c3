// Helper for the tests of the `sqlite3` binding.
module sqlite_tests @feat(!NO_SQLITE);

import sqlite3;

fn String status_string(sqlite3::SqliteResult code)
{
	switch (code)
	{
		case sqlite3::SqliteResult.OK: return "SQLITE_OK";
		case sqlite3::SqliteResult.ERROR: return "SQLITE_ERROR";
		case sqlite3::SqliteResult.INTERNAL: return "SQLITE_INTERNAL";
		case sqlite3::SqliteResult.PERM: return "SQLITE_PERM";
		case sqlite3::SqliteResult.ABORT: return "SQLITE_ABORT";
		case sqlite3::SqliteResult.BUSY: return "SQLITE_BUSY";
		case sqlite3::SqliteResult.LOCKED: return "SQLITE_LOCKED";
		case sqlite3::SqliteResult.NOMEM: return "SQLITE_NOMEM";
		case sqlite3::SqliteResult.READONLY: return "SQLITE_READONLY";
		case sqlite3::SqliteResult.INTERRUPT: return "SQLITE_INTERRUPT";
		case sqlite3::SqliteResult.IOERR: return "SQLITE_IOERR";
		case sqlite3::SqliteResult.CORRUPT: return "SQLITE_CORRUPT";
		case sqlite3::SqliteResult.NOTFOUND: return "SQLITE_NOTFOUND";
		case sqlite3::SqliteResult.FULL: return "SQLITE_FULL";
		case sqlite3::SqliteResult.CANTOPEN: return "SQLITE_CANTOPEN";
		case sqlite3::SqliteResult.PROTOCOL: return "SQLITE_PROTOCOL";
		case sqlite3::SqliteResult.EMPTY: return "SQLITE_EMPTY";
		case sqlite3::SqliteResult.SCHEMA: return "SQLITE_SCHEMA";
		case sqlite3::SqliteResult.TOOBIG: return "SQLITE_TOOBIG";
		case sqlite3::SqliteResult.CONSTRAINT: return "SQLITE_CONSTRAINT";
		case sqlite3::SqliteResult.MISMATCH: return "SQLITE_MISMATCH";
		case sqlite3::SqliteResult.MISUSE: return "SQLITE_MISUSE";
		case sqlite3::SqliteResult.NOLFS: return "SQLITE_NOLFS";
		case sqlite3::SqliteResult.AUTH: return "SQLITE_AUTH";
		case sqlite3::SqliteResult.FORMAT: return "SQLITE_FORMAT";
		case sqlite3::SqliteResult.RANGE: return "SQLITE_RANGE";
		case sqlite3::SqliteResult.NOTADB: return "SQLITE_NOTADB";
		case sqlite3::SqliteResult.NOTICE: return "SQLITE_NOTICE";
		case sqlite3::SqliteResult.WARNING: return "SQLITE_WARNING";
		case sqlite3::SqliteResult.ROW: return "SQLITE_ROW";
		case sqlite3::SqliteResult.DONE: return "SQLITE_DONE";
		default: return "UNKNOWN";
	}
}
