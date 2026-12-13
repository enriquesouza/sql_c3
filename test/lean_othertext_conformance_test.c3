module sql;

struct LeanOtherTextDecimalVec
{
	String text;
	bool expected;
}

const LeanOtherTextDecimalVec[*] LEAN_OTHERTEXT_DECIMAL_VECS = {
	{ "", false },
	{ "+", false },
	{ "-", false },
	{ "0", true },
	{ "+0", true },
	{ "-0", true },
	{ "00000", true },
	{ "+00042", true },
	{ "-00042", true },
	{ "42", true },
	{ "9223372036854775807", true },
	{ "-9223372036854775808", true },
	{ "99999999999999999999999999", true },
	{ "-99999999999999999999999999", true },
	{ " 42", false },
	{ "42 ", false },
	{ "\x0942", false },
	{ "42\x09", false },
	{ "\x0a42", false },
	{ "\x0d42", false },
	{ "+ 42", false },
	{ "- 42", false },
	{ "0x10", false },
	{ "0X10", false },
	{ "0b101", false },
	{ "0B101", false },
	{ "0o77", false },
	{ "0O77", false },
	{ "-0x10", false },
	{ "+0b1", false },
	{ "++1", false },
	{ "--1", false },
	{ "+-1", false },
	{ "-+1", false },
	{ "1+2", false },
	{ "1-2", false },
	{ "1+", false },
	{ "1-", false },
	{ "1.0", false },
	{ ".5", false },
	{ "1e5", false },
	{ "1_000", false },
	{ "abc", false },
	{ "12a", false },
	{ "a12", false },
	{ "\x00", false },
	{ "1\x00", false },
	{ "\x001", false },
	{ "1\x002", false },
	{ "-\x00", false },
	{ "\x80", false },
	{ "\xff", false },
	{ "1\x80", false },
	{ "", false },
	{ "0", true },
	{ "9", true },
	{ "+", false },
	{ "-", false },
	{ " ", false },
	{ "x", false },
	{ "\x00", false },
	{ "00", true },
	{ "90", true },
	{ "+0", true },
	{ "-0", true },
	{ " 0", false },
	{ "x0", false },
	{ "\x000", false },
	{ "09", true },
	{ "99", true },
	{ "+9", true },
	{ "-9", true },
	{ " 9", false },
	{ "x9", false },
	{ "\x009", false },
	{ "0+", false },
	{ "9+", false },
	{ "++", false },
	{ "-+", false },
	{ " +", false },
	{ "x+", false },
	{ "\x00+", false },
	{ "0-", false },
	{ "9-", false },
	{ "+-", false },
	{ "--", false },
	{ " -", false },
	{ "x-", false },
	{ "\x00-", false },
	{ "0 ", false },
	{ "9 ", false },
	{ "+ ", false },
	{ "- ", false },
	{ "  ", false },
	{ "x ", false },
	{ "\x00 ", false },
	{ "0x", false },
	{ "9x", false },
	{ "+x", false },
	{ "-x", false },
	{ " x", false },
	{ "xx", false },
	{ "\x00x", false },
	{ "0\x00", false },
	{ "9\x00", false },
	{ "+\x00", false },
	{ "-\x00", false },
	{ " \x00", false },
	{ "x\x00", false },
	{ "\x00\x00", false },
	{ "000", true },
	{ "900", true },
	{ "+00", true },
	{ "-00", true },
	{ " 00", false },
	{ "x00", false },
	{ "090", true },
	{ "990", true },
	{ "+90", true },
	{ "-90", true },
	{ " 90", false },
	{ "x90", false },
	{ "0+0", false },
	{ "9+0", false },
	{ "++0", false },
	{ "-+0", false },
	{ " +0", false },
	{ "x+0", false },
	{ "0-0", false },
	{ "9-0", false },
	{ "+-0", false },
	{ "--0", false },
	{ " -0", false },
	{ "x-0", false },
	{ "0 0", false },
	{ "9 0", false },
	{ "+ 0", false },
	{ "- 0", false },
	{ "  0", false },
	{ "x 0", false },
	{ "0x0", false },
	{ "9x0", false },
	{ "+x0", false },
	{ "-x0", false },
	{ " x0", false },
	{ "xx0", false },
	{ "009", true },
	{ "909", true },
	{ "+09", true },
	{ "-09", true },
	{ " 09", false },
	{ "x09", false },
	{ "099", true },
	{ "999", true },
	{ "+99", true },
	{ "-99", true },
	{ " 99", false },
	{ "x99", false },
	{ "0+9", false },
	{ "9+9", false },
	{ "++9", false },
	{ "-+9", false },
	{ " +9", false },
	{ "x+9", false },
	{ "0-9", false },
	{ "9-9", false },
	{ "+-9", false },
	{ "--9", false },
	{ " -9", false },
	{ "x-9", false },
	{ "0 9", false },
	{ "9 9", false },
	{ "+ 9", false },
	{ "- 9", false },
	{ "  9", false },
	{ "x 9", false },
	{ "0x9", false },
	{ "9x9", false },
	{ "+x9", false },
	{ "-x9", false },
	{ " x9", false },
	{ "xx9", false },
	{ "00+", false },
	{ "90+", false },
	{ "+0+", false },
	{ "-0+", false },
	{ " 0+", false },
	{ "x0+", false },
	{ "09+", false },
	{ "99+", false },
	{ "+9+", false },
	{ "-9+", false },
	{ " 9+", false },
	{ "x9+", false },
	{ "0++", false },
	{ "9++", false },
	{ "+++", false },
	{ "-++", false },
	{ " ++", false },
	{ "x++", false },
	{ "0-+", false },
	{ "9-+", false },
	{ "+-+", false },
	{ "--+", false },
	{ " -+", false },
	{ "x-+", false },
	{ "0 +", false },
	{ "9 +", false },
	{ "+ +", false },
	{ "- +", false },
	{ "  +", false },
	{ "x +", false },
	{ "0x+", false },
	{ "9x+", false },
	{ "+x+", false },
	{ "-x+", false },
	{ " x+", false },
	{ "xx+", false },
	{ "00-", false },
	{ "90-", false },
	{ "+0-", false },
	{ "-0-", false },
	{ " 0-", false },
	{ "x0-", false },
	{ "09-", false },
	{ "99-", false },
	{ "+9-", false },
	{ "-9-", false },
	{ " 9-", false },
	{ "x9-", false },
	{ "0+-", false },
	{ "9+-", false },
	{ "++-", false },
	{ "-+-", false },
	{ " +-", false },
	{ "x+-", false },
	{ "0--", false },
	{ "9--", false },
	{ "+--", false },
	{ "---", false },
	{ " --", false },
	{ "x--", false },
	{ "0 -", false },
	{ "9 -", false },
	{ "+ -", false },
	{ "- -", false },
	{ "  -", false },
	{ "x -", false },
	{ "0x-", false },
	{ "9x-", false },
	{ "+x-", false },
	{ "-x-", false },
	{ " x-", false },
	{ "xx-", false },
	{ "00 ", false },
	{ "90 ", false },
	{ "+0 ", false },
	{ "-0 ", false },
	{ " 0 ", false },
	{ "x0 ", false },
	{ "09 ", false },
	{ "99 ", false },
	{ "+9 ", false },
	{ "-9 ", false },
	{ " 9 ", false },
	{ "x9 ", false },
	{ "0+ ", false },
	{ "9+ ", false },
	{ "++ ", false },
	{ "-+ ", false },
	{ " + ", false },
	{ "x+ ", false },
	{ "0- ", false },
	{ "9- ", false },
	{ "+- ", false },
	{ "-- ", false },
	{ " - ", false },
	{ "x- ", false },
	{ "0  ", false },
	{ "9  ", false },
	{ "+  ", false },
	{ "-  ", false },
	{ "   ", false },
	{ "x  ", false },
	{ "0x ", false },
	{ "9x ", false },
	{ "+x ", false },
	{ "-x ", false },
	{ " x ", false },
	{ "xx ", false },
	{ "00x", false },
	{ "90x", false },
	{ "+0x", false },
	{ "-0x", false },
	{ " 0x", false },
	{ "x0x", false },
	{ "09x", false },
	{ "99x", false },
	{ "+9x", false },
	{ "-9x", false },
	{ " 9x", false },
	{ "x9x", false },
	{ "0+x", false },
	{ "9+x", false },
	{ "++x", false },
	{ "-+x", false },
	{ " +x", false },
	{ "x+x", false },
	{ "0-x", false },
	{ "9-x", false },
	{ "+-x", false },
	{ "--x", false },
	{ " -x", false },
	{ "x-x", false },
	{ "0 x", false },
	{ "9 x", false },
	{ "+ x", false },
	{ "- x", false },
	{ "  x", false },
	{ "x x", false },
	{ "0xx", false },
	{ "9xx", false },
	{ "+xx", false },
	{ "-xx", false },
	{ " xx", false },
	{ "xxx", false },
};

fn void test_lean_othertext_is_decimal_integer() @test
{
	foreach (idx, v : LEAN_OTHERTEXT_DECIMAL_VECS)
	{
		bool got = is_decimal_integer(v.text);
		assert(got == v.expected, "is_decimal_integer vector %d mismatch", idx);
	}
}

struct LeanOtherTextSaturatingVec
{
	String text;
	bool ok;
	long expected;
}

const LeanOtherTextSaturatingVec[*] LEAN_OTHERTEXT_SATURATING_VECS = {
	{ "", false, 0L },
	{ "+", false, 0L },
	{ "-", false, 0L },
	{ "0", true, 0L },
	{ "+0", true, 0L },
	{ "-0", true, 0L },
	{ "-00000000000000000000", true, 0L },
	{ "+0000000000000000000042", true, 42L },
	{ "1", true, 1L },
	{ "-1", true, -1L },
	{ "+1", true, 1L },
	{ "42", true, 42L },
	{ "-42", true, -42L },
	{ "12abc", true, 12L },
	{ "-12abc", true, -12L },
	{ "+12xyz", true, 12L },
	{ "0x10", true, 0L },
	{ "0b11", true, 0L },
	{ "0o77", true, 0L },
	{ "12\x0099", true, 12L },
	{ "-12\x0099", true, -12L },
	{ "\x0012", false, 0L },
	{ " 12", false, 0L },
	{ "\x0912", false, 0L },
	{ "+ 12", false, 0L },
	{ "- 12", false, 0L },
	{ "abc", false, 0L },
	{ "++1", false, 0L },
	{ "--1", false, 0L },
	{ "9223372036854775806", true, 9223372036854775806L },
	{ "9223372036854775807", true, 9223372036854775807L },
	{ "9223372036854775808", true, 9223372036854775807L },
	{ "9223372036854775809", true, 9223372036854775807L },
	{ "+9223372036854775807", true, 9223372036854775807L },
	{ "+9223372036854775808", true, 9223372036854775807L },
	{ "92233720368547758070", true, 9223372036854775807L },
	{ "99999999999999999999", true, 9223372036854775807L },
	{ "000000000000000000009223372036854775807", true, 9223372036854775807L },
	{ "000000000000000000009223372036854775808", true, 9223372036854775807L },
	{ "-9223372036854775807", true, -9223372036854775807L },
	{ "-9223372036854775808", true, (-9223372036854775807L - 1) },
	{ "-9223372036854775809", true, (-9223372036854775807L - 1) },
	{ "-9223372036854775810", true, (-9223372036854775807L - 1) },
	{ "-92233720368547758080", true, (-9223372036854775807L - 1) },
	{ "-99999999999999999999", true, (-9223372036854775807L - 1) },
	{ "-000000000000000000009223372036854775808", true, (-9223372036854775807L - 1) },
	{ "-000000000000000000009223372036854775809", true, (-9223372036854775807L - 1) },
	{ "9223372036854775808abc", true, 9223372036854775807L },
	{ "-9223372036854775809xyz", true, (-9223372036854775807L - 1) },
	{ "-9223372036854775808abc", true, (-9223372036854775807L - 1) },
	{ "1\x80", true, 1L },
	{ "", false, 0L },
	{ "0", true, 0L },
	{ "1", true, 1L },
	{ "9", true, 9L },
	{ "+", false, 0L },
	{ "-", false, 0L },
	{ " ", false, 0L },
	{ "a", false, 0L },
	{ "00", true, 0L },
	{ "10", true, 10L },
	{ "90", true, 90L },
	{ "+0", true, 0L },
	{ "-0", true, 0L },
	{ " 0", false, 0L },
	{ "a0", false, 0L },
	{ "01", true, 1L },
	{ "11", true, 11L },
	{ "91", true, 91L },
	{ "+1", true, 1L },
	{ "-1", true, -1L },
	{ " 1", false, 0L },
	{ "a1", false, 0L },
	{ "09", true, 9L },
	{ "19", true, 19L },
	{ "99", true, 99L },
	{ "+9", true, 9L },
	{ "-9", true, -9L },
	{ " 9", false, 0L },
	{ "a9", false, 0L },
	{ "0+", true, 0L },
	{ "1+", true, 1L },
	{ "9+", true, 9L },
	{ "++", false, 0L },
	{ "-+", false, 0L },
	{ " +", false, 0L },
	{ "a+", false, 0L },
	{ "0-", true, 0L },
	{ "1-", true, 1L },
	{ "9-", true, 9L },
	{ "+-", false, 0L },
	{ "--", false, 0L },
	{ " -", false, 0L },
	{ "a-", false, 0L },
	{ "0 ", true, 0L },
	{ "1 ", true, 1L },
	{ "9 ", true, 9L },
	{ "+ ", false, 0L },
	{ "- ", false, 0L },
	{ "  ", false, 0L },
	{ "a ", false, 0L },
	{ "0a", true, 0L },
	{ "1a", true, 1L },
	{ "9a", true, 9L },
	{ "+a", false, 0L },
	{ "-a", false, 0L },
	{ " a", false, 0L },
	{ "aa", false, 0L },
	{ "000", true, 0L },
	{ "900", true, 900L },
	{ "+00", true, 0L },
	{ "-00", true, 0L },
	{ " 00", false, 0L },
	{ "a00", false, 0L },
	{ "090", true, 90L },
	{ "990", true, 990L },
	{ "+90", true, 90L },
	{ "-90", true, -90L },
	{ " 90", false, 0L },
	{ "a90", false, 0L },
	{ "0+0", true, 0L },
	{ "9+0", true, 9L },
	{ "++0", false, 0L },
	{ "-+0", false, 0L },
	{ " +0", false, 0L },
	{ "a+0", false, 0L },
	{ "0-0", true, 0L },
	{ "9-0", true, 9L },
	{ "+-0", false, 0L },
	{ "--0", false, 0L },
	{ " -0", false, 0L },
	{ "a-0", false, 0L },
	{ "0 0", true, 0L },
	{ "9 0", true, 9L },
	{ "+ 0", false, 0L },
	{ "- 0", false, 0L },
	{ "  0", false, 0L },
	{ "a 0", false, 0L },
	{ "0a0", true, 0L },
	{ "9a0", true, 9L },
	{ "+a0", false, 0L },
	{ "-a0", false, 0L },
	{ " a0", false, 0L },
	{ "aa0", false, 0L },
	{ "009", true, 9L },
	{ "909", true, 909L },
	{ "+09", true, 9L },
	{ "-09", true, -9L },
	{ " 09", false, 0L },
	{ "a09", false, 0L },
	{ "099", true, 99L },
	{ "999", true, 999L },
	{ "+99", true, 99L },
	{ "-99", true, -99L },
	{ " 99", false, 0L },
	{ "a99", false, 0L },
	{ "0+9", true, 0L },
	{ "9+9", true, 9L },
	{ "++9", false, 0L },
	{ "-+9", false, 0L },
	{ " +9", false, 0L },
	{ "a+9", false, 0L },
	{ "0-9", true, 0L },
	{ "9-9", true, 9L },
	{ "+-9", false, 0L },
	{ "--9", false, 0L },
	{ " -9", false, 0L },
	{ "a-9", false, 0L },
	{ "0 9", true, 0L },
	{ "9 9", true, 9L },
	{ "+ 9", false, 0L },
	{ "- 9", false, 0L },
	{ "  9", false, 0L },
	{ "a 9", false, 0L },
	{ "0a9", true, 0L },
	{ "9a9", true, 9L },
	{ "+a9", false, 0L },
	{ "-a9", false, 0L },
	{ " a9", false, 0L },
	{ "aa9", false, 0L },
	{ "00+", true, 0L },
	{ "90+", true, 90L },
	{ "+0+", true, 0L },
	{ "-0+", true, 0L },
	{ " 0+", false, 0L },
	{ "a0+", false, 0L },
	{ "09+", true, 9L },
	{ "99+", true, 99L },
	{ "+9+", true, 9L },
	{ "-9+", true, -9L },
	{ " 9+", false, 0L },
	{ "a9+", false, 0L },
	{ "0++", true, 0L },
	{ "9++", true, 9L },
	{ "+++", false, 0L },
	{ "-++", false, 0L },
	{ " ++", false, 0L },
	{ "a++", false, 0L },
	{ "0-+", true, 0L },
	{ "9-+", true, 9L },
	{ "+-+", false, 0L },
	{ "--+", false, 0L },
	{ " -+", false, 0L },
	{ "a-+", false, 0L },
	{ "0 +", true, 0L },
	{ "9 +", true, 9L },
	{ "+ +", false, 0L },
	{ "- +", false, 0L },
	{ "  +", false, 0L },
	{ "a +", false, 0L },
	{ "0a+", true, 0L },
	{ "9a+", true, 9L },
	{ "+a+", false, 0L },
	{ "-a+", false, 0L },
	{ " a+", false, 0L },
	{ "aa+", false, 0L },
	{ "00-", true, 0L },
	{ "90-", true, 90L },
	{ "+0-", true, 0L },
	{ "-0-", true, 0L },
	{ " 0-", false, 0L },
	{ "a0-", false, 0L },
	{ "09-", true, 9L },
	{ "99-", true, 99L },
	{ "+9-", true, 9L },
	{ "-9-", true, -9L },
	{ " 9-", false, 0L },
	{ "a9-", false, 0L },
	{ "0+-", true, 0L },
	{ "9+-", true, 9L },
	{ "++-", false, 0L },
	{ "-+-", false, 0L },
	{ " +-", false, 0L },
	{ "a+-", false, 0L },
	{ "0--", true, 0L },
	{ "9--", true, 9L },
	{ "+--", false, 0L },
	{ "---", false, 0L },
	{ " --", false, 0L },
	{ "a--", false, 0L },
	{ "0 -", true, 0L },
	{ "9 -", true, 9L },
	{ "+ -", false, 0L },
	{ "- -", false, 0L },
	{ "  -", false, 0L },
	{ "a -", false, 0L },
	{ "0a-", true, 0L },
	{ "9a-", true, 9L },
	{ "+a-", false, 0L },
	{ "-a-", false, 0L },
	{ " a-", false, 0L },
	{ "aa-", false, 0L },
	{ "00 ", true, 0L },
	{ "90 ", true, 90L },
	{ "+0 ", true, 0L },
	{ "-0 ", true, 0L },
	{ " 0 ", false, 0L },
	{ "a0 ", false, 0L },
	{ "09 ", true, 9L },
	{ "99 ", true, 99L },
	{ "+9 ", true, 9L },
	{ "-9 ", true, -9L },
	{ " 9 ", false, 0L },
	{ "a9 ", false, 0L },
	{ "0+ ", true, 0L },
	{ "9+ ", true, 9L },
	{ "++ ", false, 0L },
	{ "-+ ", false, 0L },
	{ " + ", false, 0L },
	{ "a+ ", false, 0L },
	{ "0- ", true, 0L },
	{ "9- ", true, 9L },
	{ "+- ", false, 0L },
	{ "-- ", false, 0L },
	{ " - ", false, 0L },
	{ "a- ", false, 0L },
	{ "0  ", true, 0L },
	{ "9  ", true, 9L },
	{ "+  ", false, 0L },
	{ "-  ", false, 0L },
	{ "   ", false, 0L },
	{ "a  ", false, 0L },
	{ "0a ", true, 0L },
	{ "9a ", true, 9L },
	{ "+a ", false, 0L },
	{ "-a ", false, 0L },
	{ " a ", false, 0L },
	{ "aa ", false, 0L },
	{ "00a", true, 0L },
	{ "90a", true, 90L },
	{ "+0a", true, 0L },
	{ "-0a", true, 0L },
	{ " 0a", false, 0L },
	{ "a0a", false, 0L },
	{ "09a", true, 9L },
	{ "99a", true, 99L },
	{ "+9a", true, 9L },
	{ "-9a", true, -9L },
	{ " 9a", false, 0L },
	{ "a9a", false, 0L },
	{ "0+a", true, 0L },
	{ "9+a", true, 9L },
	{ "++a", false, 0L },
	{ "-+a", false, 0L },
	{ " +a", false, 0L },
	{ "a+a", false, 0L },
	{ "0-a", true, 0L },
	{ "9-a", true, 9L },
	{ "+-a", false, 0L },
	{ "--a", false, 0L },
	{ " -a", false, 0L },
	{ "a-a", false, 0L },
	{ "0 a", true, 0L },
	{ "9 a", true, 9L },
	{ "+ a", false, 0L },
	{ "- a", false, 0L },
	{ "  a", false, 0L },
	{ "a a", false, 0L },
	{ "0aa", true, 0L },
	{ "9aa", true, 9L },
	{ "+aa", false, 0L },
	{ "-aa", false, 0L },
	{ " aa", false, 0L },
	{ "aaa", false, 0L },
};

fn void test_lean_othertext_to_long_saturating() @test
{
	foreach (idx, v : LEAN_OTHERTEXT_SATURATING_VECS)
	{
		long? got = to_long_saturating(v.text);
		if (v.ok)
		{
			if (try val = got)
			{
				assert(val == v.expected, "to_long_saturating vector %d value mismatch: got %d, expected %d", idx, val, v.expected);
			}
			else
			{
				assert(false, "to_long_saturating vector %d expected %d, got error", idx, v.expected);
			}
		}
		else
		{
			if (try val = got)
			{
				assert(false, "to_long_saturating vector %d expected error, got %d", idx, val);
			}
		}
	}
}

struct LeanOtherTextReadIntVec
{
	String text;
	sz start;
	int min_digits;
	int max_digits;
	bool ok;
	int expected;
	sz expected_next;
}

const LeanOtherTextReadIntVec[*] LEAN_OTHERTEXT_READ_INT_VECS = {
	{ "", 0, 0, 0, true, 0, 0 },
	{ "", 0, 0, 2, true, 0, 0 },
	{ "", 0, 1, 2, false, 0, 0 },
	{ "123", -1, 0, 2, false, 0, -1 },
	{ "123", -5, 1, 2, false, 0, -5 },
	{ "123", 3, 0, 2, true, 0, 3 },
	{ "123", 3, 1, 2, false, 0, 3 },
	{ "123", 5, 0, 2, true, 0, 5 },
	{ "123", 5, 1, 2, false, 0, 5 },
	{ "123", 0, 0, 0, true, 0, 0 },
	{ "123", 0, 1, 0, false, 0, 0 },
	{ "123", 0, 0, -1, true, 0, 0 },
	{ "123", 0, -1, 0, true, 0, 0 },
	{ "1234", 0, 3, 2, false, 0, 0 },
	{ "abc", 0, 0, 2, true, 0, 0 },
	{ "abc", 0, -1, 2, true, 0, 0 },
	{ "abc", 0, 1, 2, false, 0, 0 },
	{ "12a34", 0, 1, 5, true, 12, 2 },
	{ "12a34", 3, 1, 5, true, 34, 5 },
	{ "12-34", 0, 1, 5, true, 12, 2 },
	{ "0x10", 0, 1, 4, true, 0, 1 },
	{ "12\x0034", 0, 1, 5, true, 12, 2 },
	{ "12\x0034", 3, 1, 5, true, 34, 5 },
	{ "123456", 0, 1, 2, true, 12, 2 },
	{ "123456", 2, 1, 3, true, 345, 5 },
	{ "0007", 0, 1, 4, true, 7, 4 },
	{ "00000000000000042", 0, 1, 20, true, 42, 17 },
	{ "2147483646", 0, 1, 10, true, 2147483646, 10 },
	{ "2147483647", 0, 1, 10, true, 2147483647, 10 },
	{ "2147483648", 0, 1, 10, false, 0, 0 },
	{ "2147483648", 0, 1, 9, true, 214748364, 9 },
	{ "9999999999", 0, 1, 10, false, 0, 0 },
	{ "00000000002147483647", 0, 1, 20, true, 2147483647, 20 },
	{ "00000000002147483648", 0, 1, 20, false, 0, 0 },
	{ "+12", 0, 1, 4, false, 0, 0 },
	{ "-12", 0, 1, 4, false, 0, 0 },
	{ " 12", 0, 1, 4, false, 0, 0 },
	{ "\x0912", 0, 1, 4, false, 0, 0 },
	{ "2026-11-28", 0, 1, 6, true, 2026, 4 },
	{ "2026-11-28", 5, 1, 2, true, 11, 7 },
	{ "2026-11-28", 8, 1, 2, true, 28, 10 },
	{ "", 0, 0, 2, true, 0, 0 },
	{ "", 0, 1, 2, false, 0, 0 },
	{ "", 0, 2, 4, false, 0, 0 },
	{ "", 1, 0, 2, true, 0, 1 },
	{ "", 1, 1, 2, false, 0, 1 },
	{ "0", 0, 0, 2, true, 0, 1 },
	{ "0", 0, 1, 2, true, 0, 1 },
	{ "0", 0, 2, 4, false, 0, 0 },
	{ "0", 1, 0, 2, true, 0, 1 },
	{ "0", 1, 1, 2, false, 0, 1 },
	{ "9", 0, 0, 2, true, 9, 1 },
	{ "9", 0, 1, 2, true, 9, 1 },
	{ "9", 0, 2, 4, false, 0, 0 },
	{ "9", 1, 0, 2, true, 0, 1 },
	{ "9", 1, 1, 2, false, 0, 1 },
	{ "-", 0, 0, 2, true, 0, 0 },
	{ "-", 0, 1, 2, false, 0, 0 },
	{ "-", 0, 2, 4, false, 0, 0 },
	{ "-", 1, 0, 2, true, 0, 1 },
	{ "-", 1, 1, 2, false, 0, 1 },
	{ "x", 0, 0, 2, true, 0, 0 },
	{ "x", 0, 1, 2, false, 0, 0 },
	{ "x", 0, 2, 4, false, 0, 0 },
	{ "x", 1, 0, 2, true, 0, 1 },
	{ "x", 1, 1, 2, false, 0, 1 },
	{ "00", 0, 0, 2, true, 0, 2 },
	{ "00", 0, 1, 2, true, 0, 2 },
	{ "00", 0, 2, 4, true, 0, 2 },
	{ "00", 1, 0, 2, true, 0, 2 },
	{ "00", 1, 1, 2, true, 0, 2 },
	{ "90", 0, 0, 2, true, 90, 2 },
	{ "90", 0, 1, 2, true, 90, 2 },
	{ "90", 0, 2, 4, true, 90, 2 },
	{ "90", 1, 0, 2, true, 0, 2 },
	{ "90", 1, 1, 2, true, 0, 2 },
	{ "-0", 0, 0, 2, true, 0, 0 },
	{ "-0", 0, 1, 2, false, 0, 0 },
	{ "-0", 0, 2, 4, false, 0, 0 },
	{ "-0", 1, 0, 2, true, 0, 2 },
	{ "-0", 1, 1, 2, true, 0, 2 },
	{ "x0", 0, 0, 2, true, 0, 0 },
	{ "x0", 0, 1, 2, false, 0, 0 },
	{ "x0", 0, 2, 4, false, 0, 0 },
	{ "x0", 1, 0, 2, true, 0, 2 },
	{ "x0", 1, 1, 2, true, 0, 2 },
	{ "09", 0, 0, 2, true, 9, 2 },
	{ "09", 0, 1, 2, true, 9, 2 },
	{ "09", 0, 2, 4, true, 9, 2 },
	{ "09", 1, 0, 2, true, 9, 2 },
	{ "09", 1, 1, 2, true, 9, 2 },
	{ "99", 0, 0, 2, true, 99, 2 },
	{ "99", 0, 1, 2, true, 99, 2 },
	{ "99", 0, 2, 4, true, 99, 2 },
	{ "99", 1, 0, 2, true, 9, 2 },
	{ "99", 1, 1, 2, true, 9, 2 },
	{ "-9", 0, 0, 2, true, 0, 0 },
	{ "-9", 0, 1, 2, false, 0, 0 },
	{ "-9", 0, 2, 4, false, 0, 0 },
	{ "-9", 1, 0, 2, true, 9, 2 },
	{ "-9", 1, 1, 2, true, 9, 2 },
	{ "x9", 0, 0, 2, true, 0, 0 },
	{ "x9", 0, 1, 2, false, 0, 0 },
	{ "x9", 0, 2, 4, false, 0, 0 },
	{ "x9", 1, 0, 2, true, 9, 2 },
	{ "x9", 1, 1, 2, true, 9, 2 },
	{ "0-", 0, 0, 2, true, 0, 1 },
	{ "0-", 0, 1, 2, true, 0, 1 },
	{ "0-", 0, 2, 4, false, 0, 0 },
	{ "0-", 1, 0, 2, true, 0, 1 },
	{ "0-", 1, 1, 2, false, 0, 1 },
	{ "9-", 0, 0, 2, true, 9, 1 },
	{ "9-", 0, 1, 2, true, 9, 1 },
	{ "9-", 0, 2, 4, false, 0, 0 },
	{ "9-", 1, 0, 2, true, 0, 1 },
	{ "9-", 1, 1, 2, false, 0, 1 },
	{ "--", 0, 0, 2, true, 0, 0 },
	{ "--", 0, 1, 2, false, 0, 0 },
	{ "--", 0, 2, 4, false, 0, 0 },
	{ "--", 1, 0, 2, true, 0, 1 },
	{ "--", 1, 1, 2, false, 0, 1 },
	{ "x-", 0, 0, 2, true, 0, 0 },
	{ "x-", 0, 1, 2, false, 0, 0 },
	{ "x-", 0, 2, 4, false, 0, 0 },
	{ "x-", 1, 0, 2, true, 0, 1 },
	{ "x-", 1, 1, 2, false, 0, 1 },
	{ "0x", 0, 0, 2, true, 0, 1 },
	{ "0x", 0, 1, 2, true, 0, 1 },
	{ "0x", 0, 2, 4, false, 0, 0 },
	{ "0x", 1, 0, 2, true, 0, 1 },
	{ "0x", 1, 1, 2, false, 0, 1 },
	{ "9x", 0, 0, 2, true, 9, 1 },
	{ "9x", 0, 1, 2, true, 9, 1 },
	{ "9x", 0, 2, 4, false, 0, 0 },
	{ "9x", 1, 0, 2, true, 0, 1 },
	{ "9x", 1, 1, 2, false, 0, 1 },
	{ "-x", 0, 0, 2, true, 0, 0 },
	{ "-x", 0, 1, 2, false, 0, 0 },
	{ "-x", 0, 2, 4, false, 0, 0 },
	{ "-x", 1, 0, 2, true, 0, 1 },
	{ "-x", 1, 1, 2, false, 0, 1 },
	{ "xx", 0, 0, 2, true, 0, 0 },
	{ "xx", 0, 1, 2, false, 0, 0 },
	{ "xx", 0, 2, 4, false, 0, 0 },
	{ "xx", 1, 0, 2, true, 0, 1 },
	{ "xx", 1, 1, 2, false, 0, 1 },
	{ "000", 0, 1, 2, true, 0, 2 },
	{ "900", 0, 1, 2, true, 90, 2 },
	{ "-00", 0, 1, 2, false, 0, 0 },
	{ "x00", 0, 1, 2, false, 0, 0 },
	{ "090", 0, 1, 2, true, 9, 2 },
	{ "990", 0, 1, 2, true, 99, 2 },
	{ "-90", 0, 1, 2, false, 0, 0 },
	{ "x90", 0, 1, 2, false, 0, 0 },
	{ "0-0", 0, 1, 2, true, 0, 1 },
	{ "9-0", 0, 1, 2, true, 9, 1 },
	{ "--0", 0, 1, 2, false, 0, 0 },
	{ "x-0", 0, 1, 2, false, 0, 0 },
	{ "0x0", 0, 1, 2, true, 0, 1 },
	{ "9x0", 0, 1, 2, true, 9, 1 },
	{ "-x0", 0, 1, 2, false, 0, 0 },
	{ "xx0", 0, 1, 2, false, 0, 0 },
	{ "009", 0, 1, 2, true, 0, 2 },
	{ "909", 0, 1, 2, true, 90, 2 },
	{ "-09", 0, 1, 2, false, 0, 0 },
	{ "x09", 0, 1, 2, false, 0, 0 },
	{ "099", 0, 1, 2, true, 9, 2 },
	{ "999", 0, 1, 2, true, 99, 2 },
	{ "-99", 0, 1, 2, false, 0, 0 },
	{ "x99", 0, 1, 2, false, 0, 0 },
	{ "0-9", 0, 1, 2, true, 0, 1 },
	{ "9-9", 0, 1, 2, true, 9, 1 },
	{ "--9", 0, 1, 2, false, 0, 0 },
	{ "x-9", 0, 1, 2, false, 0, 0 },
	{ "0x9", 0, 1, 2, true, 0, 1 },
	{ "9x9", 0, 1, 2, true, 9, 1 },
	{ "-x9", 0, 1, 2, false, 0, 0 },
	{ "xx9", 0, 1, 2, false, 0, 0 },
	{ "00-", 0, 1, 2, true, 0, 2 },
	{ "90-", 0, 1, 2, true, 90, 2 },
	{ "-0-", 0, 1, 2, false, 0, 0 },
	{ "x0-", 0, 1, 2, false, 0, 0 },
	{ "09-", 0, 1, 2, true, 9, 2 },
	{ "99-", 0, 1, 2, true, 99, 2 },
	{ "-9-", 0, 1, 2, false, 0, 0 },
	{ "x9-", 0, 1, 2, false, 0, 0 },
	{ "0--", 0, 1, 2, true, 0, 1 },
	{ "9--", 0, 1, 2, true, 9, 1 },
	{ "---", 0, 1, 2, false, 0, 0 },
	{ "x--", 0, 1, 2, false, 0, 0 },
	{ "0x-", 0, 1, 2, true, 0, 1 },
	{ "9x-", 0, 1, 2, true, 9, 1 },
	{ "-x-", 0, 1, 2, false, 0, 0 },
	{ "xx-", 0, 1, 2, false, 0, 0 },
	{ "00x", 0, 1, 2, true, 0, 2 },
	{ "90x", 0, 1, 2, true, 90, 2 },
	{ "-0x", 0, 1, 2, false, 0, 0 },
	{ "x0x", 0, 1, 2, false, 0, 0 },
	{ "09x", 0, 1, 2, true, 9, 2 },
	{ "99x", 0, 1, 2, true, 99, 2 },
	{ "-9x", 0, 1, 2, false, 0, 0 },
	{ "x9x", 0, 1, 2, false, 0, 0 },
	{ "0-x", 0, 1, 2, true, 0, 1 },
	{ "9-x", 0, 1, 2, true, 9, 1 },
	{ "--x", 0, 1, 2, false, 0, 0 },
	{ "x-x", 0, 1, 2, false, 0, 0 },
	{ "0xx", 0, 1, 2, true, 0, 1 },
	{ "9xx", 0, 1, 2, true, 9, 1 },
	{ "-xx", 0, 1, 2, false, 0, 0 },
	{ "xxx", 0, 1, 2, false, 0, 0 },
};

fn void test_lean_othertext_read_int() @test
{
	foreach (idx, v : LEAN_OTHERTEXT_READ_INT_VECS)
	{
		sz cursor = v.start;
		int? got = read_int(v.text, &cursor, v.min_digits, v.max_digits);
		if (v.ok)
		{
			if (try val = got)
			{
				assert(val == v.expected, "read_int vector %d value mismatch: got %d, expected %d", idx, val, v.expected);
				assert(cursor == v.expected_next, "read_int vector %d cursor mismatch: got %d, expected %d", idx, cursor, v.expected_next);
			}
			else
			{
				assert(false, "read_int vector %d expected %d, got error", idx, v.expected);
			}
		}
		else
		{
			if (try val = got)
			{
				assert(false, "read_int vector %d expected error, got %d", idx, val);
			}
			assert(cursor == v.start, "read_int vector %d cursor mutated on error: got %d, expected %d", idx, cursor, v.start);
		}
	}
}

struct LeanOtherTextSkipBlanksVec
{
	String text;
	sz start;
	sz expected;
}

const LeanOtherTextSkipBlanksVec[*] LEAN_OTHERTEXT_SKIP_BLANKS_VECS = {
	{ "", 0, 0 },
	{ "", 3, 3 },
	{ "", -1, -1 },
	{ "   ", -5, -5 },
	{ " ", 0, 1 },
	{ "\x09", 0, 1 },
	{ " \x09 \x09 ", 0, 5 },
	{ "\x0a", 0, 0 },
	{ "\x0d", 0, 0 },
	{ "\x0b", 0, 0 },
	{ "\x0c", 0, 0 },
	{ "\x80", 0, 0 },
	{ "\xff", 0, 0 },
	{ "\x80 ", 0, 0 },
	{ "\xff\x09", 0, 0 },
	{ "  abc", 0, 2 },
	{ "  abc", 1, 2 },
	{ "  abc", 2, 2 },
	{ "\x09\x09abc", 0, 2 },
	{ " \x09\x0aabc", 0, 2 },
	{ "abc   ", 0, 0 },
	{ "abc   ", 3, 6 },
	{ "abc   ", 6, 6 },
	{ "abc   ", 10, 10 },
	{ "\x00 \x09", 0, 0 },
	{ " \x09\x00 ", 0, 2 },
	{ " \x09\x00 ", 1, 2 },
	{ " \x09\x00 ", 2, 2 },
	{ "", 0, 0 },
	{ "", 1, 1 },
	{ " ", 0, 1 },
	{ " ", 1, 1 },
	{ "\x09", 0, 1 },
	{ "\x09", 1, 1 },
	{ "\x0a", 0, 0 },
	{ "\x0a", 1, 1 },
	{ "a", 0, 0 },
	{ "a", 1, 1 },
	{ "  ", 0, 2 },
	{ "  ", 1, 2 },
	{ "\x09 ", 0, 2 },
	{ "\x09 ", 1, 2 },
	{ "\x0a ", 0, 0 },
	{ "\x0a ", 1, 2 },
	{ "a ", 0, 0 },
	{ "a ", 1, 2 },
	{ " \x09", 0, 2 },
	{ " \x09", 1, 2 },
	{ "\x09\x09", 0, 2 },
	{ "\x09\x09", 1, 2 },
	{ "\x0a\x09", 0, 0 },
	{ "\x0a\x09", 1, 2 },
	{ "a\x09", 0, 0 },
	{ "a\x09", 1, 2 },
	{ " \x0a", 0, 1 },
	{ " \x0a", 1, 1 },
	{ "\x09\x0a", 0, 1 },
	{ "\x09\x0a", 1, 1 },
	{ "\x0a\x0a", 0, 0 },
	{ "\x0a\x0a", 1, 1 },
	{ "a\x0a", 0, 0 },
	{ "a\x0a", 1, 1 },
	{ " a", 0, 1 },
	{ " a", 1, 1 },
	{ "\x09a", 0, 1 },
	{ "\x09a", 1, 1 },
	{ "\x0aa", 0, 0 },
	{ "\x0aa", 1, 1 },
	{ "aa", 0, 0 },
	{ "aa", 1, 1 },
	{ "   ", 0, 3 },
	{ "   ", 1, 3 },
	{ "\x09  ", 0, 3 },
	{ "\x09  ", 1, 3 },
	{ "\x0a  ", 0, 0 },
	{ "\x0a  ", 1, 3 },
	{ "a  ", 0, 0 },
	{ "a  ", 1, 3 },
	{ " \x09 ", 0, 3 },
	{ " \x09 ", 1, 3 },
	{ "\x09\x09 ", 0, 3 },
	{ "\x09\x09 ", 1, 3 },
	{ "\x0a\x09 ", 0, 0 },
	{ "\x0a\x09 ", 1, 3 },
	{ "a\x09 ", 0, 0 },
	{ "a\x09 ", 1, 3 },
	{ " \x0a ", 0, 1 },
	{ " \x0a ", 1, 1 },
	{ "\x09\x0a ", 0, 1 },
	{ "\x09\x0a ", 1, 1 },
	{ "\x0a\x0a ", 0, 0 },
	{ "\x0a\x0a ", 1, 1 },
	{ "a\x0a ", 0, 0 },
	{ "a\x0a ", 1, 1 },
	{ " a ", 0, 1 },
	{ " a ", 1, 1 },
	{ "\x09a ", 0, 1 },
	{ "\x09a ", 1, 1 },
	{ "\x0aa ", 0, 0 },
	{ "\x0aa ", 1, 1 },
	{ "aa ", 0, 0 },
	{ "aa ", 1, 1 },
	{ "  \x09", 0, 3 },
	{ "  \x09", 1, 3 },
	{ "\x09 \x09", 0, 3 },
	{ "\x09 \x09", 1, 3 },
	{ "\x0a \x09", 0, 0 },
	{ "\x0a \x09", 1, 3 },
	{ "a \x09", 0, 0 },
	{ "a \x09", 1, 3 },
	{ " \x09\x09", 0, 3 },
	{ " \x09\x09", 1, 3 },
	{ "\x09\x09\x09", 0, 3 },
	{ "\x09\x09\x09", 1, 3 },
	{ "\x0a\x09\x09", 0, 0 },
	{ "\x0a\x09\x09", 1, 3 },
	{ "a\x09\x09", 0, 0 },
	{ "a\x09\x09", 1, 3 },
	{ " \x0a\x09", 0, 1 },
	{ " \x0a\x09", 1, 1 },
	{ "\x09\x0a\x09", 0, 1 },
	{ "\x09\x0a\x09", 1, 1 },
	{ "\x0a\x0a\x09", 0, 0 },
	{ "\x0a\x0a\x09", 1, 1 },
	{ "a\x0a\x09", 0, 0 },
	{ "a\x0a\x09", 1, 1 },
	{ " a\x09", 0, 1 },
	{ " a\x09", 1, 1 },
	{ "\x09a\x09", 0, 1 },
	{ "\x09a\x09", 1, 1 },
	{ "\x0aa\x09", 0, 0 },
	{ "\x0aa\x09", 1, 1 },
	{ "aa\x09", 0, 0 },
	{ "aa\x09", 1, 1 },
	{ "  \x0a", 0, 2 },
	{ "  \x0a", 1, 2 },
	{ "\x09 \x0a", 0, 2 },
	{ "\x09 \x0a", 1, 2 },
	{ "\x0a \x0a", 0, 0 },
	{ "\x0a \x0a", 1, 2 },
	{ "a \x0a", 0, 0 },
	{ "a \x0a", 1, 2 },
	{ " \x09\x0a", 0, 2 },
	{ " \x09\x0a", 1, 2 },
	{ "\x09\x09\x0a", 0, 2 },
	{ "\x09\x09\x0a", 1, 2 },
	{ "\x0a\x09\x0a", 0, 0 },
	{ "\x0a\x09\x0a", 1, 2 },
	{ "a\x09\x0a", 0, 0 },
	{ "a\x09\x0a", 1, 2 },
	{ " \x0a\x0a", 0, 1 },
	{ " \x0a\x0a", 1, 1 },
	{ "\x09\x0a\x0a", 0, 1 },
	{ "\x09\x0a\x0a", 1, 1 },
	{ "\x0a\x0a\x0a", 0, 0 },
	{ "\x0a\x0a\x0a", 1, 1 },
	{ "a\x0a\x0a", 0, 0 },
	{ "a\x0a\x0a", 1, 1 },
	{ " a\x0a", 0, 1 },
	{ " a\x0a", 1, 1 },
	{ "\x09a\x0a", 0, 1 },
	{ "\x09a\x0a", 1, 1 },
	{ "\x0aa\x0a", 0, 0 },
	{ "\x0aa\x0a", 1, 1 },
	{ "aa\x0a", 0, 0 },
	{ "aa\x0a", 1, 1 },
	{ "  a", 0, 2 },
	{ "  a", 1, 2 },
	{ "\x09 a", 0, 2 },
	{ "\x09 a", 1, 2 },
	{ "\x0a a", 0, 0 },
	{ "\x0a a", 1, 2 },
	{ "a a", 0, 0 },
	{ "a a", 1, 2 },
	{ " \x09a", 0, 2 },
	{ " \x09a", 1, 2 },
	{ "\x09\x09a", 0, 2 },
	{ "\x09\x09a", 1, 2 },
	{ "\x0a\x09a", 0, 0 },
	{ "\x0a\x09a", 1, 2 },
	{ "a\x09a", 0, 0 },
	{ "a\x09a", 1, 2 },
	{ " \x0aa", 0, 1 },
	{ " \x0aa", 1, 1 },
	{ "\x09\x0aa", 0, 1 },
	{ "\x09\x0aa", 1, 1 },
	{ "\x0a\x0aa", 0, 0 },
	{ "\x0a\x0aa", 1, 1 },
	{ "a\x0aa", 0, 0 },
	{ "a\x0aa", 1, 1 },
	{ " aa", 0, 1 },
	{ " aa", 1, 1 },
	{ "\x09aa", 0, 1 },
	{ "\x09aa", 1, 1 },
	{ "\x0aaa", 0, 0 },
	{ "\x0aaa", 1, 1 },
	{ "aaa", 0, 0 },
	{ "aaa", 1, 1 },
};

fn void test_lean_othertext_skip_blanks() @test
{
	foreach (idx, v : LEAN_OTHERTEXT_SKIP_BLANKS_VECS)
	{
		sz got = skip_blanks{String}(v.text, v.start);
		assert(got == v.expected, "skip_blanks vector %d mismatch: got %d, expected %d", idx, got, v.expected);
	}
}

struct LeanOtherTextConvertBoolVec
{
	String raw;
	bool is_null;
	bool expected;
}

const LeanOtherTextConvertBoolVec[*] LEAN_OTHERTEXT_CONVERT_BOOL_VECS = {
	{ "", false, false },
	{ "", true, false },
	{ "0", false, false },
	{ "0", true, false },
	{ "1", false, true },
	{ "1", true, false },
	{ "t", false, true },
	{ "t", true, false },
	{ "f", false, false },
	{ "f", true, false },
	{ "true", false, true },
	{ "true", true, false },
	{ "false", false, false },
	{ "false", true, false },
	{ "TRUE", false, false },
	{ "TRUE", true, false },
	{ "T", false, false },
	{ "T", true, false },
	{ "True", false, false },
	{ "True", true, false },
	{ "yes", false, false },
	{ "yes", true, false },
	{ "on", false, false },
	{ "on", true, false },
	{ " 1", false, false },
	{ " 1", true, false },
	{ "1 ", false, false },
	{ "1 ", true, false },
	{ "t ", false, false },
	{ "t ", true, false },
	{ " true", false, false },
	{ " true", true, false },
	{ "true\x00", false, false },
	{ "true\x00", true, false },
	{ "\x00", false, false },
	{ "\x00", true, false },
	{ "2", false, false },
	{ "2", true, false },
	{ "-1", false, false },
	{ "-1", true, false },
	{ "true ", false, false },
	{ "true ", true, false },
	{ "true1", false, false },
	{ "true1", true, false },
	{ "1true", false, false },
	{ "1true", true, false },
	{ "tr", false, false },
	{ "tr", true, false },
	{ "tru", false, false },
	{ "tru", true, false },
	{ "false ", false, false },
	{ "false ", true, false },
	{ "\x0a1", false, false },
	{ "\x0a1", true, false },
	{ "\x091", false, false },
	{ "\x091", true, false },
	{ "t\x00", false, false },
	{ "t\x00", true, false },
	{ "\x001", false, false },
	{ "\x001", true, false },
	{ "\xff", false, false },
	{ "\xff", true, false },
	{ "", false, false },
	{ "", true, false },
	{ "1", false, true },
	{ "1", true, false },
	{ "t", false, true },
	{ "t", true, false },
	{ " ", false, false },
	{ " ", true, false },
	{ "0", false, false },
	{ "0", true, false },
	{ "11", false, false },
	{ "11", true, false },
	{ "t1", false, false },
	{ "t1", true, false },
	{ " 1", false, false },
	{ " 1", true, false },
	{ "01", false, false },
	{ "01", true, false },
	{ "1t", false, false },
	{ "1t", true, false },
	{ "tt", false, false },
	{ "tt", true, false },
	{ " t", false, false },
	{ " t", true, false },
	{ "0t", false, false },
	{ "0t", true, false },
	{ "1 ", false, false },
	{ "1 ", true, false },
	{ "t ", false, false },
	{ "t ", true, false },
	{ "  ", false, false },
	{ "  ", true, false },
	{ "0 ", false, false },
	{ "0 ", true, false },
	{ "10", false, false },
	{ "10", true, false },
	{ "t0", false, false },
	{ "t0", true, false },
	{ " 0", false, false },
	{ " 0", true, false },
	{ "00", false, false },
	{ "00", true, false },
};

fn void test_lean_othertext_convert_bool() @test
{
	foreach (idx, v : LEAN_OTHERTEXT_CONVERT_BOOL_VECS)
	{
		bool out = !v.expected;
		if (catch err = convert_value(v.raw, v.is_null, &out))
		{
			assert(false, "convert_value(bool) vector %d failed: %s", idx, err);
		}
		assert(out == v.expected, "convert_value(bool) vector %d mismatch", idx);
	}
}

struct LeanOtherTextConvertLongVec
{
	String raw;
	bool is_null;
	bool ok;
	long expected;
}

const LeanOtherTextConvertLongVec[*] LEAN_OTHERTEXT_CONVERT_LONG_VECS = {
	{ "", false, false, 0L },
	{ "", true, true, 0L },
	{ "+", false, false, 0L },
	{ "+", true, true, 0L },
	{ "-", false, false, 0L },
	{ "-", true, true, 0L },
	{ "0", false, true, 0L },
	{ "0", true, true, 0L },
	{ "+0", false, true, 0L },
	{ "+0", true, true, 0L },
	{ "-0", false, true, 0L },
	{ "-0", true, true, 0L },
	{ "42", false, true, 42L },
	{ "42", true, true, 0L },
	{ "+42", false, true, 42L },
	{ "+42", true, true, 0L },
	{ "-42", false, true, -42L },
	{ "-42", true, true, 0L },
	{ " 42", false, false, 0L },
	{ " 42", true, true, 0L },
	{ "42 ", false, false, 0L },
	{ "42 ", true, true, 0L },
	{ "\x0942", false, false, 0L },
	{ "\x0942", true, true, 0L },
	{ "0x10", false, false, 0L },
	{ "0x10", true, true, 0L },
	{ "0b10", false, false, 0L },
	{ "0b10", true, true, 0L },
	{ "0o10", false, false, 0L },
	{ "0o10", true, true, 0L },
	{ "12abc", false, false, 0L },
	{ "12abc", true, true, 0L },
	{ "1\x002", false, false, 0L },
	{ "1\x002", true, true, 0L },
	{ "9223372036854775807", false, true, 9223372036854775807L },
	{ "9223372036854775807", true, true, 0L },
	{ "-9223372036854775808", false, true, (-9223372036854775807L - 1) },
	{ "-9223372036854775808", true, true, 0L },
	{ "9223372036854775808", false, false, 0L },
	{ "9223372036854775808", true, true, 0L },
	{ "-9223372036854775809", false, false, 0L },
	{ "-9223372036854775809", true, true, 0L },
	{ "99999999999999999999", false, false, 0L },
	{ "99999999999999999999", true, true, 0L },
	{ "garbage", false, false, 0L },
	{ "garbage", true, true, 0L },
	{ "000000000000000000009223372036854775807", false, true, 9223372036854775807L },
	{ "000000000000000000009223372036854775807", true, true, 0L },
	{ "-000000000000000000009223372036854775808", false, true, (-9223372036854775807L - 1) },
	{ "-000000000000000000009223372036854775808", true, true, 0L },
	{ "+9223372036854775807", false, true, 9223372036854775807L },
	{ "+9223372036854775807", true, true, 0L },
	{ "+9223372036854775808", false, false, 0L },
	{ "+9223372036854775808", true, true, 0L },
	{ "9223372036854775810", false, false, 0L },
	{ "9223372036854775810", true, true, 0L },
	{ "-9223372036854775810", false, false, 0L },
	{ "-9223372036854775810", true, true, 0L },
	{ "18446744073709551615", false, false, 0L },
	{ "18446744073709551615", true, true, 0L },
	{ "++1", false, false, 0L },
	{ "++1", true, true, 0L },
	{ "--1", false, false, 0L },
	{ "--1", true, true, 0L },
	{ "1.0", false, false, 0L },
	{ "1.0", true, true, 0L },
	{ "1\x0a", false, false, 0L },
	{ "1\x0a", true, true, 0L },
	{ "\x0b1", false, false, 0L },
	{ "\x0b1", true, true, 0L },
	{ "\xff", false, false, 0L },
	{ "\xff", true, true, 0L },
	{ "\x001", false, false, 0L },
	{ "\x001", true, true, 0L },
	{ "1\x00", false, false, 0L },
	{ "1\x00", true, true, 0L },
	{ "", false, false, 0L },
	{ "0", false, true, 0L },
	{ "9", false, true, 9L },
	{ "+", false, false, 0L },
	{ "-", false, false, 0L },
	{ " ", false, false, 0L },
	{ "x", false, false, 0L },
	{ "00", false, true, 0L },
	{ "90", false, true, 90L },
	{ "+0", false, true, 0L },
	{ "-0", false, true, 0L },
	{ " 0", false, false, 0L },
	{ "x0", false, false, 0L },
	{ "09", false, true, 9L },
	{ "99", false, true, 99L },
	{ "+9", false, true, 9L },
	{ "-9", false, true, -9L },
	{ " 9", false, false, 0L },
	{ "x9", false, false, 0L },
	{ "0+", false, false, 0L },
	{ "9+", false, false, 0L },
	{ "++", false, false, 0L },
	{ "-+", false, false, 0L },
	{ " +", false, false, 0L },
	{ "x+", false, false, 0L },
	{ "0-", false, false, 0L },
	{ "9-", false, false, 0L },
	{ "+-", false, false, 0L },
	{ "--", false, false, 0L },
	{ " -", false, false, 0L },
	{ "x-", false, false, 0L },
	{ "0 ", false, false, 0L },
	{ "9 ", false, false, 0L },
	{ "+ ", false, false, 0L },
	{ "- ", false, false, 0L },
	{ "  ", false, false, 0L },
	{ "x ", false, false, 0L },
	{ "0x", false, false, 0L },
	{ "9x", false, false, 0L },
	{ "+x", false, false, 0L },
	{ "-x", false, false, 0L },
	{ " x", false, false, 0L },
	{ "xx", false, false, 0L },
};

fn void test_lean_othertext_convert_long() @test
{
	foreach (idx, v : LEAN_OTHERTEXT_CONVERT_LONG_VECS)
	{
		long out = -1;
		if (v.ok)
		{
			if (catch err = convert_value(v.raw, v.is_null, &out))
			{
				assert(false, "convert_value(long) vector %d expected %d, got %s", idx, v.expected, err);
			}
			assert(out == v.expected, "convert_value(long) vector %d mismatch: got %d, expected %d", idx, out, v.expected);
		}
		else
		{
			if (catch convert_value(v.raw, v.is_null, &out))
			{
				assert(out == -1, "convert_value(long) vector %d mutated output on error", idx);
			}
			else
			{
				assert(false, "convert_value(long) vector %d expected error, got %d", idx, out);
			}
		}
	}
}

struct LeanOtherTextCharVec
{
	String raw;
	bool is_null;
	bool ok;
	char expected;
}

const LeanOtherTextCharVec[*] LEAN_OTHERTEXT_CHAR_VECS = {
	{ "0", false, true, 0 },
	{ "0", true, true, 0 },
	{ "-0", false, false, 0 },
	{ "-0", true, true, 0 },
	{ "-1", false, false, 0 },
	{ "-1", true, true, 0 },
	{ "255", false, true, 255 },
	{ "255", true, true, 0 },
	{ "256", false, false, 0 },
	{ "256", true, true, 0 },
	{ "000255", false, true, 255 },
	{ "000255", true, true, 0 },
	{ "0x10", false, false, 0 },
	{ "0x10", true, true, 0 },
	{ " 1", false, false, 0 },
	{ " 1", true, true, 0 },
	{ "", false, false, 0 },
	{ "", true, true, 0 },
};

fn void test_lean_othertext_convert_char() @test
{
	char sentinel = 99;
	foreach (idx, v : LEAN_OTHERTEXT_CHAR_VECS)
	{
		char out = sentinel;
		if (v.ok)
		{
			if (catch err = convert_value(v.raw, v.is_null, &out))
			{
				assert(false, "convert_value(char) vector %d failed: %s", idx, err);
			}
			assert(out == v.expected, "convert_value(char) vector %d mismatch", idx);
		}
		else
		{
			if (catch convert_value(v.raw, v.is_null, &out))
			{
				assert(out == sentinel, "convert_value(char) vector %d mutated output on error", idx);
			}
			else
			{
				assert(false, "convert_value(char) vector %d expected error", idx);
			}
		}
	}
}

struct LeanOtherTextIcharVec
{
	String raw;
	bool is_null;
	bool ok;
	ichar expected;
}

const LeanOtherTextIcharVec[*] LEAN_OTHERTEXT_ICHAR_VECS = {
	{ "0", false, true, (ichar)(0) },
	{ "0", true, true, (ichar)(0) },
	{ "-0", false, true, (ichar)(0) },
	{ "-0", true, true, (ichar)(0) },
	{ "-128", false, true, (ichar)(-128) },
	{ "-128", true, true, (ichar)(0) },
	{ "127", false, true, (ichar)(127) },
	{ "127", true, true, (ichar)(0) },
	{ "128", false, false, (ichar)(0) },
	{ "128", true, true, (ichar)(0) },
	{ "-129", false, false, (ichar)(0) },
	{ "-129", true, true, (ichar)(0) },
	{ "+127", false, true, (ichar)(127) },
	{ "+127", true, true, (ichar)(0) },
	{ "0x10", false, false, (ichar)(0) },
	{ "0x10", true, true, (ichar)(0) },
	{ "abc", false, false, (ichar)(0) },
	{ "abc", true, true, (ichar)(0) },
};

fn void test_lean_othertext_convert_ichar() @test
{
	ichar sentinel = (ichar)(99);
	foreach (idx, v : LEAN_OTHERTEXT_ICHAR_VECS)
	{
		ichar out = sentinel;
		if (v.ok)
		{
			if (catch err = convert_value(v.raw, v.is_null, &out))
			{
				assert(false, "convert_value(ichar) vector %d failed: %s", idx, err);
			}
			assert(out == v.expected, "convert_value(ichar) vector %d mismatch", idx);
		}
		else
		{
			if (catch convert_value(v.raw, v.is_null, &out))
			{
				assert(out == sentinel, "convert_value(ichar) vector %d mutated output on error", idx);
			}
			else
			{
				assert(false, "convert_value(ichar) vector %d expected error", idx);
			}
		}
	}
}

struct LeanOtherTextShortVec
{
	String raw;
	bool is_null;
	bool ok;
	short expected;
}

const LeanOtherTextShortVec[*] LEAN_OTHERTEXT_SHORT_VECS = {
	{ "0", false, true, (short)(0) },
	{ "0", true, true, (short)(0) },
	{ "-0", false, true, (short)(0) },
	{ "-0", true, true, (short)(0) },
	{ "-32768", false, true, (short)(-32768) },
	{ "-32768", true, true, (short)(0) },
	{ "32767", false, true, (short)(32767) },
	{ "32767", true, true, (short)(0) },
	{ "32768", false, false, (short)(0) },
	{ "32768", true, true, (short)(0) },
	{ "-32769", false, false, (short)(0) },
	{ "-32769", true, true, (short)(0) },
	{ "+32767", false, true, (short)(32767) },
	{ "+32767", true, true, (short)(0) },
	{ " 5", false, false, (short)(0) },
	{ " 5", true, true, (short)(0) },
	{ "", false, false, (short)(0) },
	{ "", true, true, (short)(0) },
};

fn void test_lean_othertext_convert_short() @test
{
	short sentinel = (short)(99);
	foreach (idx, v : LEAN_OTHERTEXT_SHORT_VECS)
	{
		short out = sentinel;
		if (v.ok)
		{
			if (catch err = convert_value(v.raw, v.is_null, &out))
			{
				assert(false, "convert_value(short) vector %d failed: %s", idx, err);
			}
			assert(out == v.expected, "convert_value(short) vector %d mismatch", idx);
		}
		else
		{
			if (catch convert_value(v.raw, v.is_null, &out))
			{
				assert(out == sentinel, "convert_value(short) vector %d mutated output on error", idx);
			}
			else
			{
				assert(false, "convert_value(short) vector %d expected error", idx);
			}
		}
	}
}

struct LeanOtherTextUshortVec
{
	String raw;
	bool is_null;
	bool ok;
	ushort expected;
}

const LeanOtherTextUshortVec[*] LEAN_OTHERTEXT_USHORT_VECS = {
	{ "0", false, true, (ushort)(0) },
	{ "0", true, true, (ushort)(0) },
	{ "-0", false, false, (ushort)(0) },
	{ "-0", true, true, (ushort)(0) },
	{ "-1", false, false, (ushort)(0) },
	{ "-1", true, true, (ushort)(0) },
	{ "65535", false, true, (ushort)(65535) },
	{ "65535", true, true, (ushort)(0) },
	{ "65536", false, false, (ushort)(0) },
	{ "65536", true, true, (ushort)(0) },
	{ "+65535", false, true, (ushort)(65535) },
	{ "+65535", true, true, (ushort)(0) },
	{ "0x10", false, false, (ushort)(0) },
	{ "0x10", true, true, (ushort)(0) },
	{ "1.0", false, false, (ushort)(0) },
	{ "1.0", true, true, (ushort)(0) },
};

fn void test_lean_othertext_convert_ushort() @test
{
	ushort sentinel = (ushort)(99);
	foreach (idx, v : LEAN_OTHERTEXT_USHORT_VECS)
	{
		ushort out = sentinel;
		if (v.ok)
		{
			if (catch err = convert_value(v.raw, v.is_null, &out))
			{
				assert(false, "convert_value(ushort) vector %d failed: %s", idx, err);
			}
			assert(out == v.expected, "convert_value(ushort) vector %d mismatch", idx);
		}
		else
		{
			if (catch convert_value(v.raw, v.is_null, &out))
			{
				assert(out == sentinel, "convert_value(ushort) vector %d mutated output on error", idx);
			}
			else
			{
				assert(false, "convert_value(ushort) vector %d expected error", idx);
			}
		}
	}
}

struct LeanOtherTextIntVec
{
	String raw;
	bool is_null;
	bool ok;
	int expected;
}

const LeanOtherTextIntVec[*] LEAN_OTHERTEXT_INT_VECS = {
	{ "0", false, true, 0 },
	{ "0", true, true, 0 },
	{ "-0", false, true, 0 },
	{ "-0", true, true, 0 },
	{ "-2147483648", false, true, (-2147483647 - 1) },
	{ "-2147483648", true, true, 0 },
	{ "2147483647", false, true, 2147483647 },
	{ "2147483647", true, true, 0 },
	{ "2147483648", false, false, 0 },
	{ "2147483648", true, true, 0 },
	{ "-2147483649", false, false, 0 },
	{ "-2147483649", true, true, 0 },
	{ "0000002147483647", false, true, 2147483647 },
	{ "0000002147483647", true, true, 0 },
	{ "0x10", false, false, 0 },
	{ "0x10", true, true, 0 },
	{ " 42", false, false, 0 },
	{ " 42", true, true, 0 },
};

fn void test_lean_othertext_convert_int() @test
{
	int sentinel = 99;
	foreach (idx, v : LEAN_OTHERTEXT_INT_VECS)
	{
		int out = sentinel;
		if (v.ok)
		{
			if (catch err = convert_value(v.raw, v.is_null, &out))
			{
				assert(false, "convert_value(int) vector %d failed: %s", idx, err);
			}
			assert(out == v.expected, "convert_value(int) vector %d mismatch", idx);
		}
		else
		{
			if (catch convert_value(v.raw, v.is_null, &out))
			{
				assert(out == sentinel, "convert_value(int) vector %d mutated output on error", idx);
			}
			else
			{
				assert(false, "convert_value(int) vector %d expected error", idx);
			}
		}
	}
}

struct LeanOtherTextUintVec
{
	String raw;
	bool is_null;
	bool ok;
	uint expected;
}

const LeanOtherTextUintVec[*] LEAN_OTHERTEXT_UINT_VECS = {
	{ "0", false, true, 0U },
	{ "0", true, true, 0U },
	{ "-0", false, false, 0U },
	{ "-0", true, true, 0U },
	{ "-1", false, false, 0U },
	{ "-1", true, true, 0U },
	{ "4294967295", false, true, 4294967295U },
	{ "4294967295", true, true, 0U },
	{ "4294967296", false, false, 0U },
	{ "4294967296", true, true, 0U },
	{ "+4294967295", false, true, 4294967295U },
	{ "+4294967295", true, true, 0U },
	{ "0x10", false, false, 0U },
	{ "0x10", true, true, 0U },
	{ "", false, false, 0U },
	{ "", true, true, 0U },
};

fn void test_lean_othertext_convert_uint() @test
{
	uint sentinel = 99U;
	foreach (idx, v : LEAN_OTHERTEXT_UINT_VECS)
	{
		uint out = sentinel;
		if (v.ok)
		{
			if (catch err = convert_value(v.raw, v.is_null, &out))
			{
				assert(false, "convert_value(uint) vector %d failed: %s", idx, err);
			}
			assert(out == v.expected, "convert_value(uint) vector %d mismatch", idx);
		}
		else
		{
			if (catch convert_value(v.raw, v.is_null, &out))
			{
				assert(out == sentinel, "convert_value(uint) vector %d mutated output on error", idx);
			}
			else
			{
				assert(false, "convert_value(uint) vector %d expected error", idx);
			}
		}
	}
}

struct LeanOtherTextUlongVec
{
	String raw;
	bool is_null;
	bool ok;
	ulong expected;
}

const LeanOtherTextUlongVec[*] LEAN_OTHERTEXT_ULONG_VECS = {
	{ "0", false, true, 0UL },
	{ "0", true, true, 0UL },
	{ "-0", false, false, 0UL },
	{ "-0", true, true, 0UL },
	{ "-1", false, false, 0UL },
	{ "-1", true, true, 0UL },
	{ "18446744073709551615", false, true, 18446744073709551615UL },
	{ "18446744073709551615", true, true, 0UL },
	{ "18446744073709551616", false, false, 0UL },
	{ "18446744073709551616", true, true, 0UL },
	{ "+18446744073709551615", false, true, 18446744073709551615UL },
	{ "+18446744073709551615", true, true, 0UL },
	{ "0x10", false, false, 0UL },
	{ "0x10", true, true, 0UL },
	{ "bad", false, false, 0UL },
	{ "bad", true, true, 0UL },
};

fn void test_lean_othertext_convert_ulong() @test
{
	ulong sentinel = 99UL;
	foreach (idx, v : LEAN_OTHERTEXT_ULONG_VECS)
	{
		ulong out = sentinel;
		if (v.ok)
		{
			if (catch err = convert_value(v.raw, v.is_null, &out))
			{
				assert(false, "convert_value(ulong) vector %d failed: %s", idx, err);
			}
			assert(out == v.expected, "convert_value(ulong) vector %d mismatch", idx);
		}
		else
		{
			if (catch convert_value(v.raw, v.is_null, &out))
			{
				assert(out == sentinel, "convert_value(ulong) vector %d mutated output on error", idx);
			}
			else
			{
				assert(false, "convert_value(ulong) vector %d expected error", idx);
			}
		}
	}
}

struct LeanOtherTextInt128Vec
{
	String raw;
	bool is_null;
	bool ok;
	int128 expected;
}

const LeanOtherTextInt128Vec[*] LEAN_OTHERTEXT_INT128_VECS = {
	{ "0", false, true, ((int128)0L * ((int128)1 << 64) + (int128)0UL) },
	{ "0", true, true, ((int128)0L * ((int128)1 << 64) + (int128)0UL) },
	{ "-0", false, true, ((int128)0L * ((int128)1 << 64) + (int128)0UL) },
	{ "-0", true, true, ((int128)0L * ((int128)1 << 64) + (int128)0UL) },
	{ "-170141183460469231731687303715884105728", false, true, int128::min },
	{ "-170141183460469231731687303715884105728", true, true, ((int128)0L * ((int128)1 << 64) + (int128)0UL) },
	{ "170141183460469231731687303715884105727", false, true, int128::max },
	{ "170141183460469231731687303715884105727", true, true, ((int128)0L * ((int128)1 << 64) + (int128)0UL) },
	{ "170141183460469231731687303715884105728", false, false, ((int128)0L * ((int128)1 << 64) + (int128)0UL) },
	{ "170141183460469231731687303715884105728", true, true, ((int128)0L * ((int128)1 << 64) + (int128)0UL) },
	{ "-170141183460469231731687303715884105729", false, false, ((int128)0L * ((int128)1 << 64) + (int128)0UL) },
	{ "-170141183460469231731687303715884105729", true, true, ((int128)0L * ((int128)1 << 64) + (int128)0UL) },
	{ "9223372036854775808", false, true, ((int128)0L * ((int128)1 << 64) + (int128)9223372036854775808UL) },
	{ "9223372036854775808", true, true, ((int128)0L * ((int128)1 << 64) + (int128)0UL) },
	{ "-9223372036854775809", false, true, ((int128)-1L * ((int128)1 << 64) + (int128)9223372036854775807UL) },
	{ "-9223372036854775809", true, true, ((int128)0L * ((int128)1 << 64) + (int128)0UL) },
	{ "0x10", false, false, ((int128)0L * ((int128)1 << 64) + (int128)0UL) },
	{ "0x10", true, true, ((int128)0L * ((int128)1 << 64) + (int128)0UL) },
	{ "", false, false, ((int128)0L * ((int128)1 << 64) + (int128)0UL) },
	{ "", true, true, ((int128)0L * ((int128)1 << 64) + (int128)0UL) },
};

fn void test_lean_othertext_convert_int128() @test
{
	int128 sentinel = ((int128)0L * ((int128)1 << 64) + (int128)99UL);
	foreach (idx, v : LEAN_OTHERTEXT_INT128_VECS)
	{
		int128 out = sentinel;
		if (v.ok)
		{
			if (catch err = convert_value(v.raw, v.is_null, &out))
			{
				assert(false, "convert_value(int128) vector %d failed: %s", idx, err);
			}
			assert(out == v.expected, "convert_value(int128) vector %d mismatch", idx);
		}
		else
		{
			if (catch convert_value(v.raw, v.is_null, &out))
			{
				assert(out == sentinel, "convert_value(int128) vector %d mutated output on error", idx);
			}
			else
			{
				assert(false, "convert_value(int128) vector %d expected error", idx);
			}
		}
	}
}

struct LeanOtherTextUint128Vec
{
	String raw;
	bool is_null;
	bool ok;
	uint128 expected;
}

const LeanOtherTextUint128Vec[*] LEAN_OTHERTEXT_UINT128_VECS = {
	{ "0", false, true, ((uint128)0UL * ((uint128)1 << 64) + (uint128)0UL) },
	{ "0", true, true, ((uint128)0UL * ((uint128)1 << 64) + (uint128)0UL) },
	{ "-0", false, false, ((uint128)0UL * ((uint128)1 << 64) + (uint128)0UL) },
	{ "-0", true, true, ((uint128)0UL * ((uint128)1 << 64) + (uint128)0UL) },
	{ "-1", false, false, ((uint128)0UL * ((uint128)1 << 64) + (uint128)0UL) },
	{ "-1", true, true, ((uint128)0UL * ((uint128)1 << 64) + (uint128)0UL) },
	{ "340282366920938463463374607431768211455", false, true, uint128::max },
	{ "340282366920938463463374607431768211455", true, true, ((uint128)0UL * ((uint128)1 << 64) + (uint128)0UL) },
	{ "340282366920938463463374607431768211456", false, false, ((uint128)0UL * ((uint128)1 << 64) + (uint128)0UL) },
	{ "340282366920938463463374607431768211456", true, true, ((uint128)0UL * ((uint128)1 << 64) + (uint128)0UL) },
	{ "18446744073709551616", false, true, ((uint128)1UL * ((uint128)1 << 64) + (uint128)0UL) },
	{ "18446744073709551616", true, true, ((uint128)0UL * ((uint128)1 << 64) + (uint128)0UL) },
	{ "0x10", false, false, ((uint128)0UL * ((uint128)1 << 64) + (uint128)0UL) },
	{ "0x10", true, true, ((uint128)0UL * ((uint128)1 << 64) + (uint128)0UL) },
	{ "bad", false, false, ((uint128)0UL * ((uint128)1 << 64) + (uint128)0UL) },
	{ "bad", true, true, ((uint128)0UL * ((uint128)1 << 64) + (uint128)0UL) },
};

fn void test_lean_othertext_convert_uint128() @test
{
	uint128 sentinel = ((uint128)0UL * ((uint128)1 << 64) + (uint128)99UL);
	foreach (idx, v : LEAN_OTHERTEXT_UINT128_VECS)
	{
		uint128 out = sentinel;
		if (v.ok)
		{
			if (catch err = convert_value(v.raw, v.is_null, &out))
			{
				assert(false, "convert_value(uint128) vector %d failed: %s", idx, err);
			}
			assert(out == v.expected, "convert_value(uint128) vector %d mismatch", idx);
		}
		else
		{
			if (catch convert_value(v.raw, v.is_null, &out))
			{
				assert(out == sentinel, "convert_value(uint128) vector %d mutated output on error", idx);
			}
			else
			{
				assert(false, "convert_value(uint128) vector %d expected error", idx);
			}
		}
	}
}

struct LeanOtherTextPtrLongVec
{
	String raw;
	bool is_null;
	bool start_non_null;
	bool ok;
	bool expect_non_null;
	long expected;
}

const LeanOtherTextPtrLongVec[*] LEAN_OTHERTEXT_PTR_LONG_VECS = {
	{ "42", false, false, true, true, 42L },
	{ "-7", false, true, true, true, -7L },
	{ "9223372036854775807", false, false, true, true, 9223372036854775807L },
	{ "", true, false, true, false, 0L },
	{ "ignored", true, true, true, false, 0L },
	{ "9223372036854775808", false, false, false, false, 0L },
	{ "9223372036854775808", false, true, false, false, 0L },
	{ "0x10", false, true, false, false, 0L },
	{ "", false, false, false, false, 0L },
};

fn void test_lean_othertext_convert_ptr_long() @test
{
	foreach (idx, v : LEAN_OTHERTEXT_PTR_LONG_VECS)
	{
		long* ptr = null;
		long* initial_slot = null;
		long pre_val = 777L;
		if (v.start_non_null)
		{
			ptr = mem::new(long, pre_val);
			initial_slot = ptr;
		}
		defer
		{
			if (ptr != null)
			{
				mem::free(ptr);
			}
			else if (initial_slot != null)
			{
				mem::free(initial_slot);
			}
		}
		if (v.ok)
		{
			if (catch err = convert_value(v.raw, v.is_null, &ptr))
			{
				assert(false, "convert_value(long*) vector %d failed: %s", idx, err);
			}
			if (v.expect_non_null)
			{
				assert(ptr != null, "convert_value(long*) vector %d expected non-null", idx);
				assert(*ptr == v.expected, "convert_value(long*) vector %d value mismatch", idx);
			}
			else
			{
				assert(ptr == null, "convert_value(long*) vector %d expected null", idx);
			}
		}
		else
		{
			if (catch err = convert_value(v.raw, v.is_null, &ptr))
			{
				assert(err == PARSE_ERROR, "convert_value(long*) vector %d expected PARSE_ERROR", idx);
				assert(ptr == initial_slot, "convert_value(long*) vector %d mutated pointer on error", idx);
				if (ptr != null)
				{
					assert(*ptr == pre_val, "convert_value(long*) vector %d mutated pointee on error", idx);
				}
			}
			else
			{
				assert(false, "convert_value(long*) vector %d expected error", idx);
			}
		}
	}
}

struct LeanOtherTextPtrBoolVec
{
	String raw;
	bool is_null;
	bool start_non_null;
	bool ok;
	bool expect_non_null;
	bool expected;
}

const LeanOtherTextPtrBoolVec[*] LEAN_OTHERTEXT_PTR_BOOL_VECS = {
	{ "true", false, false, true, true, true },
	{ "1", false, true, true, true, true },
	{ "t", false, false, true, true, true },
	{ "false", false, true, true, true, false },
	{ "maybe", false, false, true, true, false },
	{ "", true, false, true, false, false },
	{ "1", true, true, true, false, false },
};

fn void test_lean_othertext_convert_ptr_bool() @test
{
	foreach (idx, v : LEAN_OTHERTEXT_PTR_BOOL_VECS)
	{
		bool* ptr = null;
		bool* initial_slot = null;
		if (v.start_non_null)
		{
			ptr = mem::new(bool, true);
			initial_slot = ptr;
		}
		defer
		{
			if (ptr != null)
			{
				mem::free(ptr);
			}
			else if (initial_slot != null)
			{
				mem::free(initial_slot);
			}
		}
		if (catch err = convert_value(v.raw, v.is_null, &ptr))
		{
			assert(false, "convert_value(bool*) vector %d failed: %s", idx, err);
		}
		if (v.expect_non_null)
		{
			assert(ptr != null, "convert_value(bool*) vector %d expected non-null", idx);
			assert(*ptr == v.expected, "convert_value(bool*) vector %d value mismatch", idx);
		}
		else
		{
			assert(ptr == null, "convert_value(bool*) vector %d expected null", idx);
		}
	}
}

struct LeanOtherTextUnsupported
{
	int marker;
}

fn void test_lean_othertext_type_mismatch_and_unsupported() @test
{
	int int_dest = 123;
	if (catch err = store{long}(mem, 7L, false, &int_dest))
	{
		assert(err == TYPE_MISMATCH, "store type mismatch non-null");
	}
	else
	{
		assert(false, "store expected TYPE_MISMATCH");
	}
	assert(int_dest == 123, "store mutated dest on TYPE_MISMATCH");

	if (catch err = convert_number{int}(mem, "", true, &int_dest))
	{
		assert(false, "sanity convert_number null");
	}
	assert(int_dest == 0, "sanity convert_number null zeroed");

	long long_dest = 456L;
	if (catch err = convert_number{int}(mem, "", true, &long_dest))
	{
		assert(err == TYPE_MISMATCH, "convert_number null TYPE_MISMATCH");
	}
	else
	{
		assert(false, "convert_number expected TYPE_MISMATCH on long dest");
	}
	assert(long_dest == 456L, "convert_number mutated dest on TYPE_MISMATCH");

	LeanOtherTextUnsupported unsupp = { .marker = 99 };
	if (catch err = convert_value("123", false, &unsupp))
	{
		assert(err == UNSUPPORTED_SCAN_TYPE, "convert_value expected UNSUPPORTED_SCAN_TYPE");
	}
	else
	{
		assert(false, "convert_value expected UNSUPPORTED_SCAN_TYPE");
	}
	assert(unsupp.marker == 99, "convert_value mutated unsupported value");

	LeanOtherTextUnsupported* unsupp_ptr = null;
	if (catch err = convert_value("", true, &unsupp_ptr))
	{
		assert(err == UNSUPPORTED_SCAN_TYPE, "convert_value expected UNSUPPORTED_SCAN_TYPE for ptr");
	}
	else
	{
		assert(false, "convert_value expected UNSUPPORTED_SCAN_TYPE for ptr");
	}
	assert(unsupp_ptr == null, "convert_value mutated unsupported ptr");
}