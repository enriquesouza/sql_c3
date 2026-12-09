module sql;

import std::collections::list;
import std::collections::maybe;
import std::collections::object;
import std::time;
import json_c3;

// ---------------------------------------------------------------------------
// Scanning a row into a struct, at compile time
//
// `scan_row_in` and `query_rows_in` read the fields of the struct at compile
// time, with `$Type::members`, and read the column of every field that
// matches one through the text the result keeps for it. There is no table of
// members to look up at runtime, and a field that cannot be a column costs
// nothing.
// ---------------------------------------------------------------------------

// True at compile time when `Ty` declares a `decode` method, by which it
// implements `Scannable`.
macro bool has_decode($Ty) @const
{
	$if $Ty::kind == TypeKind.STRUCT || $Ty::kind == TypeKind.UNION
			|| $Ty::kind == TypeKind.TYPEDEF || $Ty::kind == TypeKind.ENUM:
		var $found = false;
		$foreach $method : $Ty::methods:
			$if $method == "decode":
				$found = true;
			$endif
		$endforeach
		return $found;
	$endif
	return false;
}

<*
	Tells at compile time whether a field can be scanned from a column: it is
	one of the types `convert_value` reads, a type that implements
	`Scannable` with a `decode` method, or a pointer to one of them. An array
	of any of them, as a slice or as a `List`, and a pointer to it, are read
	as well.
*>
macro bool may_scan($Ty) @const
{
	$if $Ty == String || $Ty == ZString || $Ty == DateTime || $Ty == TzDateTime:
		return true;
	$endif
	$if $Ty::kind == TypeKind.STRUCT:
		$if $Ty::is_generic(List):
			// An array, as a list of a type that can be scanned.
			var $Elem = $Ty::generic_args[0];
			return may_scan($Elem);
		$endif
		$if $Ty::is_generic(Maybe):
			// A nullable column, as a Maybe of a type that can be scanned.
			var $Elem = $Ty::generic_args[0];
			return may_scan($Elem);
		$endif
	$endif
	$switch $Ty::kind:
		$case SIGNED_INT:
		$case UNSIGNED_INT:
		$case FLOAT:
		$case BOOL:
			return true;
		$case STRUCT:
		$case UNION:
		$case TYPEDEF:
		$case ENUM:
			return has_decode($Ty);
		$case POINTER:
			return may_scan($Ty::inner);
		$case SLICE:
			// An array, as a slice of a type that can be scanned.
			return may_scan($Ty::inner);
		$default:
			return false;
	$endswitch
}

<*
	Tells at compile time whether a field holds many values read from the
	column: an array, as a slice or as a `List`, or a pointer to one. A
	`String` holds one value, although it is a slice.

	This is asked of a field before `holds_fields`: a `List` is a struct, and
	would otherwise be taken for a struct that is entered.
*>
macro bool holds_many($Ty) @const
{
	$if $Ty == String:
		return false;
	$endif
	$if $Ty::kind == TypeKind.POINTER:
		return holds_many($Ty::inner);
	$endif
	$if $Ty::kind == TypeKind.SLICE:
		return true;
	$endif
	$if $Ty::kind == TypeKind.STRUCT:
		$if $Ty::is_generic(Maybe):
			return holds_many($Ty::generic_args[0]);
		$endif
		return $Ty::is_generic(List);
	$endif
	return false;
}

// True at compile time when a value of `Ty` holds fields to read, each one
// matched to a column of its own. It is a struct that is neither one of the
// structs read as the value of a column, `DateTime` and `TzDateTime`, nor a
// type that implements `Scannable` with a `decode` method, which is a value
// of one column as well, nor a `List`, which is an array of one column: its
// own fields, the size and the storage, are not columns.
macro bool holds_fields($Ty) @const
{
	$if $Ty::kind == TypeKind.STRUCT &&& $Ty != DateTime &&& $Ty != TzDateTime:
		$if $Ty::is_generic(List):
			return false;
		$endif
		$if $Ty::is_generic(Maybe):
			return false;
		$endif
		return !has_decode($Ty);
	$endif
	return false;
}

// True at compile time when a field is read as ONE JSONB column parsed into a
// native value: tagged `@SqlJsonb`, or an `Object*` (inferred, no tag). Such a
// field is a single column leaf — its cell text goes through json_c3::fromJson
// inside the reflection — and is never walked field by field nor released to
// the scan allocator (fromJson lives on tmem).
macro bool is_jsonb($field) @const
{
	$if $field.has_tag("sql_jsonb"):
		return true;
	$endif
	$if $field.type == Object*:
		return true;
	$endif
	return false;
}

// True at compile time when `scan_row` reads the field: it holds fields to
// read, or its type can be scanned, and it is not tagged `@SqlOmit`.
macro bool is_read($field) @const
{
	$if $field.has_tag("sql_omit"):
		return false;
	$endif
	$if is_jsonb($field):
		return true;
	$endif
	$if holds_fields($field.type):
		return true;
	$endif
	return may_scan($field.type);
}

<*
	Fills `row` with the current row of `res`, taking from `allocator` every
	piece of memory that the read needs.

	Each field of `Row` is matched to the column with the same name, or to the
	column named by `@SqlName("...")`. A field that is a struct is entered, and
	its fields are matched the same way, to any depth: a struct may be composed
	of other structs, and still be read as one row. A result with two columns of
	the same name, as a join of two tables written `select a.*, b.*` has, gives
	that name's first column to every field that asks for it, so the columns of
	such a result have to be given names of their own.

	A field that cannot be a column, because its type cannot be scanned, is
	skipped: a struct may hold the result of a join, or the parameters of a
	search, next to its columns. So is a pointer to a struct, which is not a
	struct that is entered. A field tagged `@SqlOmit`, and a field without a
	column in the result, are left untouched.

	The order of the columns in the result does not matter. A column that no
	field reads is not an error here: `unread_columns` lists them.

	Every allocation of the read comes from `allocator`: the copies of the
	strings, the values behind pointer destinations, the storage of arrays and
	of lists, the lists behind pointers, and the strings inside arrays and
	lists. The text of a column is only viewed where the result keeps it, and
	copied once, into the allocator. The one exception is what the `decode` of
	a custom type keeps: it comes from whichever allocator that `decode` uses,
	and is for its type to release.

	With `mem`, the caller owns the row, and releases it with `@free_scanned`.
	With an arena, of which the temp allocator is one, the row is not released
	a piece at a time: the allocator releases all of it at once. Such a row
	must not be given to `@free_scanned`, nor to `mem::free`, which would hand
	the arena's memory to the heap. A whole result is read into one pool by
	`query_rows_in`; a row at a time, by this:

	    mem::@pool_init(mem, 4 * mem::MB)
	    {
	        Listing listing;
	        while (res.next()) sql::scan_row_in(tmem, res, &listing)!;
	        // The last listing is still whole here.
	    };
	    // Here everything read above is gone.

	A list that was initialized before is not initialized again: it is
	emptied, the strings of its elements being released to the allocator it
	was initialized with, and filled from `allocator`.

	The result has to be on a row that `next` answered true for. When it is
	not, every column reads as an empty text: a string field is left empty, and
	a field of a type that has no empty text, as a number, answers PARSE_ERROR.

	The column of every field is asked of the result on each call. A result
	read row by row asks once instead, with `row_columns` and `scan_row_at`, as
	`query_rows_in` does.

	@param allocator : "The allocator the strings, the arrays and the values behind pointers are taken from"
	@param res : "The result, positioned on a row by `next`"
	@param row : "The struct to fill"
	@return? UNSUPPORTED_SCAN_TYPE, PARSE_ERROR : "A field could not be scanned from its column"
*>
fn void? scan_row_in(Allocator allocator, sql::Result res, Row* row) <Row>
{
	RowColumns{Row} columns = row_columns{Row}(res);
	scan_row_at{Row}(columns, allocator, res, row)!;
}

// ---------------------------------------------------------------------------
// The column of every field, found once for a result
//
// The columns of a result do not move between its rows. A read that asks the
// result for the column of every field of every row asks as many times as
// there are fields and rows; a result of ten thousand rows of six columns asks
// sixty thousand times. So the fields are walked once per result, and their
// columns kept, in an array whose size is known at compile time.
// ---------------------------------------------------------------------------

// The number of fields of `$Type` that read a column of their own, counting
// the fields of the structs it holds: the fields a read asks the result for.
macro int @column_count($Type) @const
{
	var $count = 0;
	$foreach $field : $Type::members:
		$if !$field.has_tag("sql_omit"):
			var $FieldType = $field.type;
			$if is_jsonb($field):
				$count = $count + 1;
			$else
				$if holds_fields($FieldType):
					$count = $count + @column_count($FieldType);
				$else
					$if may_scan($FieldType):
						$count = $count + 1;
					$endif
				$endif
			$endif
		$endif
	$endforeach
	return $count;
}

<*
	Walks the fields of `$Type` as a read of a row does, to any depth of the
	structs it holds, and for every field that reads a column does what `$find`
	says, at the position `*#next` of `#columns`, which it then moves past.

	With `$find`, asks `res` for the column of the field and keeps the answer,
	which is -1 when the result has no such column. Without it, takes the answer
	kept there, and reads the field from that column into `#row`, through
	`#allocator`.

	`row_columns` and `scan_row_at` are the two halves, and walk the same way
	because this is their only walk.
*>
macro void? @walk_fields($Type, $find, sql::Result res, #allocator, #row, #columns, sz* #next)
{
	$foreach $field : $Type::members:
	{
		$if !$field.has_tag("sql_omit"):
			var $FieldType = $field.type;
			$if is_jsonb($field):
				// One JSONB column, parsed into the native field by json_c3.
				$if $find:
					String column = $field.name;
					$if $field.has_tag("sql_name"):
						column = $field.get_tag("sql_name");
					$endif
					#columns[*#next] = res.column_index(column);
				$else
					int column_index = #columns[*#next];
					if (column_index >= 0)
					{
						read_jsonb_in{$FieldType}(#allocator, res, (sz)column_index, &#row.$field)!;
					}
				$endif
				*#next = *#next + 1;
			$else
				$if holds_fields($FieldType):
					// A struct inside the struct: its fields are read the same way.
					@walk_fields($FieldType, $find, res, #allocator, &#row.$field, #columns, #next)!;
				$else
					$if may_scan($FieldType):
						$if $find:
							String column = $field.name;
							$if $field.has_tag("sql_name"):
								column = $field.get_tag("sql_name");
							$endif
							#columns[*#next] = res.column_index(column);
						$else
							int column_index = #columns[*#next];
							if (column_index >= 0)
							{
								read_field_in{$FieldType}(#allocator, res, (sz)column_index, &#row.$field)!;
							}
						$endif
						*#next = *#next + 1;
					$endif
				$endif
			$endif
		$endif
	}
	$endforeach
}

<*
	The column of every field of `Row` in a result, found by `row_columns`.

	There is one position for every field that reads a column, in the order the
	fields are declared, with the fields of a struct inside where the struct
	stands. The positions are only meaningful to `scan_row_at`, which reads a
	row by them: the columns of a result do not change between its rows, so one
	of these is found once, and used for every row.
*>
struct RowColumns <Row>
{
	int[@column_count(Row)] at;
}

<*
	Finds, in `res`, the column that every field of `Row` reads, once for all
	the rows of the result.

	The fields are matched as `scan_row_in` matches them: by name, with
	`@SqlName`, skipping `@SqlOmit` and the fields that cannot be scanned, and
	entering the structs inside.

	A result that is read row by row should have its columns found once, and
	every row read by `scan_row_at`:

	    sql::RowColumns{Listing} columns = sql::row_columns{Listing}(res);
	    while (res.next())
	    {
	        Listing listing;
	        sql::scan_row_at{Listing}(columns, tmem, res, &listing)!;
	    }

	@param res : "The result, on a row or not"
	@return "The position of the column of every field, -1 where there is none"
*>
fn RowColumns{Row} row_columns(sql::Result res) <Row>
{
	RowColumns{Row} found;
	sz next = 0;
	// Finding a column cannot fail: there is nothing to hand on here.
	(void)@walk_fields(Row, true, res, mem, null, found.at, &next);
	return found;
}

<*
	Same as `scan_row_in`, reading each field from the column that `columns`
	says, as found once for the result by `row_columns`.

	The result has to be the one the columns were found in: the positions are
	those of its columns.

	@param columns : "The columns of the fields in `res`, found by `row_columns`"
	@param allocator : "The allocator the strings, the arrays and the values behind pointers are taken from"
	@param res : "The result, positioned on a row by `next`"
	@param row : "The struct to fill"
	@return? UNSUPPORTED_SCAN_TYPE, PARSE_ERROR : "A field could not be scanned from its column"
*>
fn void? scan_row_at(RowColumns{Row} columns, Allocator allocator, sql::Result res, Row* row) <Row>
{
	sz next = 0;
	@walk_fields(Row, false, res, allocator, row, columns.at, &next)!;
}

<*
	Fills `row` with the current row of `res`, with every string and array of
	the row on the heap.

	This reads the row as `scan_row_in` does, with the default allocator. To
	read it into an arena instead, which releases the whole row at once, call
	`scan_row_in` with that allocator.

	@param res : "The result, positioned on a row by `next`"
	@param row : "The struct to fill"
	@return? UNSUPPORTED_SCAN_TYPE, PARSE_ERROR : "A field could not be scanned from its column"
*>
fn void? scan_row(sql::Result res, Row* row) <Row>
{
	return scan_row_in(mem, res, row);
}

// The text of the column `column` of the current row of `res`, viewed where
// the result keeps it, and whether the column is NULL.
//
// Only an empty text can be the text of a NULL column, so whether it is one
// is only asked then: the MySQL driver fetches a column to answer either.
//
// @param is_null : "Set when the column is NULL"
// @return "The text of the column, empty when the column is NULL"
fn String column_of(sql::Result res, sz column, bool* is_null)
{
	String text = res.column_text(column);
	*is_null = text.len == 0 && res.column_is_null(column);
	return text;
}

// Reads the column `column` of the current row of `res` into `*value`, a
// `Single` or a `Single*`, through the text of the column: the text is viewed
// and not copied, so that the value is copied once, into `allocator`.
//
// The type parameter has a name of its own on purpose. Generics of a module
// whose parameters share a name are instantiated together, and `Ty` is
// instantiated by `release_field` for every field of a struct, types that
// cannot be scanned included.
fn void? read_value(Allocator allocator, sql::Result res, sz column, Single* value) <Single>
{
	bool is_null = false;
	String raw = column_of(res, column, &is_null);
	convert_value_in(allocator, raw, is_null, any_make(value, Single::typeid))!;
}

// Reads the column `column` of the current row of `res` into `*field`, a
// field of a struct: an array as `read_many_in` reads it, and any other
// value through its text.
//
// The type parameter has a name of its own, for the reason `read_value` gives.
fn void? read_field_in(Allocator allocator, sql::Result res, sz column, FieldType* field) <FieldType>
{
	$if FieldType::is_generic(Maybe):
		var $Inner = FieldType::generic_args[0];
		bool is_null = false;
		String raw = column_of(res, column, &is_null);
		if (is_null)
		{
			field.value = {};
			field.has_value = false;
			return;
		}
		$if holds_many($Inner):
			read_many_in{$Inner}(allocator, res, column, &field.value)!;
		$else
			convert_value_in(allocator, raw, false, any_make(&field.value, $Inner::typeid))!;
		$endif
		field.has_value = true;
		return;
	$endif
	$if holds_many(FieldType):
		read_many_in{FieldType}(allocator, res, column, field)!;
	$else
		read_value{FieldType}(allocator, res, column, field)!;
	$endif
}

// Reads the JSONB (or JSON text) column `column` into the native field `*field`
// — a struct, a struct pointer, or an Object* — by parsing the cell text through
// json_c3 inside the reflection. The app never calls json: the compiler writes
// the mapping, JSONB cells included.
//
// NULL answers the zero struct / a null pointer, as `store` does. The parsed
// value's strings, arrays and pointees live on tmem (json_c3 is tmem-only), so
// `release_scanned_in` skips jsonb fields — they die with the temp pool, never
// freed to the scan allocator.
fn void? read_jsonb_in(Allocator allocator, sql::Result res, sz column, FieldType* field) <FieldType>
{
	(void)allocator;
	bool is_null = false;
	String raw = column_of(res, column, &is_null);
	if (is_null)
	{
		$if FieldType::is_generic(Maybe):
			*field = {};
		$else
			$if FieldType::kind == TypeKind.POINTER:
				*field = null;
			$else
				*field = (FieldType){};
			$endif
		$endif
		return;
	}
	$if FieldType::is_generic(Maybe):
		var $Doc = FieldType::generic_args[0];
		$Doc? inner_parsed = json_c3::from_json{$Doc}(raw);
		if (catch inner_parsed) return PARSE_ERROR~;
		field.value = inner_parsed;
		field.has_value = true;
		return;
	$endif
	FieldType? parsed = json_c3::from_json{FieldType}(raw);
	if (catch parsed) return PARSE_ERROR~;
	*field = parsed;
}

// ---------------------------------------------------------------------------
// Reading an array of a column into a field
// ---------------------------------------------------------------------------

// Reads the elements of the column `column`, or answers that the column is
// NULL, in which case the answer is empty.
//
// The text of the column is viewed where the result keeps it, and not copied,
// then parsed like the text of any array column. The elements, and the strings
// among them, are taken from `allocator`.
//
// @param is_null : "Set when the column is NULL"
// @return "The elements, taken from the allocator"
// @return? PARSE_ERROR : "The column is not an array of Elem"
fn Elem[]? read_elements_in(Allocator allocator, sql::Result res, sz column, bool* is_null) <Elem>
{
	bool absent = false;
	String text = column_of(res, column, &absent);
	*is_null = absent;
	Elem[] empty = {};
	if (absent) return empty;

	return parse_array_in{Elem}(allocator, text);
}

// Empties a list of what a previous read put in it. A list that was never
// initialized is initialized, with `allocator`.
//
// The strings of the elements are released to the allocator of the list: a
// read initializes a list with the allocator it reads with, so that is where
// they came from.
fn void clear_list_in(Allocator allocator, List{Elem}* list) <Elem>
{
	if (!list.is_initialized())
	{
		list.init(allocator);
		return;
	}
	foreach (&element : list)
	{
		release_value{Elem}(list.allocator, element);
	}
	list.clear();
}

// Gives the list its own copies of the elements, and releases the array they
// came in, to `allocator`, which it was taken from: the list owns what an
// element of the array owns, a string of an array of strings, and the array
// itself is no one's.
fn void fill_list_in(Allocator allocator, List{Elem}* list, Elem[] elements) <Elem>
{
	foreach (element : elements)
	{
		list.push(element);
	}
	alloc::free(allocator, elements.ptr);
}

<*
	Reads the array of a column into a field, which is an array as a slice or
	as a `List`, or a pointer to one.

	A slice receives the elements, and a list its own copies of them. A NULL
	column empties either, and sets a pointer to one to null. A list that was
	never initialized is initialized before it is filled, and a pointer to one
	that is null receives a list of its own.

	The elements, their strings, the storage of the list and the list itself
	behind a pointer are all taken from `allocator`. A list that was
	initialized before keeps its storage, which stays with the allocator it
	was initialized with.

	@param field : "Pointer to the field"
	@return? PARSE_ERROR : "The column is not an array of the type of the field"
*>
fn void? read_many_in(Allocator allocator, sql::Result res, sz column, Field* field) <Field>
{
	$if Field::kind == TypeKind.POINTER:
		var $Inner = Field::inner;
		$if $Inner::is_generic(List):
			var $Elem = $Inner::generic_args[0];
			bool is_null = false;
			$Elem[] elements = read_elements_in{$Elem}(allocator, res, column, &is_null)!;
			if (is_null)
			{
				*field = null;
				return;
			}
			if (*field == null)
			{
				*field = alloc::new(allocator, List{$Elem});
				(*field).init(allocator);
			}
			clear_list_in{$Elem}(allocator, *field);
			fill_list_in{$Elem}(allocator, *field, elements);
		$else
				var $Elem = $Inner::inner;
				bool is_null = false;
				$Elem[] elements = read_elements_in{$Elem}(allocator, res, column, &is_null)!;
				if (is_null)
				{
					*field = null;
					return;
				}
				if (*field == null)
				{
					// A null pointer receives a slice of its own, as a pointer
					// to any other scanned value does.
					*field = alloc::new(allocator, $Elem[]);
				}
				**field = elements;
		$endif
	$else
		$if Field::is_generic(List):
			var $Elem = Field::generic_args[0];
			bool is_null = false;
			$Elem[] elements = read_elements_in{$Elem}(allocator, res, column, &is_null)!;
			clear_list_in{$Elem}(allocator, field);
			fill_list_in{$Elem}(allocator, field, elements);
		$else
			var $Elem = Field::inner;
			bool is_null = false;
			$Elem[] elements = read_elements_in{$Elem}(allocator, res, column, &is_null)!;
			*field = elements;
		$endif
	$endif
}

// True at runtime when a field of `$Type`, or of a struct held by it, reads
// the column called `name`. It is the condition of `scan_row`, written to be
// asked about one column.
macro bool @reads_column($Type, #name)
{
	bool read = false;
	$foreach $field : $Type::members:
		{
			var $FieldType = $field.type;
			$if is_read($field):
				$if is_jsonb($field):
					String column = $field.name;
					$if $field.has_tag("sql_name"):
						column = $field.get_tag("sql_name");
					$endif
					if (column == #name) read = true;
				$else
					$if holds_fields($FieldType):
						if (@reads_column($FieldType, #name)) read = true;
					$else
						String column = $field.name;
						$if $field.has_tag("sql_name"):
							column = $field.get_tag("sql_name");
						$endif
						if (column == #name) read = true;
					$endif
				$endif
			$endif
		}
	$endforeach
	return read;
}

<*
	The names of the columns of `res` that no field of `Row` reads, to any depth
	of the structs it holds: a column without a field of its name, or one whose
	field is tagged `@SqlOmit`, or whose field has a type that cannot be scanned.

	`scan_row` leaves such a column alone, since a result may hold columns a
	struct is not meant to read. For a struct that is meant to mirror a table,
	read with `select * from table`, a column in this list is one the struct
	is missing, or cannot read yet.

	The names are copies on the heap. The caller releases each with
	`mem::free` on its `ptr`, and the array the same way.

	@param res : "The result, on a row or not"
	@return "The names of the columns that no field reads, in the order of the result"
*>
fn String[] unread_columns(sql::Result res) <Row>
{
	sz columns = res.num_columns();
	String[] none = {};
	if (columns == 0) return none;

	String[] names = mem::new_array(String, columns);
	sz count = 0;
	for (sz i = 0; i < columns; i++)
	{
		String name = res.column_name(i);
		if (@reads_column(Row, name)) continue;

		names[count] = name.copy(mem);
		count++;
	}
	if (count == 0)
	{
		// Nothing to hand out: the array goes, so that an empty answer owns no memory.
		mem::free(names.ptr);
		return none;
	}
	return names[0 : count];
}

// Appends to `names` the column that every field of `$Type` reads, to any
// depth of the structs it holds, in the order `scan_row` reads them.
macro void @collect_columns($Type, #names)
{
	$foreach $field : $Type::members:
		{
			var $FieldType = $field.type;
			$if !$field.has_tag("sql_omit"):
				$if is_jsonb($field):
					String column = $field.name;
					$if $field.has_tag("sql_name"):
						column = $field.get_tag("sql_name");
					$endif
					#names.push(column);
				$else
					$if holds_fields($FieldType):
						@collect_columns($FieldType, #names);
					$else
						$if may_scan($FieldType):
							String column = $field.name;
							$if $field.has_tag("sql_name"):
								column = $field.get_tag("sql_name");
							$endif
							#names.push(column);
						$endif
					$endif
				$endif
			$endif
		}
	$endforeach
}

<*
	The names of the columns that more than one field of `Row` reads, counting
	the structs it holds to any depth.

	`scan_row` matches a field to a column by name alone. When two fields ask
	for the same name, as the `id` of a struct and the `id` of a struct it holds
	do, both get that column's value: the struct that was meant to hold the
	result of a join gets the columns of the row itself instead, and the value
	is stored, and later released, twice. A name in this list is a field to tag
	`@SqlOmit`.

	The names are copies on the heap. The caller releases each with
	`mem::free` on its `ptr`, and the array the same way.

	@return "Each name that more than one field reads, once, in the order of the first field that reads it"
*>
fn String[] repeated_fields() <Row>
{
	List{String} columns;
	columns.init(mem);
	defer columns.free();
	@collect_columns(Row, &columns);

	// The names are listed in a `List` on `mem`, whose backing array is
	// handed out as the answer: the caller releases it as it releases any
	// array, which is why the list is not freed here. Nothing is reserved
	// up front, so a row that repeats nothing allocates nothing.
	List{String} names;
	names.init(mem, 0);
	for (sz i = 0; i < columns.len(); i++)
	{
		// A name that an earlier field reads already is a repeat. It goes in
		// the list once, at the second field that reads it.
		bool earlier = false;
		for (sz j = 0; j < i; j++)
		{
			if (columns[j] == columns[i])
			{
				earlier = true;
				break;
			}
		}
		if (!earlier) continue;
		if (names.contains(columns[i])) continue;
		names.push(columns[i].copy(mem));
	}
	return names.array_view();
}

<*
	Runs a command and answers every row of its result as a `Row`, with the
	whole answer taken from `allocator`.

	Each field of `Row` is matched to a column as `scan_row_in` does, which
	reads every row.

	A driver may produce its rows one at a time, and fail after some of them.
	`next` answers false then, as at the end of the rows, so `finished` is
	asked after the loop: a command that failed answers COMMAND_FAILED here,
	with the rows read so far released, instead of a short list.

	With `mem`, the strings and the arrays of the rows are on the heap, so they
	stay valid after the result is closed. This is what `query_rows` answers.
	The caller owns the rows, and the list: release every row with
	`@free_scanned`, then the list with `free`.

	With an arena, the answer is one piece of memory, which the arena releases
	at once: nothing in it is released one row at a time. The idiomatic arena is
	the temp allocator, in a pool the size of the answer:

	    mem::@pool_init(mem, 8 * mem::MB)
	    {
	        List{Listing} rows = sql::query_rows_in(tmem, conn, cmd, (long)42)!;
	        foreach (&row : rows)
	        {
	            // [... use row ...]
	        }
	    };
	    // The pool is gone here, and the rows with it.

	Do not call `@free_scanned`, nor `mem::free`, on a row of such a list:
	they would hand the arena's memory to the heap.

	The pool is one block of `pool_size` bytes. What no longer fits in it is
	taken from the allocator behind the pool, one block at a time, which is an
	allocation each, as with `mem`. So size the pool for the answer: a pool
	that is too large only reserves memory, and one that is too small spends
	it. `@pool` is not enough for a result of any size, as it carves its
	room out of a pool of 256 KB. Another arena is the
	`BackedArenaAllocator` of the standard library, which grows as needed:

	    allocators::BackedArenaAllocator*? arena = allocators::new_backed_allocator(mem::MB, mem);
	    if (catch arena) return;
	    List{Listing} rows = sql::query_rows_in((Allocator)arena, conn, cmd)!;
	    // [... use rows ...]
	    arena.destroy();

	The values stay valid only as long as their allocator lives: a row must not
	outlive the pool or the arena it was read into, nor escape the scope of
	either.

	What the `decode` of a custom type keeps does not come from `allocator`,
	but from whichever allocator that `decode` uses: it is for that type to
	release, in a pool as outside of one.

	@param allocator : "The allocator the rows, their strings, arrays and lists are taken from"
	@param conn : "The connection to run the command on"
	@param command : "The command to run"
	@param args : "The values to bind to the parameters of the command"
	@return "Every row of the result, in order"
	@return? COMMAND_FAILED, PARSE_ERROR, UNSUPPORTED_SCAN_TYPE : "The command failed, before its first row or after any of them, or a row could not be scanned"
*>
fn List{Row}? query_rows_in(Allocator allocator, sql::Connection conn, String command, args...) <Row>
{
	Result res = conn.query(command, ...args)!;
	defer res.close();
	return scan_result_in{Row}(allocator, res);
}

// Reads every row of `res` into a list taken from `allocator`. The result is
// not closed here: whoever opened it closes it. This is the loop that
// `query_rows_in` runs, on its own for whoever sized an arena for the answer
// before reading it (`collect_rows`) — with `expected_rows` it also makes the
// list for the rows without growing it, when the count is known upfront.
fn List{Row}? scan_result_in(Allocator allocator, sql::Result res, sz expected_rows = 0) <Row>
{
	// The column of every field is found once, for all the rows of the result.
	RowColumns{Row} columns = row_columns{Row}(res);

	List{Row} rows;
	rows.init(allocator, expected_rows > 0 ? expected_rows : 16);
	while (res.next())
	{
		Row row;
		if (catch err = scan_row_at{Row}(columns, allocator, res, &row))
		{
			// Release the rows that were scanned already, and this one.
			for (sz i = 0; i < rows.len(); i++)
			{
				Row scanned = rows[i];
				release_scanned_in{Row}(allocator, &scanned);
			}
			release_scanned_in{Row}(allocator, &row);
			rows.free();
			return err~;
		}
		rows.push(row);
	}

	// `next` also answers false when the driver failed. The rows read are
	// then a truncated result, not the answer: they are released, and the
	// failure is answered instead.
	if (catch err = res.finished())
	{
		for (sz i = 0; i < rows.len(); i++)
		{
			Row scanned = rows[i];
			release_scanned_in{Row}(allocator, &scanned);
		}
		rows.free();
		return err~;
	}

	return rows;
}

<*
	Runs a command and answers every row of its result as a `Row`, with the
	strings and the arrays of the rows on the heap.

	Each field of `Row` is matched to a column as `scan_row` does.

	This reads the rows as `query_rows_in` does, with the default allocator.
	To read them into an arena instead, which releases the whole answer at
	once, call `query_rows_in` with that allocator.

	@param conn : "The connection to run the command on"
	@param command : "The command to run"
	@param args : "The values to bind to the parameters of the command"
	@return "Every row of the result, in order"
	@return? COMMAND_FAILED, PARSE_ERROR, UNSUPPORTED_SCAN_TYPE : "The command failed, or a row could not be scanned"
*>
fn List{Row}? query_rows(sql::Connection conn, String command, args...) <Row>
{
	return query_rows_in(mem, conn, command, ...args);
}

<*
	Runs a command and answers its first row as a `Row`, taken from
	`allocator`.

	Each field of `Row` is matched to a column as `scan_row_in` does.

	`next` answers false when the result has no row, and when the driver
	failed before producing one: `finished` is asked then, so that the
	failure answers COMMAND_FAILED here, and only an empty result NOT_FOUND.

	With `mem`, the strings and the arrays of the row are on the heap, and the
	caller releases them with `@free_scanned`: this is what `query_row`
	answers. With an arena, the row goes with the arena, and must not be given
	to `@free_scanned`, as `query_rows_in` tells.

	@param allocator : "The allocator the strings, the arrays and the values behind pointers are taken from"
	@param conn : "The connection to run the command on"
	@param command : "The command to run"
	@param args : "The values to bind to the parameters of the command"
	@return "The first row of the result"
	@return? NOT_FOUND : "The result has no row"
	@return? COMMAND_FAILED, PARSE_ERROR, UNSUPPORTED_SCAN_TYPE : "The command failed before its first row, or the row could not be scanned"
*>
fn Row? query_row_in(Allocator allocator, sql::Connection conn, String command, args...) <Row>
{
	Result res = conn.query(command, ...args)!;
	defer res.close();

	if (!res.next())
	{
		res.finished()!;
		return NOT_FOUND~;
	}

	// What was read of the row is released if the rest of it cannot be.
	Row row;
	if (catch err = scan_row_in(allocator, res, &row))
	{
		release_scanned_in{Row}(allocator, &row);
		return err~;
	}
	return row;
}

<*
	Runs a command and answers its first row as a `Row`, with the strings and
	arrays of the row on the heap.

	Each field of `Row` is matched to a column as `scan_row` does.

	This reads the row as `query_row_in` does, with the default allocator. To
	read it into an arena instead, call `query_row_in` with that allocator.

	@param conn : "The connection to run the command on"
	@param command : "The command to run"
	@param args : "The values to bind to the parameters of the command"
	@return "The first row of the result"
	@return? NOT_FOUND : "The result has no row"
	@return? COMMAND_FAILED, PARSE_ERROR, UNSUPPORTED_SCAN_TYPE : "The command failed, or the row could not be scanned"
*>
fn Row? query_row(sql::Connection conn, String command, args...) <Row>
{
	return query_row_in(mem, conn, command, ...args);
}

// ---------------------------------------------------------------------------
// Releasing what was scanned
// ---------------------------------------------------------------------------

// Releases to `allocator` the memory that a scanned value of the type `Inner`
// owns. The value itself, and anything that is not a string or an array, are
// left alone. An array of strings has its elements released before it.
fn void release_value(Allocator allocator, Inner* value) <Inner>
{
	(void)allocator;
	(void)value;
	$if Inner == String:
		alloc::free(allocator, value.ptr);
	$else
		$if Inner == ZString:
			alloc::free(allocator, *value);
		$else
			$if Inner == String[]:
				foreach (&text : *value)
				{
					alloc::free(allocator, text.ptr);
				}
				alloc::free(allocator, value.ptr);
			$else
				$if Inner == ZString[]:
					foreach (&text : *value)
					{
						alloc::free(allocator, text);
					}
					alloc::free(allocator, value.ptr);
				$else
					$if Inner::kind == TypeKind.SLICE:
						alloc::free(allocator, value.ptr);
					$endif
				$endif
			$endif
		$endif
	$endif
}

<*
	Releases the heap that the fields of `value` own after `scan_row`, or
	`@scan_struct`, filled them.

	It releases the strings and the arrays of the fields, the storage of a
	list, and for a field that is a pointer, the value it points to before the
	pointer itself. A field that is a struct is entered, and its fields are
	released the same way, to any depth, as `scan_row` reads them. A field tagged
	`@SqlOmit`, a field of another type, and a pointer that is null are left alone.

	Call it once for every scanned struct, before discarding it. Do not call it
	for a struct whose fields were assigned to in the meantime, or that was
	never scanned: its fields may hold strings that something else owns. And
	not for a struct, or a struct it holds, that was released already.

	Nor for a struct that was read with another allocator than `mem`, as
	`scan_row_in` and `query_rows_in` read one: its strings are not on the
	heap, and handing them to `mem::free` damages the memory of that
	allocator. Such a struct is released by its allocator, all at once: an
	arena has no use for a release one field at a time.

	The compiler does not infer the type of a struct from a pointer to it, so
	a program calls this as `@free_scanned`, which names the type.
*>
fn void release_scanned(Val* value) <Val>
{
	release_scanned_in(mem, value);
}

<*
	Same as `release_scanned`, releasing the memory of the struct to
	`allocator`, which is the allocator the struct was read with by
	`scan_row_in` or `query_row_in`.

	An arena takes a release as a request it may ignore: its memory goes when
	the arena does, and a struct it read is still not to be given to
	`@free_scanned`.

	@param allocator : "The allocator the struct was read with"
*>
fn void release_scanned_in(Allocator allocator, Val* value) <Val>
{
	$foreach $field : Val::members:
	{
		// The type of the field, named so that its properties can be read.
		var $FieldType = $field.type;
		// A field tagged `@SqlOmit` is never read, and so never released: what
		// it holds is not there because of a read. A jsonb field is parsed on
		// tmem by json_c3, so it dies with the temp pool — never freed here.
		$if !$field.has_tag("sql_omit") &&& !is_jsonb($field):
			release_field{$FieldType}(allocator, &value.$field);
		$endif
	}
	$endforeach
}

// Releases the memory that a field of the type `Ty` owns after a read, to
// `allocator`. `value` points at the field.
//
// It follows the reads of `scan_row_in`: a struct that holds fields has them
// released, and a field that can be scanned releases the value, or the array,
// that a read may have put in it. A field of another type, which no read can
// fill, is left alone with whatever something else put in it: a pointer to a
// struct that is not entered, an array of a type without `decode`, a list of
// one.
fn void release_field(Allocator allocator, Ty* value) <Ty>
{
	$if Ty::is_generic(Maybe):
		var $Inner = Ty::generic_args[0];
		if (value.has_value)
		{
			$if holds_many($Inner):
				release_many_in{$Inner}(allocator, &value.value);
			$else
				release_value{$Inner}(allocator, &value.value);
			$endif
		}
		return;
	$endif
	$if holds_fields(Ty):
		// A struct inside the struct: its fields are released the same way.
		release_scanned_in{Ty}(allocator, value);
	$else
		$if may_scan(Ty):
			$if Ty::kind == TypeKind.POINTER:
				var $Inner = Ty::inner;
				if (*value != null)
				{
					$if holds_many($Inner):
						release_many_in{$Inner}(allocator, *value);
					$else
						release_value{$Inner}(allocator, *value);
					$endif
					alloc::free(allocator, *value);
				}
			$else
				$if holds_many(Ty):
					release_many_in{Ty}(allocator, value);
				$else
					release_value{Ty}(allocator, value);
				$endif
			$endif
		$endif
	$endif
}

<*
	Releases the memory that an array of the type `Many` owns, where `value`
	points at the array: a slice, a `List`, or a pointer to one.

	The elements of an array of strings are released before the array. A list
	has its storage released as well, and a pointer to a list the list itself.
	An element of any other type owns nothing that this function knows of: what
	the `decode` of a custom type allocated is for its own type to release.
*>
fn void release_many_in(Allocator allocator, Many* value) <Many>
{
	$if Many::kind == TypeKind.POINTER:
		var $Inner = Many::inner;
		if (*value != null)
		{
			release_many_in{$Inner}(allocator, *value);
			alloc::free(allocator, *value);
		}
	$else
		$if Many::is_generic(List):
			var $Elem = Many::generic_args[0];
			List{$Elem}* list = value;
			// The strings of the elements came from the allocator the list was
			// initialized with, which is `allocator` when a read initialized it.
			foreach (&element : list)
			{
				release_value{$Elem}(allocator, element);
			}
			list.free();
		$else
			release_value{Many}(allocator, value);
		$endif
	$endif
}
<*
	Same as `release_scanned`, for a struct given by value or by pointer:

	    foreach (&row : rows) @free_scanned(row);

	Only for a struct that was read with `mem`.
*>
macro void @free_scanned(#value)
{
	var $Type = $Typeof(#value);
	$if $Type::kind == TypeKind.POINTER:
		release_scanned{$Type::inner}(#value);
	$else
		release_scanned{$Type}(&#value);
	$endif
}

<*
	Same as `@free_scanned`, releasing the struct to the allocator it was read
	with by `scan_row_in` or `query_row_in`:

	    foreach (&row : rows) @free_scanned_in(pool, row);

	With an arena for `pool` this is allowed, and pointless: the arena
	releases everything at once.
*>
macro void @free_scanned_in(Allocator allocator, #value)
{
	var $Type = $Typeof(#value);
	$if $Type::kind == TypeKind.POINTER:
		release_scanned_in{$Type::inner}(allocator, #value);
	$else
		release_scanned_in{$Type}(allocator, &#value);
	$endif
}
