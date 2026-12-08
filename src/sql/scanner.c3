module sql;

import std::time;
import std::time::datetime;

// ---------------------------------------------------------------------------
// Column mapping tags, read by `@scan_struct` and `scan_row`
// ---------------------------------------------------------------------------

// Maps a struct field to a column with a different name:
//     String group @SqlName("grp");
attrmacro @SqlName(value) = @tag("sql_name", value);

// Leaves a struct field untouched when scanning:
//     String secret @SqlOmit;
attrmacro @SqlOmit = @tag("sql_omit", true);

// Reads a JSONB (or JSON text) column into a native struct or Object* field,
// parsing the cell through json_c3 inside the reflection — the app never calls
// json. The field is one column leaf, not a struct walked field by field:
//     PricesDocument prices @SqlJsonb;
//     Object* payload;            // Object* is inferred, no tag needed
attrmacro @SqlJsonb = @tag("sql_jsonb", true);

// ---------------------------------------------------------------------------
// Binding parameters
// ---------------------------------------------------------------------------

<*
	Tells whether a parameter was passed as a null pointer. That is how a SQL
	NULL parameter is given to `query` and `exec`.

	An argument of a parameter is passed by reference, so the `any` points at
	the variable or at the temporary copy that holds it. For a pointer argument,
	the NULL is in what the `any` points to, and not in the `any` itself.
*>
fn bool param_is_null(any value)
{
	if (value.type.kind != TypeKind.POINTER) return false;
	return *(void**)value.ptr == null;
}

<*
	The value a parameter carries, for the driver to bind.

	A parameter that is a pointer stands for the value it points to, or for a
	SQL NULL when it points to nothing: that is how a nullable column is
	written, as a `String*` or a `double*`. The `any` of an argument points at
	the argument itself, so for a pointer it points at the pointer. This
	answers the `any` of what is to be bound: the value the pointer points to,
	when there is one.

	A pointer that is null is answered as it came, and `param_is_null` tells
	it apart. A `char*` is a zero-ended text, and is answered as it came.
*>
fn any param_value(any value)
{
	while (value.type.kind == TypeKind.POINTER && value.type.inner != char::typeid)
	{
		void* pointed = *(void**)value.ptr;
		if (pointed == null) break;
		value = any_make(pointed, value.type.inner);
	}
	return value;
}

// ---------------------------------------------------------------------------
// Scanning into `any` destinations
// ---------------------------------------------------------------------------

<*
	Writes `value` through `dest`, which must point at a `Ty` or at a `Ty*`.

	- A `Ty` receives the value, or its zero value when the column is NULL.
	- A `Ty*` is set to null when the column is NULL. Otherwise it receives the
	  value, allocating the pointee from `allocator` if the pointer was null.

	A destination that already holds a value is written over: what it held is
	not released, and a value on the heap — a string, an array — is leaked. A
	fresh destination, or one whose value was released with `@free_scanned`,
	is what a scan wants.

	@return? TYPE_MISMATCH : "dest points at neither a Ty nor a Ty pointer"
*>
fn void? store(Allocator allocator, Ty value, bool is_null, any dest) <Ty>
{
	if (dest.type == Ty*::typeid)
	{
		Ty** slot = dest.ptr;
		if (is_null)
		{
			*slot = null;
		}
		else
		{
			if (*slot == null) *slot = alloc::new(allocator, Ty);
			**slot = value;
		}
		return;
	}
	if (dest.type != Ty::typeid) return TYPE_MISMATCH~;

	Ty* slot = dest.ptr;
	if (is_null)
	{
		*slot = (Ty){};
	}
	else
	{
		*slot = value;
	}
}

// Parses `raw` as the integer type `Num` before storing it. Nothing is parsed
// when the column is NULL, since there is no text to parse.
fn void? convert_number(Allocator allocator, String raw, bool is_null, any dest) <Num>
{
	if (is_null)
	{
		Num zero = {};
		store{Num}(allocator, zero, true, dest)!;
		return;
	}
	if (!is_decimal_integer(raw)) return PARSE_ERROR~;
	Num? parsed = string::to_integer{Num}(raw);
	if (catch parsed) return PARSE_ERROR~;
	return store{Num}(allocator, parsed, false, dest);
}

// Same as `convert_number`, for `float` and `double`.
fn void? convert_float(Allocator allocator, String raw, bool is_null, any dest) <Flt>
{
	if (is_null)
	{
		Flt zero = {};
		store{Flt}(allocator, zero, true, dest)!;
		return;
	}
	$if Flt == double:
		double? parsed = raw.to_double();
		if (catch parsed) return PARSE_ERROR~;
		return store{double}(allocator, parsed, false, dest);
	$else
		float? parsed = raw.to_float();
		if (catch parsed) return PARSE_ERROR~;
		return store{float}(allocator, parsed, false, dest);
	$endif
}

// Parses `raw` as a date or a timestamp of the type `Ts`, which is `DateTime`
// or `TzDateTime`, before storing it.
fn void? convert_timestamp(Allocator allocator, String raw, bool is_null, any dest) <Ts>
{
	if (is_null)
	{
		Ts zero = {};
		store{Ts}(allocator, zero, true, dest)!;
		return;
	}

	bool has_tz = false;
	int tz = 0;
	DateTime wall = parse_timestamp(raw, &has_tz, &tz)!;
	$if Ts == TzDateTime:
		store{TzDateTime}(allocator, wall.with_gmt_offset(tz), false, dest)!;
	$else
		store{DateTime}(allocator, wall, false, dest)!;
	$endif
}

// Parses `raw` as a PostgreSQL array of the element type `Ar`, which is
// `long`, `int`, `double`, `bool` or `String`, before storing the array, which
// is taken from `allocator` with its strings.
fn void? convert_array(Allocator allocator, String raw, bool is_null, any dest) <Ar>
{
	if (is_null)
	{
		Ar[] empty = {};
		store{Ar[]}(allocator, empty, true, dest)!;
		return;
	}
	Ar[] parsed = parse_array_in{Ar}(allocator, raw)!;
	if (catch err = store{Ar[]}(allocator, parsed, false, dest))
	{
		if (parsed.ptr != null) release_array{Ar}(allocator, parsed, parsed.len);
		return err~;
	}
}

// True when `t` is `Ty` itself, or a pointer to `Ty`, and no other type.
fn bool is_exact(typeid t) <Ty>
{
	return t == Ty::typeid || t == Ty*::typeid;
}

<*
	Converts the text of one column into the value that `dest` points to.

	Supported destinations, each either by value or by pointer: `String`,
	`ZString`, `bool`, the integer types, the float types, `DateTime`,
	`TzDateTime`, and the slices `long[]`, `int[]`, `double[]`, `bool[]` and
	`String[]`. A destination of any other type, and a pointer to one, has to
	implement the `Scannable` interface.

	The type of the destination is matched exactly. A struct or a typedef that
	has one of the types above as an inline member is another type, and has
	to implement `Scannable` itself: `TzDateTime`, for one, has an inline
	`DateTime`, and is read by its own rule.

	A NULL column sets a pointer to null, and a value to the zero value of
	its type. `decode` is not called for a NULL column.

	Strings are copied to the heap, so they remain valid after the result is
	closed. The caller owns them and releases them with `mem::free` on the
	`ptr` of the `String`, or on the `ZString` itself. The elements of an
	array of strings are owned the same way.

	@param raw : "The text of the column, empty when the column is NULL"
	@param is_null : "Whether the column is NULL"
	@param dest : "Pointer to the variable that receives the value"
	@return? UNSUPPORTED_SCAN_TYPE : "The destination type is not supported"
	@return? PARSE_ERROR : "The text of the column is not a value of the destination type"
*>
fn void? convert_value(String raw, bool is_null, any dest)
{
	convert_value_in(mem, raw, is_null, dest)!;
}

<*
	Same as `convert_value`, with every copy taken from `allocator`: the
	strings, the pointees of pointers, the arrays and their strings. What the
	`decode` of a custom type keeps is not among them: it is taken from
	whichever allocator that `decode` uses, and released by its own type.

	An arena answers a row this way in one piece, released at once. When the
	allocator is not `mem`, nothing of the value is released with
	`mem::free`, nor with `@free_scanned`: it is the allocator's to release.

	@param allocator : "The allocator the copies are taken from"
	@param raw : "The text of the column, empty when the column is NULL"
	@param is_null : "Whether the column is NULL"
	@param dest : "Pointer to the variable that receives the value"
	@return? UNSUPPORTED_SCAN_TYPE : "The destination type is not supported"
	@return? PARSE_ERROR : "The text of the column is not a value of the destination type"
*>
fn void? convert_value_in(Allocator allocator, String raw, bool is_null, any dest)
{
	typeid t = dest.type;

	// The types are matched one by one, and not with a `switch` on the
	// typeid: a case of such a switch also matches every type that has the
	// type of the case as an inline member, and `TzDateTime` would then be
	// read as the `DateTime` it inlines.
	if (is_exact{String}(t))
	{
		if (is_null)
		{
			String empty = {};
			store{String}(allocator, empty, true, dest)!;
		}
		else
		{
			store{String}(allocator, raw.copy(allocator), false, dest)!;
		}
		return;
	}

	if (is_exact{ZString}(t))
	{
		if (is_null)
		{
			ZString empty = null;
			store{ZString}(allocator, empty, true, dest)!;
		}
		else
		{
			store{ZString}(allocator, raw.zstr_copy(allocator), false, dest)!;
		}
		return;
	}

	if (is_exact{bool}(t))
	{
		store{bool}(allocator, raw == "1" || raw == "t" || raw == "true", is_null, dest)!;
		return;
	}

	if (is_exact{char}(t))    { convert_number{char}(allocator, raw, is_null, dest)!; return; }
	if (is_exact{ichar}(t))   { convert_number{ichar}(allocator, raw, is_null, dest)!; return; }
	if (is_exact{short}(t))   { convert_number{short}(allocator, raw, is_null, dest)!; return; }
	if (is_exact{ushort}(t))  { convert_number{ushort}(allocator, raw, is_null, dest)!; return; }
	if (is_exact{int}(t))     { convert_number{int}(allocator, raw, is_null, dest)!; return; }
	if (is_exact{uint}(t))    { convert_number{uint}(allocator, raw, is_null, dest)!; return; }
	if (is_exact{long}(t))    { convert_number{long}(allocator, raw, is_null, dest)!; return; }
	if (is_exact{ulong}(t))   { convert_number{ulong}(allocator, raw, is_null, dest)!; return; }
	if (is_exact{int128}(t))  { convert_number{int128}(allocator, raw, is_null, dest)!; return; }
	if (is_exact{uint128}(t)) { convert_number{uint128}(allocator, raw, is_null, dest)!; return; }

	if (is_exact{double}(t))     { convert_float{double}(allocator, raw, is_null, dest)!; return; }
	if (is_exact{float}(t))      { convert_float{float}(allocator, raw, is_null, dest)!; return; }
	if (is_exact{DateTime}(t))   { convert_timestamp{DateTime}(allocator, raw, is_null, dest)!; return; }
	if (is_exact{TzDateTime}(t)) { convert_timestamp{TzDateTime}(allocator, raw, is_null, dest)!; return; }

	if (is_exact{long[]}(t))   { convert_array{long}(allocator, raw, is_null, dest)!; return; }
	if (is_exact{int[]}(t))    { convert_array{int}(allocator, raw, is_null, dest)!; return; }
	if (is_exact{double[]}(t)) { convert_array{double}(allocator, raw, is_null, dest)!; return; }
	if (is_exact{bool[]}(t))   { convert_array{bool}(allocator, raw, is_null, dest)!; return; }
	if (is_exact{String[]}(t)) { convert_array{String}(allocator, raw, is_null, dest)!; return; }

	// A user-defined type: it has to provide a `decode` method. A pointer to
	// one receives a value like a pointer to any other type does.
	bool is_pointer = t.kind == TypeKind.POINTER;
	any pointee = dest;
	if (is_pointer)
	{
		// The type of what the pointer points at, which is the type that has
		// to provide the method.
		pointee = any_make(null, t.inner);
	}

	// The method is checked before the NULL case, so that scanning into a type
	// without `decode` fails even when the column is NULL.
	Scannable scannable = (Scannable)pointee;
	if (!&scannable.decode) return UNSUPPORTED_SCAN_TYPE~;

	if (is_null)
	{
		if (is_pointer)
		{
			void** slot = dest.ptr;
			*slot = null;
		}
		return;
	}

	bool allocated = false;
	if (is_pointer)
	{
		// A null pointer receives a new, zeroed value; a pointer to a value
		// has it filled in.
		void** slot = dest.ptr;
		if (*slot == null)
		{
			*slot = alloc::calloc(allocator, t.inner.size);
			allocated = true;
		}
		scannable = (Scannable)any_make(*slot, t.inner);
	}
	ZString copy = raw.zstr_copy(allocator);
	defer alloc::free(allocator, copy);
	if (catch err = scannable.decode(copy))
	{
		if (allocated)
		{
			void** slot = dest.ptr;
			alloc::free(allocator, *slot);
			*slot = null;
		}
		return err~;
	}
}

<*
	Scans a column of the current row into `*dest`, the way `scan_field`
	does, and answers the empty value where `scan_field` refuses the read: no
	row yet, past the last one, or a column the result does not have, reads
	as the zero value of the destination type. A NULL column already reads as
	the zero value through `scan_field`, and a text that is not a value of
	the type still answers PARSE_ERROR: this door unbends the *absent*
	answer, not a malformed one.

	It is the unwrap-or-default policy of the lenient reader, for a caller
	whose contract answers an empty value where the strict doors refuse —
	with `parse_array_lenient` for array columns, and `to_long_saturating`
	for the number of a text that says more than a number. A call that wants
	the refusal stays with `scan_field`.

	    res.@scan_field_or_default(0, &count);

	@param fieldnum : "The zero-based position of the column"
	@return? PARSE_ERROR : "The text of the column is not a value of the destination type"
	@return? UNSUPPORTED_SCAN_TYPE : "The destination type is not supported"
*>
macro void? Result.@scan_field_or_default(&self, sz fieldnum, #dest)
{
	var $Type = $Typeof(#dest)::inner;
	if (catch err = self.scan_field(fieldnum, any_make(#dest, $Type::typeid)))
	{
		// A read the result cannot make — there is no current row, or no such
		// column — answers the empty value instead of ILLEGAL_COLUMN_ACCESS.
		// Any other fault is about the value, and is passed on.
		if (err != ILLEGAL_COLUMN_ACCESS) return err~;
		mem::clear(#dest, $Type::size);
	}
}

<*
	Fills the fields of `value` from the current row of the result, as
	`scan_row` does: each field is matched to the column with the same name,
	or to the column named by `@SqlName("...")`, a struct inside is entered,
	an array of any readable element type is read, and a field tagged
	`@SqlOmit`, a field of a type that cannot be scanned, and a field without
	a column in the result are left untouched. The order of the columns in
	the result does not matter.

	A field of a type that cannot be scanned is not an error: a struct may
	hold the result of a join, or the parameters of a search, next to its
	columns. `unread_columns` lists the columns that no field reads.

	@return? UNSUPPORTED_SCAN_TYPE, PARSE_ERROR : "A field could not be scanned from its column"
*>
macro void? Result.@scan_struct(&self, #value)
{
	var $Type = $Typeof(#value);
	$if $Type::kind == TypeKind.POINTER:
		scan_row{$Type::inner}(*self, #value)!;
	$else
		scan_row{$Type}(*self, &#value)!;
	$endif
}
