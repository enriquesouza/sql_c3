module sql;

import std::time;
import std::time::datetime;

// ---------------------------------------------------------------------------
// Text of a column that is not a plain number
//
// Every driver hands the text of a column over to the scanner. These parsers
// turn the text of timestamps, and of PostgreSQL arrays, into values. They are
// written to be safe on any input: they read within bounds, and answer
// PARSE_ERROR instead of a value when the text is not what they expect.
// ---------------------------------------------------------------------------

// Reads a decimal integer of min_digits to max_digits digits, starting at *i.
// Answers false, and leaves *i alone, when there are fewer than min_digits.
fn bool read_int(String s, sz* i, int min_digits, int max_digits, int* out) <Ts>
{
	sz start = *i;
	sz end = start;
	while (end < s.len && end - start < max_digits && s[end] >= '0' && s[end] <= '9') end++;
	if (end - start < min_digits) return false;
	int value = 0;
	for (sz k = start; k < end; k++) value = value * 10 + (int)(s[k] - '0');
	*i = end;
	*out = value;
	return true;
}

// Whether `text` is a decimal integer and nothing else: an optional sign, and
// digits. The conversion of the standard library takes more than a column
// value ever holds — "0x10" is read as hexadecimal, " 42 " with spaces around
// it — and would take them silently. A value the server wrote is digits, so
// anything else is malformed, and is refused.
fn bool is_decimal_integer(String text)
{
	sz i = 0;
	if (i < text.len && (text[i] == '-' || text[i] == '+')) i++;
	if (i >= text.len) return false;
	while (i < text.len)
	{
		if (text[i] < '0' || text[i] > '9') return false;
		i++;
	}
	return true;
}

// The bounds of a long, spelled out: the compiler answers no long.max and
// no long.min to ask of the type.
const long LONG_MAX_VALUE = 9223372036854775807;
const long LONG_MIN_VALUE = -9223372036854775807 - 1;

<*
	Reads the long that `text` starts with, with the semantics of `strtoll`:
	an optional sign, and then leading digits only — the first character that
	is no digit ends the read. It is locale-free, and a value that does not
	fit a long is clamped to its bounds instead of refused.

	`*parsed` says whether there was a number to read at all: an empty text,
	a lone sign, or a text that starts with anything else, reads as zero with
	`*parsed` left false. This is the piece of the unwrap-or-default policy
	(the lenient doors, `parse_array_lenient` and `@scan_field_or_default`)
	that reads a number of a column whose text may say more than a number.

	@param text : "The text to read from"
	@param parsed : "Set when the text starts with a signed run of digits"
	@return "The value of the leading digits, clamped to the bounds of long, or zero when nothing was read"
*>
fn long to_long_saturating(String text, bool* parsed)
{
	*parsed = false;
	sz i = 0;
	bool negative = false;
	if (i < text.len && (text[i] == '-' || text[i] == '+'))
	{
		negative = text[i] == '-';
		i++;
	}
	if (i >= text.len || text[i] < '0' || text[i] > '9') return 0;

	// The greatest magnitude the sign allows: the greatest long for a
	// positive number, and one more for a negative one, whose smallest
	// value, minus long.min, no positive long holds. Held as an ulong.
	ulong bound = negative ? (ulong)LONG_MAX_VALUE + 1 : (ulong)LONG_MAX_VALUE;
	ulong cutoff = bound / 10;
	int cutlim = (int)(bound % 10);

	// Accumulated as an ulong, so that the magnitude of the smallest long
	// fits. A value past the bound stops growing: the read saturates, like
	// `strtoll` clamps at LONG_MAX and LONG_MIN.
	ulong value = 0;
	while (i < text.len && text[i] >= '0' && text[i] <= '9')
	{
		ulong digit = (ulong)(text[i] - '0');
		if (value > cutoff || (value == cutoff && digit > (ulong)cutlim))
		{
			value = bound;
		}
		else
		{
			value = value * 10 + digit;
		}
		i++;
		*parsed = true;
	}

	if (!negative) return (long)value;
	// The one value past the positive bounds is the smallest long itself.
	if (value > (ulong)LONG_MAX_VALUE) return LONG_MIN_VALUE;
	return -(long)value;
}

// The days of a month of the Gregorian calendar, which is the one PostgreSQL,
// MySQL and SQLite count their dates in.
fn int days_in_month(int year, int month)
{
	const int[] DAYS = { 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 };
	bool leap = (year % 4 == 0 && year % 100 != 0) || year % 400 == 0;
	return DAYS[month - 1] + (month == 2 && leap ? 1 : 0);
}

<*
	Parses the text of a date or a timestamp into its calendar fields.

	Accepted, as PostgreSQL, MySQL and SQLite write them:
	    2026-11-28
	    2026-11-28 09:31:57.904995
	    2026-11-28 09:31:57.904995-03
	    2026-11-28 09:31:57.904995+05:30
	    2026-11-28T09:31:57Z
	The fraction may be shorter than six digits, and digits beyond the
	microseconds are dropped. A date, or a time of day, that does not exist,
	like February 30, is refused.

	When the text carries an offset, has_tz is set and tz_seconds receives it.
	Otherwise tz_seconds is 0, which is the offset of UTC.

	@param s : "The text of the column"
	@param has_tz : "Set when the text carries a time zone offset"
	@param tz_seconds : "The time zone offset in seconds, east of UTC"
	@return "The calendar fields of the date and time, as written"
	@return? PARSE_ERROR : "The text is not a date or a timestamp"
*>
fn DateTime? parse_timestamp(String s, bool* has_tz, int* tz_seconds) <Ts>
{
	*has_tz = false;
	*tz_seconds = 0;

	sz i = 0;
	bool negative_year = false;
	if (i < s.len && (s[i] == '-' || s[i] == '+'))
	{
		negative_year = s[i] == '-';
		i++;
	}

	int year, month, day;
	if (!read_int(s, &i, 1, 6, &year)) return PARSE_ERROR~;
	if (i >= s.len || s[i] != '-') return PARSE_ERROR~;
	i++;
	if (!read_int(s, &i, 1, 2, &month)) return PARSE_ERROR~;
	if (i >= s.len || s[i] != '-') return PARSE_ERROR~;
	i++;
	if (!read_int(s, &i, 1, 2, &day)) return PARSE_ERROR~;
	if (negative_year) year = -year;
	// Beyond the year 9999 the instant no longer fits the microseconds of a
	// DateTime without turning around.
	if (year > 9999) return PARSE_ERROR~;

	int hour = 0;
	int minute = 0;
	int sec = 0;
	int usec = 0;
	bool has_time = false;
	if (i < s.len)
	{
		// The time of day: " HH:MM:SS[.ffffff]"
		if (s[i] != ' ' && s[i] != 'T') return PARSE_ERROR~;
		has_time = true;
		i++;
		if (!read_int(s, &i, 1, 2, &hour)) return PARSE_ERROR~;
		if (i >= s.len || s[i] != ':') return PARSE_ERROR~;
		i++;
		if (!read_int(s, &i, 1, 2, &minute)) return PARSE_ERROR~;
		if (i >= s.len || s[i] != ':') return PARSE_ERROR~;
		i++;
		if (!read_int(s, &i, 1, 2, &sec)) return PARSE_ERROR~;

		if (i < s.len && s[i] == '.')
		{
			i++;
			sz digits = 0;
			while (i < s.len && digits < 6 && s[i] >= '0' && s[i] <= '9')
			{
				usec = usec * 10 + (int)(s[i] - '0');
				i++;
				digits++;
			}
			if (digits == 0) return PARSE_ERROR~;
			// ".5" means 500000 microseconds
			while (digits < 6)
			{
				usec *= 10;
				digits++;
			}
			// Digits beyond the microseconds are dropped.
			while (i < s.len && s[i] >= '0' && s[i] <= '9') i++;
		}
	}

	if (has_time && i < s.len && (s[i] == 'Z' || s[i] == 'z'))
	{
		// The Z of ISO 8601, which only follows a time of day: the time is UTC.
		i++;
		*has_tz = true;
	}
	if (i < s.len)
	{
		// The offset of the time zone: "[+-]HH[:MM[:SS]]"
		if (s[i] != '+' && s[i] != '-') return PARSE_ERROR~;
		int sign = s[i] == '-' ? -1 : 1;
		i++;
		int tz_h, tz_m, tz_s;
		if (!read_int(s, &i, 1, 2, &tz_h)) return PARSE_ERROR~;
		tz_m = 0;
		tz_s = 0;
		if (i < s.len && s[i] == ':')
		{
			i++;
			if (!read_int(s, &i, 2, 2, &tz_m)) return PARSE_ERROR~;
			if (i < s.len && s[i] == ':')
			{
				i++;
				if (!read_int(s, &i, 2, 2, &tz_s)) return PARSE_ERROR~;
			}
		}
		*has_tz = true;
		*tz_seconds = sign * (tz_h * 3600 + tz_m * 60 + tz_s);
	}
	if (i != s.len) return PARSE_ERROR~;

	// The fields are checked before they reach `at`, whose contracts would
	// otherwise panic at runtime.
	if (month < 1 || month > 12 || day < 1 || day > days_in_month(year, month)) return PARSE_ERROR~;
	if (hour > 23 || minute > 59 || sec > 59) return PARSE_ERROR~;
	if (*tz_seconds < -12 * 3600 || *tz_seconds > 14 * 3600) return PARSE_ERROR~;

	return datetime::at(year, Month::from_ordinal(month - 1), day, hour, minute, sec, usec);
}

// ---------------------------------------------------------------------------
// PostgreSQL arrays
//
// The text of a column that is a PostgreSQL array: {1,2,3}, or {"a b","c\"d"}.
// An element is written without quotes, or between double quotes when it is
// empty, or has blanks, commas, quotes, braces or backslashes. Inside the
// quotes a backslash escapes the next character: \n, \t, \r, \b and \f stand
// for the control characters, and \ooo for any other byte.
// ---------------------------------------------------------------------------

// Skips the blanks that PostgreSQL allows around the elements of an array.
fn sz skip_blanks(String s, sz i) <Ar>
{
	while (i < s.len && (s[i] == ' ' || s[i] == '\t')) i++;
	return i;
}

<*
	Finds the element that starts at `at`, after the blanks.

	@param start : "Receives the position of the first character of the element, which is the opening quote of a quoted element"
	@param quoted : "Receives whether the element is between quotes"
	@return "The position right after the element: after its closing quote, or at the first blank or comma that follows it, or the end of the text"
	@return? PARSE_ERROR : "There is no element, a quoted element is not terminated, or an element without quotes has a character that only a quoted element can have"
*>
fn sz? find_array_element(String s, sz at, sz* start, bool* quoted) <Ar>
{
	at = skip_blanks(s, at);
	if (at >= s.len) return PARSE_ERROR~;
	*start = at;
	*quoted = s[at] == '"';
	if (*quoted)
	{
		at++;
		while (at < s.len && s[at] != '"')
		{
			// A backslash escapes the next character, a quote included.
			if (s[at] == '\\' && at + 1 < s.len) at++;
			at++;
		}
		if (at >= s.len) return PARSE_ERROR~;
		return at + 1;
	}

	while (at < s.len && s[at] != ',' && s[at] != ' ' && s[at] != '\t') at++;
	// A quote, a brace or a backslash in an element without quotes shows that
	// the text is an array of more than one dimension, or is damaged.
	for (sz k = *start; k < at; k++)
	{
		char c = s[k];
		if (c == '"' || c == '{' || c == '}' || c == '\\') return PARSE_ERROR~;
	}
	return at;
}

// Copies the text between the quotes of a quoted element, without the
// escapes. The copy is taken from `allocator`.
fn String unquote_element(Allocator allocator, String quoted) <Ar>
{
	String text = quoted[1 : quoted.len - 2];
	char[] out = alloc::new_array(allocator, char, unescape_element(text, {}));
	unescape_element(text, out);
	return (String)out;
}

// Writes `text` to `out` without the escapes of an element of an array, and
// answers the length of the result. When `out` is empty nothing is written,
// and only the length is answered.
fn sz unescape_element(String text, char[] out) <Ar>
{
	sz len = 0;
	for (sz i = 0; i < text.len; i++)
	{
		char c = text[i];
		if (c == '\\' && i + 1 < text.len)
		{
			i++;
			c = text[i];
			if (c == 'b') c = '\b';
			if (c == 'f') c = '\f';
			if (c == 'n') c = '\n';
			if (c == 'r') c = '\r';
			if (c == 't') c = '\t';
			if (c >= '0' && c <= '7')
			{
				// An octal number of one to three digits: the byte itself.
				int value = (int)c - '0';
				sz digits = 1;
				while (digits < 3 && i + 1 < text.len && text[i + 1] >= '0' && text[i + 1] <= '7')
				{
					i++;
					value = value * 8 + (int)(text[i] - '0');
					digits++;
				}
				c = (char)(value % 256);
			}
		}
		if (out.len > 0) out[len] = c;
		len++;
	}
	return len;
}

<*
	Parses the text of a PostgreSQL array into a slice: {1,2,3}, or
	{"a b","c\"d"}.

	An element of the array that is NULL has no place in a slice, and is
	refused: NULL elements have to be selected out in the query, or the array
	read as text. An array of more than one dimension is refused as well.

	Nothing is allocated before the whole text is known to be an array of
	`Ar`, so a text that only looks like one costs nothing but the walk over
	it. What the `decode` of a custom type keeps is the exception: an element
	decoded before one that fails has no one left to release it.

	The array and its strings are on the heap. `parse_array_in` takes them
	from an allocator of the caller's.

	@param raw : "The text of the column"
	@return "The elements of the array, on the heap"
	@return? PARSE_ERROR : "The text is not a one-dimensional array of Ar, or an element is NULL"
*>
fn Ar[]? parse_array(String raw) <Ar>
{
	return parse_array_in(mem, raw);
}

<*
	Same as `parse_array`, with the array and the strings of its elements
	taken from `allocator`.

	@param allocator : "The allocator the array and its strings are taken from"
	@param raw : "The text of the column"
	@return "The elements of the array"
	@return? PARSE_ERROR : "The text is not a one-dimensional array of Ar, or an element is NULL"
*>
fn Ar[]? parse_array_in(Allocator allocator, String raw) <Ar>
{
	return parse_array_policy_in(allocator, raw, false);
}

<*
	Parses the text of a PostgreSQL array the lenient way: as `parse_array`
	does, except that an element that is the bare word NULL is read as the
	empty value of the element type — an empty string for `String` and
	`ZString`, zero for a number, false for a bool — instead of being refused
	with PARSE_ERROR.

	This is the unwrap-or-default policy, for a caller whose contract answers
	the empty value where the strict policy refuses. Everything else of the
	parser is the same: quoted commas and escapes are resolved, the text is
	walked within bounds, an array of more than one dimension is still
	refused, and nothing is allocated before the whole text is known to be an
	array of `Ar`.

	@param raw : "The text of the column"
	@return "The elements of the array, on the heap"
	@return? PARSE_ERROR : "The text is not a one-dimensional array of Ar"
*>
fn Ar[]? parse_array_lenient(String raw) <Ar>
{
	return parse_array_lenient_in(mem, raw);
}

<*
	Same as `parse_array_lenient`, with the array and the strings of its
	elements taken from `allocator`.

	@param allocator : "The allocator the array and its strings are taken from"
	@param raw : "The text of the column"
	@return "The elements of the array"
	@return? PARSE_ERROR : "The text is not a one-dimensional array of Ar"
*>
fn Ar[]? parse_array_lenient_in(Allocator allocator, String raw) <Ar>
{
	return parse_array_policy_in(allocator, raw, true);
}

// The one walk both policies run: the checks and the reads of the elements
// are the same, and the bare word NULL is the only place where they part.
// The strict policy refuses it, the lenient one reads it as the empty value.
fn Ar[]? parse_array_policy_in(Allocator allocator, String raw, bool lenient) <Ar>
{
	if (raw.len < 2 || raw[0] != '{' || raw[raw.len - 1] != '}') return PARSE_ERROR~;
	String body = raw[1 : raw.len - 2];
	Ar[] empty = {};
	if (body.len == 0) return empty;

	// A first pass checks every element, and counts them.
	sz count = 0;
	sz i = 0;
	while (true)
	{
		i = check_array_element(allocator, body, i, lenient)!;
		count++;
		i = skip_blanks(body, i);
		if (i >= body.len) break;
		if (body[i] != ',') return PARSE_ERROR~;
		i++;
	}

	// A second pass reads the elements. What the first pass tried as a value
	// cannot fail here. What it left to this pass can: an element between
	// quotes, or a value of a type that keeps something. A fault is passed
	// on, with what was read released.
	Ar[] out = alloc::new_array(allocator, Ar, count);
	i = 0;
	for (sz k = 0; k < count; k++)
	{
		sz? end = read_array_element(allocator, body, i, &out[k], lenient);
		if (catch err = end)
		{
			release_array(allocator, out, k);
			return err~;
		}
		// The comma to the next element, which the first pass checked.
		i = skip_blanks(body, end) + 1;
	}
	return out;
}

// Checks the element that starts at `at`, without keeping anything of it.
//
// The element is only tried as a value of a type whose conversion keeps
// nothing. A string is the text of the element, as it is; a `ZString` is a
// copy of it, which any text is; and a custom type reads its text with its
// `decode`, which may keep something of its own. For these, the value is
// read by the second pass alone, which releases what it read if one fails.
//
// A bare NULL element is refused, unless `lenient` says it reads as the
// empty value of the element type.
//
// @return "The position right after the element"
// @return? PARSE_ERROR : "The element is not an `Ar`, or is NULL and the policy is strict"
fn sz? check_array_element(Allocator allocator, String s, sz at, bool lenient) <Ar>
{
	(void)allocator;
	sz start;
	bool quoted;
	sz end = find_array_element(s, at, &start, &quoted)!;
	if (quoted) return end;

	String element = s[start : end - start];
	if (element == "NULL")
	{
		if (!lenient) return PARSE_ERROR~;
		return end;
	}
	$if Ar != String &&& Ar != ZString &&& !has_decode(Ar):
		Ar value = {};
		convert_element(allocator, &value, element)!;
	$endif
	return end;
}

// Reads the element that starts at `at` into `*out`: the text of an element
// between quotes, without its escapes, or the value of the text of one without.
// What it keeps is taken from `allocator`. A bare NULL element reads as the
// empty value of the element type when `lenient` says so, and is refused
// otherwise.
//
// @return "The position right after the element"
// @return? PARSE_ERROR : "The element is not an `Ar`, or is NULL and the policy is strict"
fn sz? read_array_element(Allocator allocator, String s, sz at, Ar* out, bool lenient) <Ar>
{
	sz start;
	bool quoted;
	sz end = find_array_element(s, at, &start, &quoted)!;
	String element = s[start : end - start];
	if (!quoted)
	{
		// The bare word NULL, read as the empty value of the element type:
		// an empty string that owns nothing, a zero, a false.
		if (element == "NULL")
		{
			if (!lenient) return PARSE_ERROR~;
			*out = (Ar){};
			return end;
		}
		$if Ar == String:
			*out = element.copy(allocator);
		$else
			convert_element(allocator, out, element)!;
		$endif
		return end;
	}

	// The copy of the text of the element belongs to a string. For any other
	// type it is only read, and released.
	String text = unquote_element(allocator, element);
	$if Ar == String:
		*out = text;
	$else
		defer alloc::free(allocator, text.ptr);
		convert_element(allocator, out, text)!;
	$endif
	return end;
}

// Releases the first `count` elements of an array whose reading failed, and
// the array itself, to `allocator`, which they were taken from.
fn void release_array(Allocator allocator, Ar[] out, sz count) <Ar>
{
	(void)count;
	$if Ar == String:
		for (sz k = 0; k < count; k++)
		{
			alloc::free(allocator, out[k].ptr);
		}
	$endif
	$if Ar == ZString:
		for (sz k = 0; k < count; k++)
		{
			alloc::free(allocator, out[k]);
		}
	$endif
	alloc::free(allocator, out.ptr);
}

// Converts one element of an array from its text. The type `Ar` is any of the
// types a column is read into; a custom type reads its text with its `decode`
// method. The zero-ended copy a `decode` reads is taken from `allocator`, and
// released at once.
fn void? convert_element(Allocator allocator, Ar* out, String element) <Ar>
{
	(void)allocator;
	$if Ar == String:
		// Not used: the elements of an array of strings are copied by
		// `read_array_element`. The branch keeps the group of `Ar` valid.
		*out = element;
	$else
		$if Ar == ZString:
			*out = element.zstr_copy(allocator);
		$else
			$if Ar == bool:
				*out = (element == "t" || element == "true" || element == "1");
			$else
				$if Ar == double:
					double? parsed = element.to_double();
					if (catch parsed) return PARSE_ERROR~;
					*out = parsed;
				$else
					$if Ar == float:
						float? parsed = element.to_float();
						if (catch parsed) return PARSE_ERROR~;
						*out = parsed;
					$else
						$if Ar == DateTime:
							bool has_tz = false;
							int tz = 0;
							*out = parse_timestamp{int}(element, &has_tz, &tz)!;
						$else
							$if Ar == TzDateTime:
								bool has_tz = false;
								int tz = 0;
								*out = (parse_timestamp{int}(element, &has_tz, &tz)!).with_gmt_offset(tz);
							$else
								$if Ar::kind == TypeKind.STRUCT || Ar::kind == TypeKind.UNION
										|| Ar::kind == TypeKind.TYPEDEF || Ar::kind == TypeKind.ENUM:
									ZString copy = element.zstr_copy(allocator);
									defer alloc::free(allocator, copy);
									out.decode(copy)!;
								$else
									if (!is_decimal_integer(element)) return PARSE_ERROR~;
									Ar? parsed = string::to_integer{Ar}(element);
									if (catch parsed) return PARSE_ERROR~;
									*out = parsed;
								$endif
							$endif
						$endif
					$endif
				$endif
			$endif
		$endif
	$endif
}
