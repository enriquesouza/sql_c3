module sql_c3_bench;

import sql;
import std::collections::list;
import std::core::string;

struct BenchSqlItem
{
	long id;
	String name;
	double score;
	bool active;
}

ulong bench_sink @local;

sql::Connection bench_sqlite_conn @local;
bool bench_sqlite_ready @local;

fn void setup_sql_benchmarks() @init
{
	set_benchmark_module_warmup_iterations("sql_c3_bench", 5);
	set_benchmark_module_max_iterations("sql_c3_bench", 10000);
	set_benchmark_func_iterations("sql_c3_bench::parse_timestamp_tz", 100000);
	set_benchmark_func_iterations("sql_c3_bench::parse_pg_long_array_16", 50000);
	set_benchmark_func_iterations("sql_c3_bench::parse_pg_string_array_8", 50000);
	set_benchmark_func_iterations("sql_c3_bench::sqlite_mem_point_select", 10000);
	set_benchmark_func_iterations("sql_c3_bench::sqlite_mem_scan_50_rows", 2000);
}

fn void ensure_sqlite_bench_ready() @local
{
	if (bench_sqlite_ready)
	{
		return;
	}
	bench_sqlite_conn = sql::open("sqlite", ":memory:")!!;
	bench_sqlite_conn.exec("CREATE TABLE items (id INTEGER PRIMARY KEY, name TEXT NOT NULL, score REAL NOT NULL, active INTEGER NOT NULL)")!!;
	bench_sqlite_conn.tx_begin()!!;
	for (long i = 1; i <= 100; i++)
	{
		@pool()
		{
			String name = string::tformat("Catalog Item %d", i);
			double score = 10.5 + (double)i * 0.5;
			int active = 0;
			if (i % 2 == 0)
			{
				active = 1;
			}
			bench_sqlite_conn.exec("INSERT INTO items (id, name, score, active) VALUES (?, ?, ?, ?)", i, name, score, active)!!;
		};
	}
	bench_sqlite_conn.tx_commit()!!;
	bench_sqlite_ready = true;
}

fn void parse_timestamp_tz() @benchmark
{
	ulong acc = bench_sink;
	if (try parsed = sql::parse_timestamp("2026-11-28 09:31:57.904995-03:00"))
	{
		acc += (ulong)parsed.wall.time + (ulong)(parsed.tz_seconds.get() ?? 0);
	}
	@volatile_store(bench_sink, acc);
}

fn void parse_pg_long_array_16() @benchmark
{
	ulong acc = bench_sink;
	@pool()
	{
		if (try arr = sql::parse_array_in{long}(tmem, "{1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16}"))
		{
			acc += (ulong)arr.len + (ulong)arr[0] + (ulong)arr[^1];
		}
	};
	@volatile_store(bench_sink, acc);
}

fn void parse_pg_string_array_8() @benchmark
{
	ulong acc = bench_sink;
	@pool()
	{
		if (try arr = sql::parse_array_in{String}(tmem, "{\"alpha\",\"beta,gamma\",\"delta \\\"quoted\\\"\",\"epsilon\",\"zeta\",\"eta\",\"theta\",\"iota\"}"))
		{
			acc += (ulong)arr.len + (ulong)arr[2].len;
		}
	};
	@volatile_store(bench_sink, acc);
}

fn void sqlite_mem_point_select() @benchmark
{
	ensure_sqlite_bench_ready();
	ulong acc = bench_sink;
	@pool()
	{
		if (try item = sql::query_row_in{BenchSqlItem}(tmem, bench_sqlite_conn, "SELECT id, name, score, active FROM items WHERE id = ?", 42L))
		{
			acc += (ulong)item.id + (ulong)item.name.len;
		}
	};
	@volatile_store(bench_sink, acc);
}

fn void sqlite_mem_scan_50_rows() @benchmark
{
	ensure_sqlite_bench_ready();
	ulong acc = bench_sink;
	@pool()
	{
		if (try rows = sql::query_rows_in{BenchSqlItem}(tmem, bench_sqlite_conn, "SELECT id, name, score, active FROM items LIMIT 50"))
		{
			acc += (ulong)rows.len() + (ulong)rows[0].id;
		}
	};
	@volatile_store(bench_sink, acc);
}
