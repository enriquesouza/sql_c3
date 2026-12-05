// Tests of the bytes the native binding puts on the wire.
module pqnativebytes @feat(!NO_PQ);

import std::collections;
import std::time;
import std::time::datetime;
import pq;
import sql_pq;

fn void test_the_timestamp_bytes_are_the_microseconds_since_2000() @test
{
	@pool()
	{
		DateTime stamp = datetime::from_time((Time)1709209845123456);
		sql_pq::NativeParam param;
		sql_pq::encode_native(&param, tmem, DateTime::typeid, &stamp);
		char[] bytes = param.bytes.array_view();
		assert(param.format == 1, "a timestamp is bound in the binary format");
		assert(bytes.len == 8, "a timestamp is eight bytes");
		long expected = 1709209845123456 - 946684800000000;
		long decoded = 0;
		foreach (byte : bytes) decoded = (decoded << 8) | (long)(byte & 0xff);
		assert(decoded == expected, "the bytes are the microseconds since 2000-01-01");
	};
}

fn void test_the_real_number_bytes_are_the_ieee_bits() @test
{
	@pool()
	{
		double price = 3.5;
		sql_pq::NativeParam param;
		sql_pq::encode_native(&param, tmem, double::typeid, &price);
		assert(param.length == 8, "a real number is eight bytes");
		assert(param.bytes[7] == 0 && param.bytes[6] == 0 && param.bytes[5] == 0 && param.bytes[4] == 0, "the low half of 3.5 is zero");
		assert(param.bytes[0] == 0x40 && param.bytes[1] == 0x0c, "3.5 is 0x400c000000000000");
	};
}

fn void test_the_int64_array_bytes_carry_the_twenty_byte_header() @test
{
	@pool()
	{
		long[2] numbers = { 1, 2 };
		long[] slice = numbers[..];
		sql_pq::NativeParam param;
		sql_pq::encode_native(&param, tmem, long[]::typeid, &slice);
		assert(param.oid == pq::Oid.INT8ARRAYOID, "a long slice is an int8 array");
		assert(param.length == 20 + 2 * (4 + 8), "header, then each element behind its length");
		assert(param.bytes[0] == 0 && param.bytes[1] == 0 && param.bytes[2] == 0 && param.bytes[3] == 1, "one dimension");
		assert(param.bytes[12] == 0 && param.bytes[13] == 0 && param.bytes[14] == 0 && param.bytes[15] == 2, "two elements");
		assert(param.bytes[16] == 0 && param.bytes[17] == 0 && param.bytes[18] == 0 && param.bytes[19] == 1, "the lower bound is one");
	};
}

fn void test_the_encoder_reads_the_value_the_any_points_at() @test
{
	@pool()
	{
		DateTime stamp = datetime::from_time((Time)1709209845123456);
		double price = 3.5;
		any stampArgument = &stamp;
		any priceArgument = &price;
		sql_pq::NativeParam stampParam;
		sql_pq::encode_native(&stampParam, tmem, stampArgument.type, stampArgument.ptr);
		sql_pq::NativeParam priceParam;
		sql_pq::encode_native(&priceParam, tmem, priceArgument.type, priceArgument.ptr);
		long decoded = 0;
		foreach (byte : stampParam.bytes.array_view()) decoded = (decoded << 8) | (long)(byte & 0xff);
		char[] priceBytes = priceParam.bytes.array_view();
		assert(decoded == 1709209845123456 - 946684800000000, "the encoder reads the instant the any points at");
		assert(priceBytes.len == 8 && priceBytes[0] == 0x40 && priceBytes[1] == 0x0c, "the encoder reads the real number the any points at");
		stampParam.bytes.free();
		priceParam.bytes.free();
	};
}
