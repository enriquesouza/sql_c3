module sql;

import std::collections::maybe;
import std::time;
import std::time::datetime;

fn int? read_int(String s, sz* i, int min_digits, int max_digits)
{
	sz start = *i;
	if (start < 0)
	{
		return PARSE_ERROR~;
	}
	sz count = 0;
	if (start < s.len && max_digits > 0)
	{
		sz avail = s.len - start;
		if (avail > (sz)max_digits)
		{
			avail = (sz)max_digits;
		}
		foreach (c : s[start : avail])
		{
			if (!c.is_digit())
			{
				break;
			}
			count++;
		}
	}
	if (count < min_digits)
	{
		return PARSE_ERROR~;
	}
	if (count == 0)
	{
		*i = start;
		return 0;
	}
	int? value = s[start : count].to_int();
	if (catch value)
	{
		return PARSE_ERROR~;
	}
	*i = start + count;
	return value;
}

fn bool is_decimal_integer(String text)
{
	if (text.len == 0)
	{
		return false;
	}
	String digits = text;
	if (text[0] == '-' || text[0] == '+')
	{
		if (text.len == 1)
		{
			return false;
		}
		digits = text[1..];
	}
	foreach (c : digits)
	{
		if (!c.is_digit())
		{
			return false;
		}
	}
	return true;
}

<*
	Reads the long that `text` starts with, with the semantics of `strtoll`:
	an optional sign, and then leading digits only — the first character that
	is no digit ends the read. It is locale-free, and a value that does not
	fit a long is clamped to its bounds instead of refused.

	An empty text, a lone sign, or a text that starts with anything else
	answers `PARSE_ERROR~`. This is the piece of the unwrap-or-default policy
	(the lenient doors, `parse_array_lenient` and `@scan_field_or_default`)
	that reads a number of a column whose text may say more than a number.

	@param text : "The text to read from"
	@return "The value of the leading digits, clamped to the bounds of long"
	@return? PARSE_ERROR : "The text does not start with a signed run of digits"
*>
fn long? to_long_saturating(String text)
{
	if (text.len == 0)
	{
		return PARSE_ERROR~;
	}
	bool negative = text[0] == '-';
	String digits = text;
	sz sign_len = 0;
	if (text[0] == '-' || text[0] == '+')
	{
		if (text.len == 1)
		{
			return PARSE_ERROR~;
		}
		digits = text[1..];
		sign_len = 1;
	}
	sz digit_count = 0;
	foreach (c : digits)
	{
		if (!c.is_digit())
		{
			break;
		}
		digit_count++;
	}
	if (digit_count == 0)
	{
		return PARSE_ERROR~;
	}
	long? value = text[:sign_len + digit_count].to_long();
	if (catch err = value)
	{
		if (err == string::INTEGER_OVERFLOW)
		{
			if (negative)
			{
				return long::min;
			}
			return long::max;
		}
		return PARSE_ERROR~;
	}
	return value;
}

fn bool is_leap_year(int year)
{
	return (year % 4 == 0 && year % 100 != 0) || year % 400 == 0;
}

fn int days_in_month(int year, int month)
{
	if (month < 1 || month > 12)
	{
		return 0;
	}
	Month m = Month::from_ordinal(month - 1);
	if (m.leap && is_leap_year(year))
	{
		return m.days + 1;
	}
	return m.days;
}

fn ushort year_day_of(int year, int month, int day)
{
	int total = day - 1;
	foreach (m : Month::values[:month - 1])
	{
		total += m.days;
		if (m.leap && is_leap_year(year))
		{
			total++;
		}
	}
	return (ushort)total;
}

fn long days_from_civil(int year, int month, int day)
{
	long y = (long)year;
	if (month <= 2)
	{
		y--;
	}
	long era;
	if (y >= 0)
	{
		era = y / 400;
	}
	else
	{
		era = (y - 399) / 400;
	}
	long yoe = y - era * 400;
	long m_adj;
	if (month > 2)
	{
		m_adj = (long)month - 3;
	}
	else
	{
		m_adj = (long)month + 9;
	}
	long doy = (153 * m_adj + 2) / 5 + (long)day - 1;
	long doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
	return era * 146097 + doe - 719468;
}

fn DateTime build_datetime(int year, int month, int day, int hour, int minute, int sec, int usec)
{
	long days = days_from_civil(year, month, day);
	long secs = days * 86400L + (long)hour * 3600L + (long)minute * 60L + (long)sec;
	Time t = (Time)(secs * 1_000_000L + (long)usec);
	int wday = (int)(((days + 3) % 7 + 7) % 7);
	return {
		.usec = usec,
		.sec = (char)sec,
		.min = (char)minute,
		.hour = (char)hour,
		.day = (char)day,
		.month = Month::from_ordinal(month - 1),
		.weekday = Weekday::from_ordinal(wday),
		.year = year,
		.year_day = year_day_of(year, month, day),
		.time = t,
	};
}

struct ParsedTimestamp
{
	DateTime wall;
	Maybe{int} tz_seconds;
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

	When the text carries an offset, `tz_seconds` holds it.

	@param s : "The text of the column"
	@return "The calendar fields and optional time zone offset"
	@return? PARSE_ERROR : "The text is not a date or a timestamp"
*>
fn ParsedTimestamp? parse_timestamp(String s)
{
	sz i = 0;
	bool negative_year = false;
	if (i < s.len && (s[i] == '-' || s[i] == '+'))
	{
		negative_year = s[i] == '-';
		i++;
	}

	int year = read_int(s, &i, 1, 6)!;
	if (i >= s.len || s[i] != '-')
	{
		return PARSE_ERROR~;
	}
	i++;
	int month = read_int(s, &i, 1, 2)!;
	if (i >= s.len || s[i] != '-')
	{
		return PARSE_ERROR~;
	}
	i++;
	int day = read_int(s, &i, 1, 2)!;
	if (negative_year)
	{
		year = -year;
	}
	if (year < -9999 || year > 9999)
	{
		return PARSE_ERROR~;
	}

	int hour = 0;
	int minute = 0;
	int sec = 0;
	int usec = 0;
	bool has_time = false;
	if (i < s.len)
	{
		if (s[i] != ' ' && s[i] != 'T')
		{
			return PARSE_ERROR~;
		}
		has_time = true;
		i++;
		hour = read_int(s, &i, 1, 2)!;
		if (i >= s.len || s[i] != ':')
		{
			return PARSE_ERROR~;
		}
		i++;
		minute = read_int(s, &i, 1, 2)!;
		if (i >= s.len || s[i] != ':')
		{
			return PARSE_ERROR~;
		}
		i++;
		sec = read_int(s, &i, 1, 2)!;

		if (i < s.len && s[i] == '.')
		{
			i++;
			if (i >= s.len)
			{
				return PARSE_ERROR~;
			}
			sz frac_start = i;
			foreach (c : s[frac_start..])
			{
				if (!c.is_digit())
				{
					break;
				}
				i++;
			}
			sz digits = i - frac_start;
			if (digits == 0)
			{
				return PARSE_ERROR~;
			}
			sz used = min(digits, (sz)6);
			int? parsed_usec = s[frac_start : used].to_int();
			if (catch parsed_usec)
			{
				return PARSE_ERROR~;
			}
			usec = parsed_usec;
			while (used < 6)
			{
				usec *= 10;
				used++;
			}
		}
	}

	Maybe{int} tz_seconds = {};
	if (has_time && i < s.len && (s[i] == 'Z' || s[i] == 'z'))
	{
		i++;
		tz_seconds.set(0);
	}
	else if (i < s.len)
	{
		if (s[i] != '+' && s[i] != '-')
		{
			return PARSE_ERROR~;
		}
		int sign = 1;
		if (s[i] == '-')
		{
			sign = -1;
		}
		i++;
		int tz_h = read_int(s, &i, 1, 2)!;
		int tz_m = 0;
		int tz_s = 0;
		if (i < s.len && s[i] == ':')
		{
			i++;
			tz_m = read_int(s, &i, 2, 2)!;
			if (i < s.len && s[i] == ':')
			{
				i++;
				tz_s = read_int(s, &i, 2, 2)!;
			}
		}
		if (tz_m > 59 || tz_s > 59)
		{
			return PARSE_ERROR~;
		}
		int offset = sign * (tz_h * 3600 + tz_m * 60 + tz_s);
		if (offset < -12 * 3600 || offset > 14 * 3600)
		{
			return PARSE_ERROR~;
		}
		tz_seconds.set(offset);
	}
	if (i != s.len)
	{
		return PARSE_ERROR~;
	}

	if (month < 1 || month > 12 || day < 1 || day > days_in_month(year, month))
	{
		return PARSE_ERROR~;
	}
	if (hour > 23 || minute > 59 || sec > 59)
	{
		return PARSE_ERROR~;
	}

	return {
		.wall = build_datetime(year, month, day, hour, minute, sec, usec),
		.tz_seconds = tz_seconds,
	};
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

fn sz skip_blanks(String s, sz i) <Ar>
{
	if (i < 0 || i >= s.len)
	{
		return i;
	}
	return s.len - s[i..].trim_left(" \t").len;
}

struct ArrayElement
{
	sz start;
	sz end;
	bool quoted;
}

<*
	Finds the element that starts at `at`, after the blanks.

	@return "The element's start, end, and whether it is between quotes"
	@return? PARSE_ERROR : "There is no element, a quoted element is not terminated, or an element without quotes has a character that only a quoted element can have"
*>
fn ArrayElement? find_array_element(String s, sz at) <Ar>
{
	sz start = skip_blanks(s, at);
	if (start < 0 || start >= s.len)
	{
		return PARSE_ERROR~;
	}
	if (s[start] == '"')
	{
		if (start + 1 >= s.len)
		{
			return PARSE_ERROR~;
		}
		bool escaped = false;
		foreach (offset, c : s[start + 1..])
		{
			if (escaped)
			{
				escaped = false;
				continue;
			}
			if (c == '\\')
			{
				escaped = true;
				continue;
			}
			if (c == '"')
			{
				return { .start = start, .end = start + 1 + offset + 1, .quoted = true };
			}
		}
		return PARSE_ERROR~;
	}

	sz end = start + (s[start..].index_of_chars(", \t") ?? (s.len - start));
	if (@ok(s[start : end - start].index_of_chars("\"{\\}")))
	{
		return PARSE_ERROR~;
	}
	return { .start = start, .end = end, .quoted = false };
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
	String rest = text;
	while (try slash = rest.index_of_char('\\'))
	{
		if (slash > 0)
		{
			if (out.len > 0)
			{
				out[len : slash] = rest[:slash];
			}
			len += slash;
		}
		rest = rest[slash + 1..];
		if (rest.len == 0)
		{
			if (out.len > 0)
			{
				out[len] = '\\';
			}
			len++;
			break;
		}
		char c = rest[0];
		sz consumed = 1;
		switch (c)
		{
			case 'b':
				c = '\b';
			case 'f':
				c = '\f';
			case 'n':
				c = '\n';
			case 'r':
				c = '\r';
			case 't':
				c = '\t';
			default:
				if (c.is_odigit())
				{
					sz digits = 0;
					foreach (digit : rest)
					{
						if (digits == 3 || !digit.is_odigit())
						{
							break;
						}
						digits++;
					}
					int value = rest[:digits].to_int(8) ?? 0;
					c = (char)(value % 256);
					consumed = digits;
				}
		}
		if (out.len > 0)
		{
			out[len] = c;
		}
		len++;
		rest = rest[consumed..];
	}
	if (rest.len > 0)
	{
		if (out.len > 0)
		{
			out[len : rest.len] = rest[..];
		}
		len += rest.len;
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
	if (!raw.starts_with("{") || !raw.ends_with("}"))
	{
		return PARSE_ERROR~;
	}
	String body = raw.strip_prefix("{").strip_suffix("}");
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
	foreach (k, &slot : out)
	{
		sz? end = read_array_element(allocator, body, i, slot, lenient);
		if (catch err = end)
		{
			release_array(allocator, out, k);
			return err~;
		}
		i = skip_blanks(body, end) + 1;
	}
	return out;
}

fn sz? check_array_element(Allocator allocator @unused, String s, sz at, bool lenient) <Ar>
{
	ArrayElement elem = find_array_element(s, at)!;
	if (elem.quoted)
	{
		return elem.end;
	}

	String element = s[elem.start : elem.end - elem.start];
	if (element == "NULL")
	{
		if (!lenient)
		{
			return PARSE_ERROR~;
		}
		return elem.end;
	}
	$if Ar != String &&& Ar != ZString &&& !has_decode(Ar):
		(void)convert_element{Ar}(allocator, element)!;
	$endif
	return elem.end;
}

fn sz? read_array_element(Allocator allocator, String s, sz at, Ar* out, bool lenient) <Ar>
{
	ArrayElement elem = find_array_element(s, at)!;
	String element = s[elem.start : elem.end - elem.start];
	if (!elem.quoted)
	{
		if (element == "NULL")
		{
			if (!lenient)
			{
				return PARSE_ERROR~;
			}
			*out = (Ar){};
			return elem.end;
		}
		$if Ar == String:
			*out = element.copy(allocator);
		$else
			*out = convert_element{Ar}(allocator, element)!;
		$endif
		return elem.end;
	}

	String text = unquote_element(allocator, element);
	$if Ar == String:
		*out = text;
	$else
		defer alloc::free(allocator, text.ptr);
		*out = convert_element{Ar}(allocator, text)!;
	$endif
	return elem.end;
}

fn void release_array(Allocator allocator, Ar[] out, sz count @unused) <Ar>
{
	$if Ar == String:
		foreach (item : out[:count])
		{
			alloc::free(allocator, item.ptr);
		}
	$endif
	$if Ar == ZString:
		foreach (item : out[:count])
		{
			alloc::free(allocator, item);
		}
	$endif
	alloc::free(allocator, out.ptr);
}

fn Ar? convert_element(Allocator allocator @unused, String element) <Ar>
{
	$if Ar == String:
		return element;
	$else
		$if Ar == ZString:
			return element.zstr_copy(allocator);
		$else
			$if Ar == bool:
				return element == "t" || element == "true" || element == "1";
			$else
				$if Ar == double:
					double? parsed = element.to_double();
					if (catch parsed)
					{
						return PARSE_ERROR~;
					}
					return parsed;
				$else
					$if Ar == float:
						float? parsed = element.to_float();
						if (catch parsed)
						{
							return PARSE_ERROR~;
						}
						return parsed;
					$else
						$if Ar == DateTime:
							return parse_timestamp(element)!.wall;
						$else
							$if Ar == TzDateTime:
								ParsedTimestamp parsed = parse_timestamp(element)!;
								return parsed.wall.with_gmt_offset(parsed.tz_seconds.get() ?? 0);
							$else
								$if Ar::kind == TypeKind.STRUCT || Ar::kind == TypeKind.UNION
										|| Ar::kind == TypeKind.TYPEDEF || Ar::kind == TypeKind.ENUM:
									Ar value = {};
									value.decode(element)!;
									return value;
								$else
									if (!is_decimal_integer(element))
									{
										return PARSE_ERROR~;
									}
									Ar? parsed = string::to_integer{Ar}(element);
									if (catch parsed)
									{
										return PARSE_ERROR~;
									}
									return parsed;
								$endif
							$endif
						$endif
					$endif
				$endif
			$endif
		$endif
	$endif
}
