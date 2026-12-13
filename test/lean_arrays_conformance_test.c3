module sql;

import std::time;

struct LeanArraysSkipVec
{
	String s;
	sz start;
	sz expected;
}

struct LeanArraysFindVec
{
	String s;
	sz at_pos;
	bool ok;
	sz start;
	sz end_pos;
	bool quoted;
}

struct LeanArraysUnescVec
{
	String text;
	String expected;
}

struct LeanArraysSliceVec
{
	String raw;
	bool lenient;
	bool ok;
	sz offset;
	sz len;
}

const LeanArraysSkipVec[] LEAN_ARRAYS_SKIP_VECTORS = {
	{ "", 0, 0 },
	{ "", 1, 1 },
	{ "", -1, -1 },
	{ "   ", 0, 3 },
	{ "   ", 1, 3 },
	{ "   ", 3, 3 },
	{ "   ", 5, 5 },
	{ "   ", -1, -1 },
	{ "abc", -5, -5 },
	{ "\x09\x09\x09", 0, 3 },
	{ "\x09\x09\x09", 2, 3 },
	{ " \x09 \x09 a", 0, 5 },
	{ " \x09 \x09 a", 1, 5 },
	{ " \x09 \x09 a", 4, 5 },
	{ " \x09 \x09 a", 5, 5 },
	{ "abc", 0, 0 },
	{ "abc", 1, 1 },
	{ "\x0aabc", 0, 0 },
	{ "\x0dabc", 0, 0 },
	{ "\x0b a", 0, 0 },
	{ "\x0c a", 0, 0 },
	{ "\x00 a", 0, 0 },
	{ "\x80 a", 0, 0 },
	{ "\xff\x09a", 0, 0 },
	{ " , ", 0, 1 },
	{ " , ", 1, 1 },
	{ " , ", 2, 3 },
	{ "  123  ", 0, 2 },
	{ "  123  ", 2, 2 },
	{ "  123  ", 5, 7 },
	{ "  123  ", 7, 7 },
	{ "", 0, 0 },
	{ " ", 0, 1 },
	{ "\x09", 0, 1 },
	{ "a", 0, 0 },
	{ "\x0a", 0, 0 },
	{ "  ", 0, 2 },
	{ " \x09", 0, 2 },
	{ " a", 0, 1 },
	{ " \x0a", 0, 1 },
	{ "\x09 ", 0, 2 },
	{ "\x09\x09", 0, 2 },
	{ "\x09a", 0, 1 },
	{ "\x09\x0a", 0, 1 },
	{ "a ", 0, 0 },
	{ "a\x09", 0, 0 },
	{ "aa", 0, 0 },
	{ "a\x0a", 0, 0 },
	{ "\x0a ", 0, 0 },
	{ "\x0a\x09", 0, 0 },
	{ "\x0aa", 0, 0 },
	{ "\x0a\x0a", 0, 0 },
	{ "   ", 0, 3 },
	{ "  \x09", 0, 3 },
	{ "  a", 0, 2 },
	{ "  \x0a", 0, 2 },
	{ " \x09 ", 0, 3 },
	{ " \x09\x09", 0, 3 },
	{ " \x09a", 0, 2 },
	{ " \x09\x0a", 0, 2 },
	{ " a ", 0, 1 },
	{ " a\x09", 0, 1 },
	{ " aa", 0, 1 },
	{ " a\x0a", 0, 1 },
	{ " \x0a ", 0, 1 },
	{ " \x0a\x09", 0, 1 },
	{ " \x0aa", 0, 1 },
	{ " \x0a\x0a", 0, 1 },
	{ "\x09  ", 0, 3 },
	{ "\x09 \x09", 0, 3 },
	{ "\x09 a", 0, 2 },
	{ "\x09 \x0a", 0, 2 },
	{ "\x09\x09 ", 0, 3 },
	{ "\x09\x09\x09", 0, 3 },
	{ "\x09\x09a", 0, 2 },
	{ "\x09\x09\x0a", 0, 2 },
	{ "\x09a ", 0, 1 },
	{ "\x09a\x09", 0, 1 },
	{ "\x09aa", 0, 1 },
	{ "\x09a\x0a", 0, 1 },
	{ "\x09\x0a ", 0, 1 },
	{ "\x09\x0a\x09", 0, 1 },
	{ "\x09\x0aa", 0, 1 },
	{ "\x09\x0a\x0a", 0, 1 },
	{ "a  ", 0, 0 },
	{ "a \x09", 0, 0 },
	{ "a a", 0, 0 },
	{ "a \x0a", 0, 0 },
	{ "a\x09 ", 0, 0 },
	{ "a\x09\x09", 0, 0 },
	{ "a\x09a", 0, 0 },
	{ "a\x09\x0a", 0, 0 },
	{ "aa ", 0, 0 },
	{ "aa\x09", 0, 0 },
	{ "aaa", 0, 0 },
	{ "aa\x0a", 0, 0 },
	{ "a\x0a ", 0, 0 },
	{ "a\x0a\x09", 0, 0 },
	{ "a\x0aa", 0, 0 },
	{ "a\x0a\x0a", 0, 0 },
	{ "\x0a  ", 0, 0 },
	{ "\x0a \x09", 0, 0 },
	{ "\x0a a", 0, 0 },
	{ "\x0a \x0a", 0, 0 },
	{ "\x0a\x09 ", 0, 0 },
	{ "\x0a\x09\x09", 0, 0 },
	{ "\x0a\x09a", 0, 0 },
	{ "\x0a\x09\x0a", 0, 0 },
	{ "\x0aa ", 0, 0 },
	{ "\x0aa\x09", 0, 0 },
	{ "\x0aaa", 0, 0 },
	{ "\x0aa\x0a", 0, 0 },
	{ "\x0a\x0a ", 0, 0 },
	{ "\x0a\x0a\x09", 0, 0 },
	{ "\x0a\x0aa", 0, 0 },
	{ "\x0a\x0a\x0a", 0, 0 },
	{ "  ", 1, 2 },
	{ " \x09", 1, 2 },
	{ " a", 1, 1 },
	{ "\x09 ", 1, 2 },
	{ "\x09\x09", 1, 2 },
	{ "\x09a", 1, 1 },
	{ "a ", 1, 2 },
	{ "a\x09", 1, 2 },
	{ "aa", 1, 1 }
};

const LeanArraysFindVec[] LEAN_ARRAYS_FIND_VECTORS = {
	{ "", 0, false, 0, 0, false },
	{ "", 2, false, 0, 0, false },
	{ "", -1, false, 0, 0, false },
	{ "   ", 0, false, 0, 0, false },
	{ "   ", -5, false, 0, 0, false },
	{ " \x09 ", 1, false, 0, 0, false },
	{ "\"\"", 0, true, 0, 2, true },
	{ "  \"\"  ", 0, true, 2, 4, true },
	{ "\"abc\"", 0, true, 0, 5, true },
	{ "  \"abc\"  ", 0, true, 2, 7, true },
	{ "\x09\"a,b\"\x09", 0, true, 1, 6, true },
	{ "\"a\\\"b\",c", 0, true, 0, 6, true },
	{ "\"a\\\\b\",c", 0, true, 0, 6, true },
	{ "\"\\\"\",c", 0, true, 0, 4, true },
	{ "\"\\\\\\\"\"", 0, true, 0, 6, true },
	{ "\"unterminated", 0, false, 0, 0, false },
	{ "\"trail\\", 0, false, 0, 0, false },
	{ "\"a\\\"b", 0, false, 0, 0, false },
	{ "\"", 0, false, 0, 0, false },
	{ "  \"", 0, false, 0, 0, false },
	{ "\"abc\"def", 0, true, 0, 5, true },
	{ "123", 0, true, 0, 3, false },
	{ "  123 , 456", 0, true, 2, 5, false },
	{ "\x09NULL\x09", 0, true, 1, 5, false },
	{ ",abc", 0, true, 0, 0, false },
	{ " ,abc", 0, true, 1, 1, false },
	{ " \x09 ,abc", 0, true, 3, 3, false },
	{ "abc,", 0, true, 0, 3, false },
	{ "abc\x0a,", 0, true, 0, 4, false },
	{ "\x00", 0, true, 0, 1, false },
	{ "a\x00b", 0, true, 0, 3, false },
	{ "\x80a", 0, true, 0, 2, false },
	{ "\xff,b", 0, true, 0, 1, false },
	{ "a\"b", 0, false, 0, 0, false },
	{ "a{b", 0, false, 0, 0, false },
	{ "a}b", 0, false, 0, 0, false },
	{ "a\\b", 0, false, 0, 0, false },
	{ "{1}", 0, false, 0, 0, false },
	{ "1}2,3", 0, false, 0, 0, false },
	{ "1\"2,3", 0, false, 0, 0, false },
	{ "1\\2,3", 0, false, 0, 0, false },
	{ "1, 22, 333", 0, true, 0, 1, false },
	{ "1, 22, 333", 1, true, 1, 1, false },
	{ "1, 22, 333", 2, true, 3, 5, false },
	{ "1, 22, 333", 3, true, 3, 5, false },
	{ "1, 22, 333", 5, true, 5, 5, false },
	{ "1, 22, 333", 6, true, 7, 10, false },
	{ "1, 22, 333", 7, true, 7, 10, false },
	{ "1, 22, 333", 12, false, 0, 0, false },
	{ "\"a{b}c\", d", 0, true, 0, 7, true },
	{ "\"a{b}c\", d", 8, true, 9, 10, false },
	{ "", 0, false, 0, 0, false },
	{ " ", 0, false, 0, 0, false },
	{ ",", 0, true, 0, 0, false },
	{ "\"", 0, false, 0, 0, false },
	{ "\\", 0, false, 0, 0, false },
	{ "a", 0, true, 0, 1, false },
	{ "  ", 0, false, 0, 0, false },
	{ " ,", 0, true, 1, 1, false },
	{ " \"", 0, false, 0, 0, false },
	{ " \\", 0, false, 0, 0, false },
	{ " a", 0, true, 1, 2, false },
	{ ", ", 0, true, 0, 0, false },
	{ ",,", 0, true, 0, 0, false },
	{ ",\"", 0, true, 0, 0, false },
	{ ",\\", 0, true, 0, 0, false },
	{ ",a", 0, true, 0, 0, false },
	{ "\" ", 0, false, 0, 0, false },
	{ "\",", 0, false, 0, 0, false },
	{ "\"\"", 0, true, 0, 2, true },
	{ "\"\\", 0, false, 0, 0, false },
	{ "\"a", 0, false, 0, 0, false },
	{ "\\ ", 0, false, 0, 0, false },
	{ "\\,", 0, false, 0, 0, false },
	{ "\\\"", 0, false, 0, 0, false },
	{ "\\\\", 0, false, 0, 0, false },
	{ "\\a", 0, false, 0, 0, false },
	{ "a ", 0, true, 0, 1, false },
	{ "a,", 0, true, 0, 1, false },
	{ "a\"", 0, false, 0, 0, false },
	{ "a\\", 0, false, 0, 0, false },
	{ "aa", 0, true, 0, 2, false },
	{ "   ", 0, false, 0, 0, false },
	{ "  ,", 0, true, 2, 2, false },
	{ "  \"", 0, false, 0, 0, false },
	{ "  a", 0, true, 2, 3, false },
	{ " , ", 0, true, 1, 1, false },
	{ " ,,", 0, true, 1, 1, false },
	{ " ,\"", 0, true, 1, 1, false },
	{ " ,a", 0, true, 1, 1, false },
	{ " \" ", 0, false, 0, 0, false },
	{ " \",", 0, false, 0, 0, false },
	{ " \"\"", 0, true, 1, 3, true },
	{ " \"a", 0, false, 0, 0, false },
	{ " a ", 0, true, 1, 2, false },
	{ " a,", 0, true, 1, 2, false },
	{ " a\"", 0, false, 0, 0, false },
	{ " aa", 0, true, 1, 3, false },
	{ ",  ", 0, true, 0, 0, false },
	{ ", ,", 0, true, 0, 0, false },
	{ ", \"", 0, true, 0, 0, false },
	{ ", a", 0, true, 0, 0, false },
	{ ",, ", 0, true, 0, 0, false },
	{ ",,,", 0, true, 0, 0, false },
	{ ",,\"", 0, true, 0, 0, false },
	{ ",,a", 0, true, 0, 0, false },
	{ ",\" ", 0, true, 0, 0, false },
	{ ",\",", 0, true, 0, 0, false },
	{ ",\"\"", 0, true, 0, 0, false },
	{ ",\"a", 0, true, 0, 0, false },
	{ ",a ", 0, true, 0, 0, false },
	{ ",a,", 0, true, 0, 0, false },
	{ ",a\"", 0, true, 0, 0, false },
	{ ",aa", 0, true, 0, 0, false },
	{ "\"  ", 0, false, 0, 0, false },
	{ "\" ,", 0, false, 0, 0, false },
	{ "\" \"", 0, true, 0, 3, true },
	{ "\" a", 0, false, 0, 0, false },
	{ "\", ", 0, false, 0, 0, false },
	{ "\",,", 0, false, 0, 0, false },
	{ "\",\"", 0, true, 0, 3, true },
	{ "\",a", 0, false, 0, 0, false },
	{ "\"\" ", 0, true, 0, 2, true },
	{ "\"\",", 0, true, 0, 2, true },
	{ "\"\"\"", 0, true, 0, 2, true },
	{ "\"\"a", 0, true, 0, 2, true },
	{ "\"a ", 0, false, 0, 0, false },
	{ "\"a,", 0, false, 0, 0, false },
	{ "\"a\"", 0, true, 0, 3, true },
	{ "\"aa", 0, false, 0, 0, false },
	{ "a  ", 0, true, 0, 1, false },
	{ "a ,", 0, true, 0, 1, false },
	{ "a \"", 0, true, 0, 1, false },
	{ "a a", 0, true, 0, 1, false },
	{ "a, ", 0, true, 0, 1, false },
	{ "a,,", 0, true, 0, 1, false },
	{ "a,\"", 0, true, 0, 1, false },
	{ "a,a", 0, true, 0, 1, false },
	{ "a\" ", 0, false, 0, 0, false },
	{ "a\",", 0, false, 0, 0, false },
	{ "a\"\"", 0, false, 0, 0, false },
	{ "a\"a", 0, false, 0, 0, false },
	{ "aa ", 0, true, 0, 2, false },
	{ "aa,", 0, true, 0, 2, false },
	{ "aa\"", 0, false, 0, 0, false },
	{ "aaa", 0, true, 0, 3, false }
};

const LeanArraysUnescVec[] LEAN_ARRAYS_UNESC_VECTORS = {
	{ "", "" },
	{ "abc", "abc" },
	{ "NULL", "NULL" },
	{ "\\b", "\x08" },
	{ "\\f", "\x0c" },
	{ "\\n", "\x0a" },
	{ "\\r", "\x0d" },
	{ "\\t", "\x09" },
	{ "\\b\\f\\n\\r\\t", "\x08\x0c\x0a\x0d\x09" },
	{ "a\\nb\\tc\\rd", "a\x0ab\x09c\x0dd" },
	{ "\\\\", "\\" },
	{ "\\\"", "\"" },
	{ "\\'", "'" },
	{ "\\a", "a" },
	{ "\\z", "z" },
	{ "\\B", "B" },
	{ "\\N", "N" },
	{ "\\x41", "x41" },
	{ "\\", "\\" },
	{ "abc\\", "abc\\" },
	{ "\\0", "\x00" },
	{ "\\7", "\x07" },
	{ "\\00", "\x00" },
	{ "\\77", "?" },
	{ "\\101", "A" },
	{ "\\377", "\xff" },
	{ "\\400", "\x00" },
	{ "\\777", "\xff" },
	{ "\\128", "\x0a8" },
	{ "\\182", "\x0182" },
	{ "\\0123", "\x0a3" },
	{ "\\0\\12\\123", "\x00\x0aS" },
	{ "a\\0b\\000c", "a\x00b\x00c" },
	{ "\\\\\\\"\\n\\101\\\\", "\\\"\x0aA\\" },
	{ "\\1\\2\\3\\4", "\x01\x02\x03\x04" },
	{ "\x00\\n\x00", "\x00\x0a\x00" },
	{ "\\\\\\", "\\\\" },
	{ "hello\\,world", "hello,world" },
	{ "\\8", "8" },
	{ "\\9", "9" },
	{ "\\\xff", "\xff" },
	{ "\\\\", "\\" },
	{ "\\n", "\x0a" },
	{ "\\0", "\x00" },
	{ "\\8", "8" },
	{ "\\a", "a" },
	{ "n\\", "n\\" },
	{ "nn", "nn" },
	{ "n0", "n0" },
	{ "n8", "n8" },
	{ "na", "na" },
	{ "0\\", "0\\" },
	{ "0n", "0n" },
	{ "00", "00" },
	{ "08", "08" },
	{ "0a", "0a" },
	{ "8\\", "8\\" },
	{ "8n", "8n" },
	{ "80", "80" },
	{ "88", "88" },
	{ "8a", "8a" },
	{ "a\\", "a\\" },
	{ "an", "an" },
	{ "a0", "a0" },
	{ "a8", "a8" },
	{ "aa", "aa" },
	{ "\\\\\\", "\\\\" },
	{ "\\\\n", "\\n" },
	{ "\\\\0", "\\0" },
	{ "\\\\7", "\\7" },
	{ "\\\\8", "\\8" },
	{ "\\\\a", "\\a" },
	{ "\\n\\", "\x0a\\" },
	{ "\\nn", "\x0an" },
	{ "\\n0", "\x0a0" },
	{ "\\n7", "\x0a7" },
	{ "\\n8", "\x0a8" },
	{ "\\na", "\x0aa" },
	{ "\\0\\", "\x00\\" },
	{ "\\0n", "\x00n" },
	{ "\\00", "\x00" },
	{ "\\07", "\x07" },
	{ "\\08", "\x008" },
	{ "\\0a", "\x00a" },
	{ "\\7\\", "\x07\\" },
	{ "\\7n", "\x07n" },
	{ "\\70", "8" },
	{ "\\77", "?" },
	{ "\\78", "\x078" },
	{ "\\7a", "\x07a" },
	{ "\\8\\", "8\\" },
	{ "\\8n", "8n" },
	{ "\\80", "80" },
	{ "\\87", "87" },
	{ "\\88", "88" },
	{ "\\8a", "8a" },
	{ "\\a\\", "a\\" },
	{ "\\an", "an" },
	{ "\\a0", "a0" },
	{ "\\a7", "a7" },
	{ "\\a8", "a8" },
	{ "\\aa", "aa" },
	{ "\\\\\\", "\\\\" },
	{ "\\\\0", "\\0" },
	{ "\\\\7", "\\7" },
	{ "\\0\\", "\x00\\" },
	{ "\\00", "\x00" },
	{ "\\07", "\x07" },
	{ "\\7\\", "\x07\\" },
	{ "\\70", "8" },
	{ "\\77", "?" },
	{ "0\\\\", "0\\" },
	{ "0\\0", "0\x00" },
	{ "0\\7", "0\x07" },
	{ "00\\", "00\\" },
	{ "000", "000" },
	{ "007", "007" },
	{ "07\\", "07\\" },
	{ "070", "070" },
	{ "077", "077" },
	{ "7\\\\", "7\\" },
	{ "7\\0", "7\x00" },
	{ "7\\7", "7\x07" },
	{ "70\\", "70\\" },
	{ "700", "700" },
	{ "707", "707" },
	{ "77\\", "77\\" },
	{ "770", "770" },
	{ "777", "777" }
};

const long[] LEAN_ARRAYS_LONG_ITEMS = {
	0L,
	0L,
	0L,
	0L,
	0L,
	0L,
	7L,
	7L,
	1L,
	-2L,
	3L,
	1L,
	-2L,
	3L,
	42L,
	-7L,
	0L,
	42L,
	-7L,
	0L,
	10L,
	20L,
	10L,
	20L,
	123L,
	123L,
	-42L,
	99L,
	-42L,
	99L,
	12L,
	12L,
	9223372036854775807L,
	9223372036854775807L,
	(-9223372036854775807L - 1),
	(-9223372036854775807L - 1),
	9223372036854775807L,
	9223372036854775807L,
	(-9223372036854775807L - 1),
	(-9223372036854775807L - 1),
	0L,
	1L,
	0L,
	2L,
	0L,
	0L,
	0L,
	9223372036854775807L,
	9223372036854775807L,
	(-9223372036854775807L - 1),
	(-9223372036854775807L - 1),
	1L,
	1L,
	11L,
	11L,
	1L,
	1L,
	1L,
	1L,
	-1L,
	-1L
};

const LeanArraysSliceVec[] LEAN_ARRAYS_LONG_VECTORS = {
	{ "", false, false, 0, 0 },
	{ "", true, false, 0, 0 },
	{ "{", false, false, 0, 0 },
	{ "{", true, false, 0, 0 },
	{ "}", false, false, 0, 0 },
	{ "}", true, false, 0, 0 },
	{ "{}", false, true, 0, 0 },
	{ "{}", true, true, 0, 0 },
	{ "{ }", false, false, 0, 0 },
	{ "{ }", true, false, 0, 0 },
	{ "{\x09}", false, false, 0, 0 },
	{ "{\x09}", true, false, 0, 0 },
	{ "{}x", false, false, 0, 0 },
	{ "{}x", true, false, 0, 0 },
	{ "x{}", false, false, 0, 0 },
	{ "x{}", true, false, 0, 0 },
	{ " {1}", false, false, 0, 0 },
	{ " {1}", true, false, 0, 0 },
	{ "{1} ", false, false, 0, 0 },
	{ "{1} ", true, false, 0, 0 },
	{ "{0}", false, true, 0, 1 },
	{ "{0}", true, true, 1, 1 },
	{ "{-0}", false, true, 2, 1 },
	{ "{-0}", true, true, 3, 1 },
	{ "{+0}", false, true, 4, 1 },
	{ "{+0}", true, true, 5, 1 },
	{ "{007}", false, true, 6, 1 },
	{ "{007}", true, true, 7, 1 },
	{ "{1,-2,+3}", false, true, 8, 3 },
	{ "{1,-2,+3}", true, true, 11, 3 },
	{ "{ 42 , -7 , +0 }", false, true, 14, 3 },
	{ "{ 42 , -7 , +0 }", true, true, 17, 3 },
	{ "{\x0910\x09,\x0920\x09}", false, true, 20, 2 },
	{ "{\x0910\x09,\x0920\x09}", true, true, 22, 2 },
	{ "{\"123\"}", false, true, 24, 1 },
	{ "{\"123\"}", true, true, 25, 1 },
	{ "{\"-42\",\"+99\"}", false, true, 26, 2 },
	{ "{\"-42\",\"+99\"}", true, true, 28, 2 },
	{ "{\"\\061\\062\"}", false, true, 30, 1 },
	{ "{\"\\061\\062\"}", true, true, 31, 1 },
	{ "{\"\\x31\"}", false, false, 0, 0 },
	{ "{\"\\x31\"}", true, false, 0, 0 },
	{ "{\" 123\"}", false, false, 0, 0 },
	{ "{\" 123\"}", true, false, 0, 0 },
	{ "{\"123 \"}", false, false, 0, 0 },
	{ "{\"123 \"}", true, false, 0, 0 },
	{ "{\"\"}", false, false, 0, 0 },
	{ "{\"\"}", true, false, 0, 0 },
	{ "{\"\\\"1\\\"\"}", false, false, 0, 0 },
	{ "{\"\\\"1\\\"\"}", true, false, 0, 0 },
	{ "{9223372036854775807}", false, true, 32, 1 },
	{ "{9223372036854775807}", true, true, 33, 1 },
	{ "{-9223372036854775808}", false, true, 34, 1 },
	{ "{-9223372036854775808}", true, true, 35, 1 },
	{ "{9223372036854775808}", false, false, 0, 0 },
	{ "{9223372036854775808}", true, false, 0, 0 },
	{ "{-9223372036854775809}", false, false, 0, 0 },
	{ "{-9223372036854775809}", true, false, 0, 0 },
	{ "{99999999999999999999}", false, false, 0, 0 },
	{ "{99999999999999999999}", true, false, 0, 0 },
	{ "{-99999999999999999999}", false, false, 0, 0 },
	{ "{-99999999999999999999}", true, false, 0, 0 },
	{ "{18446744073709551616}", false, false, 0, 0 },
	{ "{18446744073709551616}", true, false, 0, 0 },
	{ "{\"9223372036854775807\"}", false, true, 36, 1 },
	{ "{\"9223372036854775807\"}", true, true, 37, 1 },
	{ "{\"-9223372036854775808\"}", false, true, 38, 1 },
	{ "{\"-9223372036854775808\"}", true, true, 39, 1 },
	{ "{\"9223372036854775808\"}", false, false, 0, 0 },
	{ "{\"9223372036854775808\"}", true, false, 0, 0 },
	{ "{\"-9223372036854775809\"}", false, false, 0, 0 },
	{ "{\"-9223372036854775809\"}", true, false, 0, 0 },
	{ "{NULL}", false, false, 0, 0 },
	{ "{NULL}", true, true, 40, 1 },
	{ "{1,NULL,2}", false, false, 0, 0 },
	{ "{1,NULL,2}", true, true, 41, 3 },
	{ "{NULL,NULL}", false, false, 0, 0 },
	{ "{NULL,NULL}", true, true, 44, 2 },
	{ "{  NULL  }", false, false, 0, 0 },
	{ "{  NULL  }", true, true, 46, 1 },
	{ "{null}", false, false, 0, 0 },
	{ "{null}", true, false, 0, 0 },
	{ "{Null}", false, false, 0, 0 },
	{ "{Null}", true, false, 0, 0 },
	{ "{\"NULL\"}", false, false, 0, 0 },
	{ "{\"NULL\"}", true, false, 0, 0 },
	{ "{1,}", false, false, 0, 0 },
	{ "{1,}", true, false, 0, 0 },
	{ "{,}", false, false, 0, 0 },
	{ "{,}", true, false, 0, 0 },
	{ "{1,,2}", false, false, 0, 0 },
	{ "{1,,2}", true, false, 0, 0 },
	{ "{,1}", false, false, 0, 0 },
	{ "{,1}", true, false, 0, 0 },
	{ "{ , 1}", false, false, 0, 0 },
	{ "{ , 1}", true, false, 0, 0 },
	{ "{1 2}", false, false, 0, 0 },
	{ "{1 2}", true, false, 0, 0 },
	{ "{1;2}", false, false, 0, 0 },
	{ "{1;2}", true, false, 0, 0 },
	{ "{1abc}", false, false, 0, 0 },
	{ "{1abc}", true, false, 0, 0 },
	{ "{\"1}", false, false, 0, 0 },
	{ "{\"1}", true, false, 0, 0 },
	{ "{\"1\\}", false, false, 0, 0 },
	{ "{\"1\\}", true, false, 0, 0 },
	{ "{\"}", false, false, 0, 0 },
	{ "{\"}", true, false, 0, 0 },
	{ "{{1}}", false, false, 0, 0 },
	{ "{{1}}", true, false, 0, 0 },
	{ "{1,2}3", false, false, 0, 0 },
	{ "{1,2}3", true, false, 0, 0 },
	{ "{1}2", false, false, 0, 0 },
	{ "{1}2", true, false, 0, 0 },
	{ "{1\"2}", false, false, 0, 0 },
	{ "{1\"2}", true, false, 0, 0 },
	{ "{1\\2}", false, false, 0, 0 },
	{ "{1\\2}", true, false, 0, 0 },
	{ "{0x10}", false, false, 0, 0 },
	{ "{0x10}", true, false, 0, 0 },
	{ "{0b10}", false, false, 0, 0 },
	{ "{0b10}", true, false, 0, 0 },
	{ "{0o10}", false, false, 0, 0 },
	{ "{0o10}", true, false, 0, 0 },
	{ "{1_000}", false, false, 0, 0 },
	{ "{1_000}", true, false, 0, 0 },
	{ "{+}", false, false, 0, 0 },
	{ "{+}", true, false, 0, 0 },
	{ "{-}", false, false, 0, 0 },
	{ "{-}", true, false, 0, 0 },
	{ "{1e2}", false, false, 0, 0 },
	{ "{1e2}", true, false, 0, 0 },
	{ "{\"\\n1\"}", false, false, 0, 0 },
	{ "{\"\\n1\"}", true, false, 0, 0 },
	{ "{1,\"bad\"}", false, false, 0, 0 },
	{ "{1,\"bad\"}", true, false, 0, 0 },
	{ "{\"1\",\"9223372036854775808\"}", false, false, 0, 0 },
	{ "{\"1\",\"9223372036854775808\"}", true, false, 0, 0 },
	{ "{000000000000000000009223372036854775807}", false, true, 47, 1 },
	{ "{000000000000000000009223372036854775807}", true, true, 48, 1 },
	{ "{-000000000000000000009223372036854775808}", false, true, 49, 1 },
	{ "{-000000000000000000009223372036854775808}", true, true, 50, 1 },
	{ "{123\x00}", false, false, 0, 0 },
	{ "{123\x00}", true, false, 0, 0 },
	{ "{\"123\\0004\"}", false, false, 0, 0 },
	{ "{\"123\\0004\"}", true, false, 0, 0 },
	{ "{}", false, true, 51, 0 },
	{ "{}", true, true, 51, 0 },
	{ "{1}", false, true, 51, 1 },
	{ "{1}", true, true, 52, 1 },
	{ "{,}", false, false, 0, 0 },
	{ "{,}", true, false, 0, 0 },
	{ "{ }", false, false, 0, 0 },
	{ "{ }", true, false, 0, 0 },
	{ "{\"}", false, false, 0, 0 },
	{ "{\"}", true, false, 0, 0 },
	{ "{{}", false, false, 0, 0 },
	{ "{{}", true, false, 0, 0 },
	{ "{-}", false, false, 0, 0 },
	{ "{-}", true, false, 0, 0 },
	{ "{N}", false, false, 0, 0 },
	{ "{N}", true, false, 0, 0 },
	{ "{11}", false, true, 53, 1 },
	{ "{11}", true, true, 54, 1 },
	{ "{1,}", false, false, 0, 0 },
	{ "{1,}", true, false, 0, 0 },
	{ "{1 }", false, true, 55, 1 },
	{ "{1 }", true, true, 56, 1 },
	{ "{1\"}", false, false, 0, 0 },
	{ "{1\"}", true, false, 0, 0 },
	{ "{1{}", false, false, 0, 0 },
	{ "{1{}", true, false, 0, 0 },
	{ "{1-}", false, false, 0, 0 },
	{ "{1-}", true, false, 0, 0 },
	{ "{1N}", false, false, 0, 0 },
	{ "{1N}", true, false, 0, 0 },
	{ "{,1}", false, false, 0, 0 },
	{ "{,1}", true, false, 0, 0 },
	{ "{,,}", false, false, 0, 0 },
	{ "{,,}", true, false, 0, 0 },
	{ "{, }", false, false, 0, 0 },
	{ "{, }", true, false, 0, 0 },
	{ "{,\"}", false, false, 0, 0 },
	{ "{,\"}", true, false, 0, 0 },
	{ "{,{}", false, false, 0, 0 },
	{ "{,{}", true, false, 0, 0 },
	{ "{,-}", false, false, 0, 0 },
	{ "{,-}", true, false, 0, 0 },
	{ "{,N}", false, false, 0, 0 },
	{ "{,N}", true, false, 0, 0 },
	{ "{ 1}", false, true, 57, 1 },
	{ "{ 1}", true, true, 58, 1 },
	{ "{ ,}", false, false, 0, 0 },
	{ "{ ,}", true, false, 0, 0 },
	{ "{  }", false, false, 0, 0 },
	{ "{  }", true, false, 0, 0 },
	{ "{ \"}", false, false, 0, 0 },
	{ "{ \"}", true, false, 0, 0 },
	{ "{ {}", false, false, 0, 0 },
	{ "{ {}", true, false, 0, 0 },
	{ "{ -}", false, false, 0, 0 },
	{ "{ -}", true, false, 0, 0 },
	{ "{ N}", false, false, 0, 0 },
	{ "{ N}", true, false, 0, 0 },
	{ "{\"1}", false, false, 0, 0 },
	{ "{\"1}", true, false, 0, 0 },
	{ "{\",}", false, false, 0, 0 },
	{ "{\",}", true, false, 0, 0 },
	{ "{\" }", false, false, 0, 0 },
	{ "{\" }", true, false, 0, 0 },
	{ "{\"\"}", false, false, 0, 0 },
	{ "{\"\"}", true, false, 0, 0 },
	{ "{\"{}", false, false, 0, 0 },
	{ "{\"{}", true, false, 0, 0 },
	{ "{\"-}", false, false, 0, 0 },
	{ "{\"-}", true, false, 0, 0 },
	{ "{\"N}", false, false, 0, 0 },
	{ "{\"N}", true, false, 0, 0 },
	{ "{{1}", false, false, 0, 0 },
	{ "{{1}", true, false, 0, 0 },
	{ "{{,}", false, false, 0, 0 },
	{ "{{,}", true, false, 0, 0 },
	{ "{{ }", false, false, 0, 0 },
	{ "{{ }", true, false, 0, 0 },
	{ "{{\"}", false, false, 0, 0 },
	{ "{{\"}", true, false, 0, 0 },
	{ "{{{}", false, false, 0, 0 },
	{ "{{{}", true, false, 0, 0 },
	{ "{{-}", false, false, 0, 0 },
	{ "{{-}", true, false, 0, 0 },
	{ "{{N}", false, false, 0, 0 },
	{ "{{N}", true, false, 0, 0 },
	{ "{-1}", false, true, 59, 1 },
	{ "{-1}", true, true, 60, 1 },
	{ "{-,}", false, false, 0, 0 },
	{ "{-,}", true, false, 0, 0 },
	{ "{- }", false, false, 0, 0 },
	{ "{- }", true, false, 0, 0 },
	{ "{-\"}", false, false, 0, 0 },
	{ "{-\"}", true, false, 0, 0 },
	{ "{-{}", false, false, 0, 0 },
	{ "{-{}", true, false, 0, 0 },
	{ "{--}", false, false, 0, 0 },
	{ "{--}", true, false, 0, 0 },
	{ "{-N}", false, false, 0, 0 },
	{ "{-N}", true, false, 0, 0 },
	{ "{N1}", false, false, 0, 0 },
	{ "{N1}", true, false, 0, 0 },
	{ "{N,}", false, false, 0, 0 },
	{ "{N,}", true, false, 0, 0 },
	{ "{N }", false, false, 0, 0 },
	{ "{N }", true, false, 0, 0 },
	{ "{N\"}", false, false, 0, 0 },
	{ "{N\"}", true, false, 0, 0 },
	{ "{N{}", false, false, 0, 0 },
	{ "{N{}", true, false, 0, 0 },
	{ "{N-}", false, false, 0, 0 },
	{ "{N-}", true, false, 0, 0 },
	{ "{NN}", false, false, 0, 0 },
	{ "{NN}", true, false, 0, 0 }
};

const String[] LEAN_ARRAYS_STRING_ITEMS = {
	"a",
	"a",
	"a",
	"b",
	"c",
	"a",
	"b",
	"c",
	"alpha",
	"beta",
	"alpha",
	"beta",
	"",
	"",
	"",
	"",
	"",
	"",
	"",
	"a",
	"",
	"b",
	"",
	"",
	"",
	"NULL",
	"NULL",
	"a",
	"NULL",
	"b",
	"a",
	"NULL",
	"b",
	"null",
	"null",
	"Null",
	"Null",
	"a\"b",
	"c\\d",
	"a\"b",
	"c\\d",
	"\x08\x0c\x0a\x0d\x09",
	"\x08\x0c\x0a\x0d\x09",
	"ABC",
	"ABC",
	"\xff\x00",
	"\xff\x00",
	"a{b}c",
	"x,y",
	"a{b}c",
	"x,y",
	"  spaced  ",
	"  spaced  ",
	"trail\\",
	"trail\\",
	"a\x00b",
	"a\x00b",
	"1",
	"",
	"2",
	"1",
	"",
	"2",
	"",
	"a",
	"",
	"a",
	"",
	"a",
	"",
	"a",
	"",
	"",
	"a\x0ab",
	"a\x0ab",
	"a",
	"b",
	"a",
	"b",
	"a",
	"",
	"b",
	"a",
	"",
	"b",
	"\x00",
	"\x00",
	"\xff",
	"\xff",
	"a\xffb",
	"a\xffb",
	"a\x0db",
	"a\x0db",
	"a\x0bb",
	"a\x0bb",
	"a",
	"a",
	"aa",
	"aa",
	"a",
	"a",
	"",
	"a",
	"",
	"a",
	"a",
	"a",
	"",
	"",
	"aaa",
	"aaa",
	"a",
	"a",
	"a",
	"a",
	"",
	"aa",
	"",
	"aa",
	"",
	"",
	"a",
	"",
	"",
	"a",
	"",
	"",
	"",
	"",
	"a",
	"a",
	",",
	","
};

const LeanArraysSliceVec[] LEAN_ARRAYS_STRING_VECTORS = {
	{ "", false, false, 0, 0 },
	{ "", true, false, 0, 0 },
	{ "{", false, false, 0, 0 },
	{ "{", true, false, 0, 0 },
	{ "}", false, false, 0, 0 },
	{ "}", true, false, 0, 0 },
	{ "{}", false, true, 0, 0 },
	{ "{}", true, true, 0, 0 },
	{ "{ }", false, false, 0, 0 },
	{ "{ }", true, false, 0, 0 },
	{ "{\x09}", false, false, 0, 0 },
	{ "{\x09}", true, false, 0, 0 },
	{ "{}x", false, false, 0, 0 },
	{ "{}x", true, false, 0, 0 },
	{ "x{}", false, false, 0, 0 },
	{ "x{}", true, false, 0, 0 },
	{ "{a}", false, true, 0, 1 },
	{ "{a}", true, true, 1, 1 },
	{ "{a,b,c}", false, true, 2, 3 },
	{ "{a,b,c}", true, true, 5, 3 },
	{ "{  alpha , beta  }", false, true, 8, 2 },
	{ "{  alpha , beta  }", true, true, 10, 2 },
	{ "{\"\"}", false, true, 12, 1 },
	{ "{\"\"}", true, true, 13, 1 },
	{ "{\"\",\"\"}", false, true, 14, 2 },
	{ "{\"\",\"\"}", true, true, 16, 2 },
	{ "{ , }", false, false, 0, 0 },
	{ "{ , }", true, false, 0, 0 },
	{ "{NULL}", false, false, 0, 0 },
	{ "{NULL}", true, true, 18, 1 },
	{ "{a,NULL,b}", false, false, 0, 0 },
	{ "{a,NULL,b}", true, true, 19, 3 },
	{ "{NULL,NULL}", false, false, 0, 0 },
	{ "{NULL,NULL}", true, true, 22, 2 },
	{ "{  NULL  }", false, false, 0, 0 },
	{ "{  NULL  }", true, true, 24, 1 },
	{ "{\"NULL\"}", false, true, 25, 1 },
	{ "{\"NULL\"}", true, true, 26, 1 },
	{ "{a,\"NULL\",b}", false, true, 27, 3 },
	{ "{a,\"NULL\",b}", true, true, 30, 3 },
	{ "{null}", false, true, 33, 1 },
	{ "{null}", true, true, 34, 1 },
	{ "{Null}", false, true, 35, 1 },
	{ "{Null}", true, true, 36, 1 },
	{ "{\"a\\\"b\",\"c\\\\d\"}", false, true, 37, 2 },
	{ "{\"a\\\"b\",\"c\\\\d\"}", true, true, 39, 2 },
	{ "{\"\\b\\f\\n\\r\\t\"}", false, true, 41, 1 },
	{ "{\"\\b\\f\\n\\r\\t\"}", true, true, 42, 1 },
	{ "{\"\\101\\102\\103\"}", false, true, 43, 1 },
	{ "{\"\\101\\102\\103\"}", true, true, 44, 1 },
	{ "{\"\\377\\400\"}", false, true, 45, 1 },
	{ "{\"\\377\\400\"}", true, true, 46, 1 },
	{ "{\"a{b}c\",\"x,y\"}", false, true, 47, 2 },
	{ "{\"a{b}c\",\"x,y\"}", true, true, 49, 2 },
	{ "{\"  spaced  \"}", false, true, 51, 1 },
	{ "{\"  spaced  \"}", true, true, 52, 1 },
	{ "{\"trail\\\\\"}", false, true, 53, 1 },
	{ "{\"trail\\\\\"}", true, true, 54, 1 },
	{ "{\"a\\0b\"}", false, true, 55, 1 },
	{ "{\"a\\0b\"}", true, true, 56, 1 },
	{ "{1,,2}", false, true, 57, 3 },
	{ "{1,,2}", true, true, 60, 3 },
	{ "{,a}", false, true, 63, 2 },
	{ "{,a}", true, true, 65, 2 },
	{ "{ , a}", false, true, 67, 2 },
	{ "{ , a}", true, true, 69, 2 },
	{ "{,NULL}", false, false, 0, 0 },
	{ "{,NULL}", true, true, 71, 2 },
	{ "{1,}", false, false, 0, 0 },
	{ "{1,}", true, false, 0, 0 },
	{ "{,}", false, false, 0, 0 },
	{ "{,}", true, false, 0, 0 },
	{ "{{a}}", false, false, 0, 0 },
	{ "{{a}}", true, false, 0, 0 },
	{ "{a\"b}", false, false, 0, 0 },
	{ "{a\"b}", true, false, 0, 0 },
	{ "{a\\b}", false, false, 0, 0 },
	{ "{a\\b}", true, false, 0, 0 },
	{ "{a}b", false, false, 0, 0 },
	{ "{a}b", true, false, 0, 0 },
	{ "{a b}", false, false, 0, 0 },
	{ "{a b}", true, false, 0, 0 },
	{ "{\"unterminated}", false, false, 0, 0 },
	{ "{\"unterminated}", true, false, 0, 0 },
	{ "{\"\\}", false, false, 0, 0 },
	{ "{\"\\}", true, false, 0, 0 },
	{ "{\"a\" b}", false, false, 0, 0 },
	{ "{\"a\" b}", true, false, 0, 0 },
	{ "{a \"b\"}", false, false, 0, 0 },
	{ "{a \"b\"}", true, false, 0, 0 },
	{ "{a\x0ab}", false, true, 73, 1 },
	{ "{a\x0ab}", true, true, 74, 1 },
	{ "{ \"a\" , \"b\" }", false, true, 75, 2 },
	{ "{ \"a\" , \"b\" }", true, true, 77, 2 },
	{ "{a,\"\",b}", false, true, 79, 3 },
	{ "{a,\"\",b}", true, true, 82, 3 },
	{ "{a}}", false, false, 0, 0 },
	{ "{a}}", true, false, 0, 0 },
	{ "{{a}", false, false, 0, 0 },
	{ "{{a}", true, false, 0, 0 },
	{ "{\"a\"\"b\"}", false, false, 0, 0 },
	{ "{\"a\"\"b\"}", true, false, 0, 0 },
	{ "{\x00}", false, true, 85, 1 },
	{ "{\x00}", true, true, 86, 1 },
	{ "{\xff}", false, true, 87, 1 },
	{ "{\xff}", true, true, 88, 1 },
	{ "{\"a\\\xffb\"}", false, true, 89, 1 },
	{ "{\"a\\\xffb\"}", true, true, 90, 1 },
	{ "{a\x0db}", false, true, 91, 1 },
	{ "{a\x0db}", true, true, 92, 1 },
	{ "{a\x0bb}", false, true, 93, 1 },
	{ "{a\x0bb}", true, true, 94, 1 },
	{ "{}", false, true, 95, 0 },
	{ "{}", true, true, 95, 0 },
	{ "{a}", false, true, 95, 1 },
	{ "{a}", true, true, 96, 1 },
	{ "{,}", false, false, 0, 0 },
	{ "{,}", true, false, 0, 0 },
	{ "{ }", false, false, 0, 0 },
	{ "{ }", true, false, 0, 0 },
	{ "{\"}", false, false, 0, 0 },
	{ "{\"}", true, false, 0, 0 },
	{ "{\\}", false, false, 0, 0 },
	{ "{\\}", true, false, 0, 0 },
	{ "{{}", false, false, 0, 0 },
	{ "{{}", true, false, 0, 0 },
	{ "{aa}", false, true, 97, 1 },
	{ "{aa}", true, true, 98, 1 },
	{ "{a,}", false, false, 0, 0 },
	{ "{a,}", true, false, 0, 0 },
	{ "{a }", false, true, 99, 1 },
	{ "{a }", true, true, 100, 1 },
	{ "{a\"}", false, false, 0, 0 },
	{ "{a\"}", true, false, 0, 0 },
	{ "{a\\}", false, false, 0, 0 },
	{ "{a\\}", true, false, 0, 0 },
	{ "{a{}", false, false, 0, 0 },
	{ "{a{}", true, false, 0, 0 },
	{ "{,a}", false, true, 101, 2 },
	{ "{,a}", true, true, 103, 2 },
	{ "{,,}", false, false, 0, 0 },
	{ "{,,}", true, false, 0, 0 },
	{ "{, }", false, false, 0, 0 },
	{ "{, }", true, false, 0, 0 },
	{ "{,\"}", false, false, 0, 0 },
	{ "{,\"}", true, false, 0, 0 },
	{ "{,\\}", false, false, 0, 0 },
	{ "{,\\}", true, false, 0, 0 },
	{ "{,{}", false, false, 0, 0 },
	{ "{,{}", true, false, 0, 0 },
	{ "{ a}", false, true, 105, 1 },
	{ "{ a}", true, true, 106, 1 },
	{ "{ ,}", false, false, 0, 0 },
	{ "{ ,}", true, false, 0, 0 },
	{ "{  }", false, false, 0, 0 },
	{ "{  }", true, false, 0, 0 },
	{ "{ \"}", false, false, 0, 0 },
	{ "{ \"}", true, false, 0, 0 },
	{ "{ \\}", false, false, 0, 0 },
	{ "{ \\}", true, false, 0, 0 },
	{ "{ {}", false, false, 0, 0 },
	{ "{ {}", true, false, 0, 0 },
	{ "{\"a}", false, false, 0, 0 },
	{ "{\"a}", true, false, 0, 0 },
	{ "{\",}", false, false, 0, 0 },
	{ "{\",}", true, false, 0, 0 },
	{ "{\" }", false, false, 0, 0 },
	{ "{\" }", true, false, 0, 0 },
	{ "{\"\"}", false, true, 107, 1 },
	{ "{\"\"}", true, true, 108, 1 },
	{ "{\"\\}", false, false, 0, 0 },
	{ "{\"\\}", true, false, 0, 0 },
	{ "{\"{}", false, false, 0, 0 },
	{ "{\"{}", true, false, 0, 0 },
	{ "{\\a}", false, false, 0, 0 },
	{ "{\\a}", true, false, 0, 0 },
	{ "{\\,}", false, false, 0, 0 },
	{ "{\\,}", true, false, 0, 0 },
	{ "{\\ }", false, false, 0, 0 },
	{ "{\\ }", true, false, 0, 0 },
	{ "{\\\"}", false, false, 0, 0 },
	{ "{\\\"}", true, false, 0, 0 },
	{ "{\\\\}", false, false, 0, 0 },
	{ "{\\\\}", true, false, 0, 0 },
	{ "{\\{}", false, false, 0, 0 },
	{ "{\\{}", true, false, 0, 0 },
	{ "{{a}", false, false, 0, 0 },
	{ "{{a}", true, false, 0, 0 },
	{ "{{,}", false, false, 0, 0 },
	{ "{{,}", true, false, 0, 0 },
	{ "{{ }", false, false, 0, 0 },
	{ "{{ }", true, false, 0, 0 },
	{ "{{\"}", false, false, 0, 0 },
	{ "{{\"}", true, false, 0, 0 },
	{ "{{\\}", false, false, 0, 0 },
	{ "{{\\}", true, false, 0, 0 },
	{ "{{{}", false, false, 0, 0 },
	{ "{{{}", true, false, 0, 0 },
	{ "{aaa}", false, true, 109, 1 },
	{ "{aaa}", true, true, 110, 1 },
	{ "{aa,}", false, false, 0, 0 },
	{ "{aa,}", true, false, 0, 0 },
	{ "{aa\"}", false, false, 0, 0 },
	{ "{aa\"}", true, false, 0, 0 },
	{ "{a,a}", false, true, 111, 2 },
	{ "{a,a}", true, true, 113, 2 },
	{ "{a,,}", false, false, 0, 0 },
	{ "{a,,}", true, false, 0, 0 },
	{ "{a,\"}", false, false, 0, 0 },
	{ "{a,\"}", true, false, 0, 0 },
	{ "{a\"a}", false, false, 0, 0 },
	{ "{a\"a}", true, false, 0, 0 },
	{ "{a\",}", false, false, 0, 0 },
	{ "{a\",}", true, false, 0, 0 },
	{ "{a\"\"}", false, false, 0, 0 },
	{ "{a\"\"}", true, false, 0, 0 },
	{ "{,aa}", false, true, 115, 2 },
	{ "{,aa}", true, true, 117, 2 },
	{ "{,a,}", false, false, 0, 0 },
	{ "{,a,}", true, false, 0, 0 },
	{ "{,a\"}", false, false, 0, 0 },
	{ "{,a\"}", true, false, 0, 0 },
	{ "{,,a}", false, true, 119, 3 },
	{ "{,,a}", true, true, 122, 3 },
	{ "{,,,}", false, false, 0, 0 },
	{ "{,,,}", true, false, 0, 0 },
	{ "{,,\"}", false, false, 0, 0 },
	{ "{,,\"}", true, false, 0, 0 },
	{ "{,\"a}", false, false, 0, 0 },
	{ "{,\"a}", true, false, 0, 0 },
	{ "{,\",}", false, false, 0, 0 },
	{ "{,\",}", true, false, 0, 0 },
	{ "{,\"\"}", false, true, 125, 2 },
	{ "{,\"\"}", true, true, 127, 2 },
	{ "{\"aa}", false, false, 0, 0 },
	{ "{\"aa}", true, false, 0, 0 },
	{ "{\"a,}", false, false, 0, 0 },
	{ "{\"a,}", true, false, 0, 0 },
	{ "{\"a\"}", false, true, 129, 1 },
	{ "{\"a\"}", true, true, 130, 1 },
	{ "{\",a}", false, false, 0, 0 },
	{ "{\",a}", true, false, 0, 0 },
	{ "{\",,}", false, false, 0, 0 },
	{ "{\",,}", true, false, 0, 0 },
	{ "{\",\"}", false, true, 131, 1 },
	{ "{\",\"}", true, true, 132, 1 },
	{ "{\"\"a}", false, false, 0, 0 },
	{ "{\"\"a}", true, false, 0, 0 },
	{ "{\"\",}", false, false, 0, 0 },
	{ "{\"\",}", true, false, 0, 0 },
	{ "{\"\"\"}", false, false, 0, 0 },
	{ "{\"\"\"}", true, false, 0, 0 }
};

const int[] LEAN_ARRAYS_INT_ITEMS = {
	0,
	0,
	1,
	-2,
	2147483647,
	(-2147483647 - 1),
	1,
	-2,
	2147483647,
	(-2147483647 - 1),
	2147483647,
	2147483647,
	1,
	0,
	-3,
	42,
	42
};

const LeanArraysSliceVec[] LEAN_ARRAYS_INT_VECTORS = {
	{ "{}", false, true, 0, 0 },
	{ "{}", true, true, 0, 0 },
	{ "{0}", false, true, 0, 1 },
	{ "{0}", true, true, 1, 1 },
	{ "{1,-2,2147483647,-2147483648}", false, true, 2, 4 },
	{ "{1,-2,2147483647,-2147483648}", true, true, 6, 4 },
	{ "{2147483648}", false, false, 0, 0 },
	{ "{2147483648}", true, false, 0, 0 },
	{ "{-2147483649}", false, false, 0, 0 },
	{ "{-2147483649}", true, false, 0, 0 },
	{ "{0000000000002147483647}", false, true, 10, 1 },
	{ "{0000000000002147483647}", true, true, 11, 1 },
	{ "{1,NULL,-3}", false, false, 0, 0 },
	{ "{1,NULL,-3}", true, true, 12, 3 },
	{ "{1,,2}", false, false, 0, 0 },
	{ "{1,,2}", true, false, 0, 0 },
	{ "{\"42\"}", false, true, 15, 1 },
	{ "{\"42\"}", true, true, 16, 1 },
	{ "{1,\"bad\"}", false, false, 0, 0 },
	{ "{1,\"bad\"}", true, false, 0, 0 },
	{ "{0x10}", false, false, 0, 0 },
	{ "{0x10}", true, false, 0, 0 }
};

const bool[] LEAN_ARRAYS_BOOL_ITEMS = {
	true,
	true,
	true,
	true,
	true,
	true,
	false,
	false,
	false,
	false,
	false,
	false,
	false,
	false,
	false,
	false,
	false,
	false,
	false,
	false,
	true,
	false,
	true,
	true,
	false,
	true,
	true,
	false,
	true,
	true,
	false,
	false,
	true,
	false,
	false
};

const LeanArraysSliceVec[] LEAN_ARRAYS_BOOL_VECTORS = {
	{ "{}", false, true, 0, 0 },
	{ "{}", true, true, 0, 0 },
	{ "{t,true,1}", false, true, 0, 3 },
	{ "{t,true,1}", true, true, 3, 3 },
	{ "{f,false,0}", false, true, 6, 3 },
	{ "{f,false,0}", true, true, 9, 3 },
	{ "{maybe}", false, true, 12, 1 },
	{ "{maybe}", true, true, 13, 1 },
	{ "{TRUE}", false, true, 14, 1 },
	{ "{TRUE}", true, true, 15, 1 },
	{ "{yes}", false, true, 16, 1 },
	{ "{yes}", true, true, 17, 1 },
	{ "{2}", false, true, 18, 1 },
	{ "{2}", true, true, 19, 1 },
	{ "{\"t\",\"false\",\"1\"}", false, true, 20, 3 },
	{ "{\"t\",\"false\",\"1\"}", true, true, 23, 3 },
	{ "{t,NULL,1}", false, false, 0, 0 },
	{ "{t,NULL,1}", true, true, 26, 3 },
	{ "{t,,f}", false, true, 29, 3 },
	{ "{t,,f}", true, true, 32, 3 }
};

const String[] LEAN_ARRAYS_ZSTR_ITEMS = {
	"a",
	"b",
	"a",
	"b",
	"a",
	"",
	"a",
	"",
	"a",
	"",
	"b",
	"NULL",
	"NULL",
	"hello",
	"hello",
	"",
	"",
	"",
	"",
	"\xff",
	"\xff",
	"",
	"a",
	"",
	"a"
};

const LeanArraysSliceVec[] LEAN_ARRAYS_ZSTR_VECTORS = {
	{ "{}", false, true, 0, 0 },
	{ "{}", true, true, 0, 0 },
	{ "{a,b}", false, true, 0, 2 },
	{ "{a,b}", true, true, 2, 2 },
	{ "{\"a\",\"\"}", false, true, 4, 2 },
	{ "{\"a\",\"\"}", true, true, 6, 2 },
	{ "{a,NULL,b}", false, false, 0, 0 },
	{ "{a,NULL,b}", true, true, 8, 3 },
	{ "{\"NULL\"}", false, true, 11, 1 },
	{ "{\"NULL\"}", true, true, 12, 1 },
	{ "{\"hello\\0world\"}", false, true, 13, 1 },
	{ "{\"hello\\0world\"}", true, true, 14, 1 },
	{ "{\"\\000abc\"}", false, true, 15, 1 },
	{ "{\"\\000abc\"}", true, true, 16, 1 },
	{ "{\"\\400abc\"}", false, true, 17, 1 },
	{ "{\"\\400abc\"}", true, true, 18, 1 },
	{ "{\"\\377\"}", false, true, 19, 1 },
	{ "{\"\\377\"}", true, true, 20, 1 },
	{ "{,a}", false, true, 21, 2 },
	{ "{,a}", true, true, 23, 2 }
};

const long[] LEAN_ARRAYS_DT_ITEMS = {
	1795824000000000L,
	1795824000000000L,
	1795858317000000L,
	0L,
	1795824000000000L,
	0L
};

const LeanArraysSliceVec[] LEAN_ARRAYS_DT_VECTORS = {
	{ "{}", false, true, 0, 0 },
	{ "{}", true, true, 0, 0 },
	{ "{2026-11-28}", false, true, 0, 1 },
	{ "{2026-11-28}", true, true, 1, 1 },
	{ "{2026-11-28 09:31:57}", false, false, 0, 0 },
	{ "{2026-11-28 09:31:57}", true, false, 0, 0 },
	{ "{1969-12-31 23:59:59.5,2026-11-28T09:31:57.125}", false, false, 0, 0 },
	{ "{1969-12-31 23:59:59.5,2026-11-28T09:31:57.125}", true, false, 0, 0 },
	{ "{\"2026-11-28 09:31:57\",NULL}", false, false, 0, 0 },
	{ "{\"2026-11-28 09:31:57\",NULL}", true, true, 2, 2 },
	{ "{2026-02-29}", false, false, 0, 0 },
	{ "{2026-02-29}", true, false, 0, 0 },
	{ "{bad}", false, false, 0, 0 },
	{ "{bad}", true, false, 0, 0 },
	{ "{2026-11-28,NULL}", false, false, 0, 0 },
	{ "{2026-11-28,NULL}", true, true, 4, 2 }
};

const long[] LEAN_ARRAYS_TZDT_ITEMS = {
	1795870917000000L,
	0L
};

const LeanArraysSliceVec[] LEAN_ARRAYS_TZDT_VECTORS = {
	{ "{}", false, true, 0, 0 },
	{ "{}", true, true, 0, 0 },
	{ "{2026-11-28 09:31:57Z,2026-11-28 09:31:57+02:00}", false, false, 0, 0 },
	{ "{2026-11-28 09:31:57Z,2026-11-28 09:31:57+02:00}", true, false, 0, 0 },
	{ "{1969-12-31 23:59:59.5-03:00}", false, false, 0, 0 },
	{ "{1969-12-31 23:59:59.5-03:00}", true, false, 0, 0 },
	{ "{\"2026-11-28 09:31:57-03:30\",NULL}", false, false, 0, 0 },
	{ "{\"2026-11-28 09:31:57-03:30\",NULL}", true, true, 0, 2 },
	{ "{2026-11-28 09:31:57Z+02:00}", false, false, 0, 0 },
	{ "{2026-11-28 09:31:57Z+02:00}", true, false, 0, 0 },
	{ "{bad}", false, false, 0, 0 },
	{ "{bad}", true, false, 0, 0 }
};

const double[] LEAN_ARRAYS_DOUBLE_ITEMS = {
	0.0,
	1.5,
	-2.25,
	1.5,
	-2.25,
	0.5,
	0.0,
	-0.125,
	1.5,
	-2.25
};

const LeanArraysSliceVec[] LEAN_ARRAYS_DOUBLE_VECTORS = {
	{ "{}", false, true, 0, 0 },
	{ "{}", true, true, 0, 0 },
	{ "{0.0}", false, true, 0, 1 },
	{ "{1.5,-2.25}", false, true, 1, 2 },
	{ "{1.5,-2.25}", true, true, 3, 2 },
	{ "{0.5,NULL,-0.125}", false, false, 0, 0 },
	{ "{0.5,NULL,-0.125}", true, true, 5, 3 },
	{ "{\"1.5\",\"-2.25\"}", false, true, 8, 2 },
	{ "{1.5,\"bad\"}", false, false, 0, 0 },
	{ "{1.5,\"bad\"}", true, false, 0, 0 },
	{ "{bad}", false, false, 0, 0 },
	{ "{1,,2}", true, false, 0, 0 }
};

fn void check_lean_arrays_skip(sz idx, LeanArraysSkipVec vec)
{
	sz actual = skip_blanks{String}(vec.s, vec.start);
	assert(actual == vec.expected, "lean_arrays skip_blanks mismatch at vector %d", idx);
}

fn void check_lean_arrays_find(sz idx, LeanArraysFindVec vec)
{
	ArrayElement? res = find_array_element{String}(vec.s, vec.at_pos);
	if (try actual = res)
	{
		assert(vec.ok, "lean_arrays find_array_element expected error at vector %d", idx);
		assert(actual.start == vec.start, "lean_arrays find_array_element start mismatch at vector %d", idx);
		assert(actual.end == vec.end_pos, "lean_arrays find_array_element end mismatch at vector %d", idx);
		assert(actual.quoted == vec.quoted, "lean_arrays find_array_element quoted mismatch at vector %d", idx);
	}
	else
	{
		assert(!vec.ok, "lean_arrays find_array_element unexpected error at vector %d", idx);
	}
}

fn void check_lean_arrays_unescape(sz idx, LeanArraysUnescVec vec)
{
	sz len_only = unescape_element{String}(vec.text, {});
	assert(len_only == vec.expected.len, "lean_arrays unescape_element len mismatch at vector %d", idx);
	if (len_only > 0)
	{
		char[] buf = alloc::new_array(mem, char, len_only);
		defer mem::free(buf.ptr);
		sz written = unescape_element{String}(vec.text, buf);
		assert(written == vec.expected.len, "lean_arrays unescape_element written mismatch at vector %d", idx);
		assert((String)buf[:written] == vec.expected, "lean_arrays unescape_element content mismatch at vector %d", idx);
	}
}

fn void free_lean_arrays_long(long[] items)
{
	if (items.ptr != null)
	{
		mem::free(items.ptr);
	}
}

fn void free_lean_arrays_string(String[] items)
{
	foreach (item : items)
	{
		if (item.ptr != null)
		{
			mem::free(item.ptr);
		}
	}
	if (items.ptr != null)
	{
		mem::free(items.ptr);
	}
}

fn void free_lean_arrays_zstring(ZString[] items)
{
	foreach (item : items)
	{
		if (item != null)
		{
			mem::free(item);
		}
	}
	if (items.ptr != null)
	{
		mem::free(items.ptr);
	}
}

fn void check_lean_arrays_long(sz idx, LeanArraysSliceVec vec)
{
	long[]? res = PARSE_ERROR~;
	if (vec.lenient)
	{
		res = parse_array_lenient{long}(vec.raw);
	}
	else
	{
		res = parse_array{long}(vec.raw);
	}
	if (try actual = res)
	{
		defer free_lean_arrays_long(actual);
		assert(vec.ok, "lean_arrays parse_array long expected error at vector %d", idx);
		assert(actual.len == vec.len, "lean_arrays parse_array long length mismatch at vector %d", idx);
		foreach (k, val : actual)
		{
			assert(val == LEAN_ARRAYS_LONG_ITEMS[vec.offset + k], "lean_arrays parse_array long item mismatch at vector %d", idx);
		}
	}
	else
	{
		assert(!vec.ok, "lean_arrays parse_array long unexpected error at vector %d", idx);
	}
}

fn void check_lean_arrays_string(sz idx, LeanArraysSliceVec vec)
{
	String[]? res = PARSE_ERROR~;
	if (vec.lenient)
	{
		res = parse_array_lenient{String}(vec.raw);
	}
	else
	{
		res = parse_array{String}(vec.raw);
	}
	if (try actual = res)
	{
		defer free_lean_arrays_string(actual);
		assert(vec.ok, "lean_arrays parse_array string expected error at vector %d", idx);
		assert(actual.len == vec.len, "lean_arrays parse_array string length mismatch at vector %d", idx);
		foreach (k, item : actual)
		{
			assert(item == LEAN_ARRAYS_STRING_ITEMS[vec.offset + k], "lean_arrays parse_array string item mismatch at vector %d", idx);
		}
	}
	else
	{
		assert(!vec.ok, "lean_arrays parse_array string unexpected error at vector %d", idx);
	}
}

fn void check_lean_arrays_int(sz idx, LeanArraysSliceVec vec)
{
	int[]? res = PARSE_ERROR~;
	if (vec.lenient)
	{
		res = parse_array_lenient{int}(vec.raw);
	}
	else
	{
		res = parse_array{int}(vec.raw);
	}
	if (try actual = res)
	{
		defer if (actual.ptr != null) { mem::free(actual.ptr); }
		assert(vec.ok, "lean_arrays parse_array int expected error at vector %d", idx);
		assert(actual.len == vec.len, "lean_arrays parse_array int length mismatch at vector %d", idx);
		foreach (k, val : actual)
		{
			assert(val == LEAN_ARRAYS_INT_ITEMS[vec.offset + k], "lean_arrays parse_array int item mismatch at vector %d", idx);
		}
	}
	else
	{
		assert(!vec.ok, "lean_arrays parse_array int unexpected error at vector %d", idx);
	}
}

fn void check_lean_arrays_bool(sz idx, LeanArraysSliceVec vec)
{
	bool[]? res = PARSE_ERROR~;
	if (vec.lenient)
	{
		res = parse_array_lenient{bool}(vec.raw);
	}
	else
	{
		res = parse_array{bool}(vec.raw);
	}
	if (try actual = res)
	{
		defer if (actual.ptr != null) { mem::free(actual.ptr); }
		assert(vec.ok, "lean_arrays parse_array bool expected error at vector %d", idx);
		assert(actual.len == vec.len, "lean_arrays parse_array bool length mismatch at vector %d", idx);
		foreach (k, val : actual)
		{
			assert(val == LEAN_ARRAYS_BOOL_ITEMS[vec.offset + k], "lean_arrays parse_array bool item mismatch at vector %d", idx);
		}
	}
	else
	{
		assert(!vec.ok, "lean_arrays parse_array bool unexpected error at vector %d", idx);
	}
}

fn void check_lean_arrays_zstring(sz idx, LeanArraysSliceVec vec)
{
	ZString[]? res = PARSE_ERROR~;
	if (vec.lenient)
	{
		res = parse_array_lenient{ZString}(vec.raw);
	}
	else
	{
		res = parse_array{ZString}(vec.raw);
	}
	if (try actual = res)
	{
		defer free_lean_arrays_zstring(actual);
		assert(vec.ok, "lean_arrays parse_array zstring expected error at vector %d", idx);
		assert(actual.len == vec.len, "lean_arrays parse_array zstring length mismatch at vector %d", idx);
		foreach (k, item : actual)
		{
			String expected = LEAN_ARRAYS_ZSTR_ITEMS[vec.offset + k];
			if (item == null)
			{
				assert(expected == "", "lean_arrays parse_array zstring null mismatch at vector %d", idx);
			}
			else
			{
				assert((String)item.str_view() == expected, "lean_arrays parse_array zstring item mismatch at vector %d", idx);
			}
		}
	}
	else
	{
		assert(!vec.ok, "lean_arrays parse_array zstring unexpected error at vector %d", idx);
	}
}

fn void check_lean_arrays_datetime(sz idx, LeanArraysSliceVec vec)
{
	DateTime[]? res = PARSE_ERROR~;
	if (vec.lenient)
	{
		res = parse_array_lenient{DateTime}(vec.raw);
	}
	else
	{
		res = parse_array{DateTime}(vec.raw);
	}
	if (try actual = res)
	{
		defer if (actual.ptr != null) { mem::free(actual.ptr); }
		assert(vec.ok, "lean_arrays parse_array DateTime expected error at vector %d", idx);
		assert(actual.len == vec.len, "lean_arrays parse_array DateTime length mismatch at vector %d", idx);
		foreach (k, val : actual)
		{
			assert((long)val.time == LEAN_ARRAYS_DT_ITEMS[vec.offset + k], "lean_arrays parse_array DateTime item mismatch at vector %d", idx);
		}
	}
	else
	{
		assert(!vec.ok, "lean_arrays parse_array DateTime unexpected error at vector %d", idx);
	}
}

fn void check_lean_arrays_tzdatetime(sz idx, LeanArraysSliceVec vec)
{
	TzDateTime[]? res = PARSE_ERROR~;
	if (vec.lenient)
	{
		res = parse_array_lenient{TzDateTime}(vec.raw);
	}
	else
	{
		res = parse_array{TzDateTime}(vec.raw);
	}
	if (try actual = res)
	{
		defer if (actual.ptr != null) { mem::free(actual.ptr); }
		assert(vec.ok, "lean_arrays parse_array TzDateTime expected error at vector %d", idx);
		assert(actual.len == vec.len, "lean_arrays parse_array TzDateTime length mismatch at vector %d", idx);
		foreach (k, val : actual)
		{
			assert((long)val.time == LEAN_ARRAYS_TZDT_ITEMS[vec.offset + k], "lean_arrays parse_array TzDateTime item mismatch at vector %d", idx);
		}
	}
	else
	{
		assert(!vec.ok, "lean_arrays parse_array TzDateTime unexpected error at vector %d", idx);
	}
}

fn void check_lean_arrays_double(sz idx, LeanArraysSliceVec vec)
{
	double[]? res = PARSE_ERROR~;
	if (vec.lenient)
	{
		res = parse_array_lenient{double}(vec.raw);
	}
	else
	{
		res = parse_array{double}(vec.raw);
	}
	if (try actual = res)
	{
		defer if (actual.ptr != null) { mem::free(actual.ptr); }
		assert(vec.ok, "lean_arrays parse_array double expected error at vector %d", idx);
		assert(actual.len == vec.len, "lean_arrays parse_array double length mismatch at vector %d", idx);
		foreach (k, val : actual)
		{
			assert(val == LEAN_ARRAYS_DOUBLE_ITEMS[vec.offset + k], "lean_arrays parse_array double item mismatch at vector %d", idx);
		}
	}
	else
	{
		assert(!vec.ok, "lean_arrays parse_array double unexpected error at vector %d", idx);
	}
}

fn void test_lean_arrays_skip_blanks() @test
{
	foreach (idx, vec : LEAN_ARRAYS_SKIP_VECTORS)
	{
		check_lean_arrays_skip(idx, vec);
	}
}

fn void test_lean_arrays_find_array_element() @test
{
	foreach (idx, vec : LEAN_ARRAYS_FIND_VECTORS)
	{
		check_lean_arrays_find(idx, vec);
	}
}

fn void test_lean_arrays_unescape_element() @test
{
	foreach (idx, vec : LEAN_ARRAYS_UNESC_VECTORS)
	{
		check_lean_arrays_unescape(idx, vec);
	}
}

fn void test_lean_arrays_parse_long() @test
{
	foreach (idx, vec : LEAN_ARRAYS_LONG_VECTORS)
	{
		check_lean_arrays_long(idx, vec);
	}
}

fn void test_lean_arrays_parse_string() @test
{
	foreach (idx, vec : LEAN_ARRAYS_STRING_VECTORS)
	{
		check_lean_arrays_string(idx, vec);
	}
}

fn void test_lean_arrays_parse_int() @test
{
	foreach (idx, vec : LEAN_ARRAYS_INT_VECTORS)
	{
		check_lean_arrays_int(idx, vec);
	}
}

fn void test_lean_arrays_parse_bool() @test
{
	foreach (idx, vec : LEAN_ARRAYS_BOOL_VECTORS)
	{
		check_lean_arrays_bool(idx, vec);
	}
}

fn void test_lean_arrays_parse_zstring() @test
{
	foreach (idx, vec : LEAN_ARRAYS_ZSTR_VECTORS)
	{
		check_lean_arrays_zstring(idx, vec);
	}
}

fn void test_lean_arrays_parse_datetime() @test
{
	foreach (idx, vec : LEAN_ARRAYS_DT_VECTORS)
	{
		check_lean_arrays_datetime(idx, vec);
	}
}

fn void test_lean_arrays_parse_tzdatetime() @test
{
	foreach (idx, vec : LEAN_ARRAYS_TZDT_VECTORS)
	{
		check_lean_arrays_tzdatetime(idx, vec);
	}
}

fn void test_lean_arrays_parse_double() @test
{
	foreach (idx, vec : LEAN_ARRAYS_DOUBLE_VECTORS)
	{
		check_lean_arrays_double(idx, vec);
	}
}
