// Native parameter binding of the PostgreSQL driver.
//
// A parameter that is a whole number, a bool or a text is bound as text, as
// it always was. A parameter of one of the types below is bound in the binary
// format of PostgreSQL instead, under the type the column has:
//
//   DateTime, TzDateTime  -> timestamptz, microseconds intact
//   double, float         -> float8, the exact value
//   T[] and List{T} of long, int, double, bool, String
//                         -> the array type of the element
//
// A pointer to a value is the value it points to, and a null pointer is a
// SQL NULL: a `double*` is bound as that double, or as NULL.
//
// The type of a parameter is only known at runtime, as the typeid of the
// `any` that carries it. A typeid says its kind, its size and, of a slice,
// its element; it does not say which element a List has, so the five lists
// of the element types above are told apart by their exact typeid.
module sql_pq @feat(!NO_PQ);

import std::collections;
import std::time;
import pq;
import sql;

const Duration POSTGRES_EPOCH_OFFSET = (Duration)946684800 * time::SEC;

// Whether `t` is a timestamp, a real number, an array or a list of the
// element types the binary format carries.
fn bool is_native_type(typeid t)
{
	if (t == DateTime::typeid || t == TzDateTime::typeid) return true;
	if (t == double::typeid || t == float::typeid) return true;
	if (t.kind == TypeKind.SLICE) return is_array_element(t.inner);
	if (t.kind == TypeKind.STRUCT) return is_list_type(t);
	return false;
}

// Whether `t` is one of the array element types.
fn bool is_array_element(typeid t)
{
	return t == long::typeid || t == int::typeid || t == double::typeid
		|| t == bool::typeid || t == String::typeid;
}

// Whether `t` is the List of one of the array element types.
fn bool is_list_type(typeid t)
{
	return t == List{long}::typeid || t == List{int}::typeid || t == List{double}::typeid
		|| t == List{bool}::typeid || t == List{String}::typeid;
}

// The element type of the array of `t`: of a slice its element, of a list the
// one its typeid names.
fn typeid array_element_of(typeid t)
{
	if (t.kind == TypeKind.SLICE) return t.inner;
	if (t == List{long}::typeid) return long::typeid;
	if (t == List{int}::typeid) return int::typeid;
	if (t == List{double}::typeid) return double::typeid;
	if (t == List{bool}::typeid) return bool::typeid;
	return String::typeid;
}

// The Oid of the PostgreSQL type of a native parameter of type `t`.
fn Oid native_oid_of(typeid t)
{
	if (t == DateTime::typeid || t == TzDateTime::typeid) return Oid.TIMESTAMPTZOID;
	if (t == double::typeid || t == float::typeid) return Oid.FLOAT8OID;
	return array_oid_of(array_element_of(t));
}

// The Oid of the element type `element` itself.
fn Oid element_oid_of(typeid element)
{
	if (element == long::typeid) return Oid.INT8OID;
	if (element == int::typeid) return Oid.INT4OID;
	if (element == double::typeid) return Oid.FLOAT8OID;
	if (element == bool::typeid) return Oid.BOOLOID;
	return Oid.TEXTOID;
}

// The Oid of the array type of the element `element`.
fn Oid array_oid_of(typeid element)
{
	if (element == long::typeid) return Oid.INT8ARRAYOID;
	if (element == int::typeid) return Oid.INT4ARRAYOID;
	if (element == double::typeid) return Oid.FLOAT8ARRAYOID;
	if (element == bool::typeid) return Oid.BOOLARRAYOID;
	return Oid.TEXTARRAYOID;
}

excuse VARIABLE_ELEMENT_SIZE;

fn sz? element_size_of(typeid element)
{
	if (element == long::typeid)
	{
		return long::size;
	}
	if (element == double::typeid)
	{
		return double::size;
	}
	if (element == int::typeid)
	{
		return int::size;
	}
	if (element == bool::typeid)
	{
		return bool::size;
	}
	if (element == String::typeid)
	{
		return VARIABLE_ELEMENT_SIZE~;
	}
	return sql::UNSUPPORTED_BIND_TYPE~;
}

// Appends an unsigned 32-bit number, network byte order, the unit of every
// count, dimension and length of the binary formats.
fn void append_unit(List{char}* bytes, uint unit)
{
	char[uint::size] buffer @noinit;
	bitorder::store_be(&buffer, unit);
	bytes.push_all(&buffer);
}

// Appends a signed 64-bit number, network byte order.
fn void append_int64(List{char}* bytes, long number)
{
	char[long::size] buffer @noinit;
	bitorder::store_be(&buffer, number);
	bytes.push_all(&buffer);
}

// Appends a double as its IEEE 754 bits, network byte order.
fn void append_double(List{char}* bytes, double number)
{
	char[ulong::size] buffer @noinit;
	bitorder::store_be(&buffer, bitcast(number, ulong));
	bytes.push_all(&buffer);
}

fn void append_element(List{char}* bytes, typeid element, char* slot)
{
	if (element == String::typeid)
	{
		String text = *(String*)slot;
		append_unit(bytes, (uint)text.len);
		bytes.push_all(text);
	}
	else if (element == long::typeid)
	{
		append_unit(bytes, (uint)long::size);
		append_int64(bytes, *(long*)slot);
	}
	else if (element == int::typeid)
	{
		append_unit(bytes, (uint)int::size);
		append_unit(bytes, (uint)*(int*)slot);
	}
	else if (element == double::typeid)
	{
		append_unit(bytes, (uint)double::size);
		append_double(bytes, *(double*)slot);
	}
	else
	{
		append_unit(bytes, (uint)bool::size);
		if (*(bool*)slot)
		{
			bytes.push(1);
		}
		else
		{
			bytes.push(0);
		}
	}
}

// Appends the binary format of a one-dimensional array: the header of twenty
// bytes (the count of dimensions, no offset, the Oid of the ELEMENT type, the
// length and the lower bound of the one dimension), then every element.
fn void append_array(List{char}* bytes, Oid element_oid, typeid element, sz count, char* first_slot)
{
	append_unit(bytes, 1);
	append_unit(bytes, 0);
	append_unit(bytes, (uint)element_oid);
	append_unit(bytes, (uint)count);
	append_unit(bytes, 1);
	for (sz element_index = 0; element_index < count; element_index++)
	{
		append_element(bytes, element, first_slot + element_index * element.size);
	}
}

// The fixed layout that every List{T} of the stdlib has, read through a
// pointer to a list whose element type is only known at runtime.
struct ListLayout
{
	sz size;
	sz capacity;
	Allocator allocator;
	void* entries;
}

// The layout of a slice, read through a pointer to a slice whose element type
// is only known at runtime.
alias SliceLayout = SliceRaw;

struct NativeParam
{
	Oid oid;
	pq::ColumnFormatCode format;
	List{char} bytes;
}

fn CInt NativeParam.wire_length(&self)
{
	if (self.format == pq::ColumnFormatCode.TEXT)
	{
		return 0;
	}
	return (CInt)self.bytes.len();
}

fn void append_timestamp(List{char}* bytes, Time instant)
{
	append_int64(bytes, (long)instant - (long)POSTGRES_EPOCH_OFFSET);
}

fn NativeParam encode_native(Allocator allocator, typeid t, void* value)
{
	List{char} bytes = {};
	bytes.init(allocator);
	if (t == DateTime::typeid)
	{
		DateTime stamp = *(DateTime*)value;
		append_timestamp(&bytes, stamp.time);
	}
	else if (t == TzDateTime::typeid)
	{
		TzDateTime stamp = *(TzDateTime*)value;
		append_timestamp(&bytes, stamp.date_time.time);
	}
	else if (t == double::typeid)
	{
		append_double(&bytes, *(double*)value);
	}
	else if (t == float::typeid)
	{
		append_double(&bytes, (double)*(float*)value);
	}
	else
	{
		typeid element = array_element_of(t);
		sz count;
		char* first_slot;
		if (t.kind == TypeKind.SLICE)
		{
			SliceRaw slice = *(SliceRaw*)value;
			count = slice.len;
			first_slot = (char*)slice.ptr;
		}
		else
		{
			ListLayout list = *(ListLayout*)value;
			count = list.size;
			first_slot = (char*)list.entries;
		}
		append_array(&bytes, element_oid_of(element), element, count, first_slot);
	}
	return {
		.oid = native_oid_of(t),
		.format = pq::ColumnFormatCode.BINARY,
		.bytes = bytes,
	};
}

fn NativeParam encode_text(Allocator allocator, String text)
{
	List{char} bytes = {};
	bytes.init(allocator);
	bytes.push_all(text);
	bytes.push(0);
	return {
		.oid = (Oid)0,
		.format = pq::ColumnFormatCode.TEXT,
		.bytes = bytes,
	};
}

// Whether any of the arguments of a command is of a native type. Reads the
// list the way it arrives: directly, or forwarded through another varargs.
fn bool argument_list_holds_a_native(args...)
{
	foreach (argument : args)
	{
		any value = sql::param_value(argument);
		if (sql::param_is_null(value)) continue;
		if (is_native_type(value.type)) return true;
	}
	return false;
}

// Binds every argument of `command` the way its type asks and runs it: a
// native type in the binary format, anything else as text, and a null
// pointer as SQL NULL. A pointer that is not null binds the value it points
// to.
//
// @return? sql::PARAM_BINDING_FAILED : "A text parameter holds a zero byte"
fn PGresult? PostgresConnection.bind_native_and_exec(&self, String command, args...)
{
	return self.bind_native_and_exec_in(mem, command, ...args);
}

fn PGresult? PostgresConnection.bind_native_and_exec_in(&self, Allocator arena, String command, args...)
{
	sz argument_count = args.len;
	NativeParam[] params = alloc::new_array(arena, NativeParam, argument_count);
	defer
	{
		if (sql_allocator_is_the_heap(arena))
		{
			foreach (&param : params) param.bytes.free();
		}
		sql_free_if_the_heap(arena, params.ptr);
	}

	Oid[] types = alloc::new_array(arena, Oid, argument_count);
	CInt[] lengths = alloc::new_array(arena, CInt, argument_count);
	CInt[] formats = alloc::new_array(arena, CInt, argument_count);
	ZString[] values = alloc::new_array(arena, ZString, argument_count);
	defer
	{
		sql_free_if_the_heap(arena, types.ptr);
		sql_free_if_the_heap(arena, lengths.ptr);
		sql_free_if_the_heap(arena, formats.ptr);
		sql_free_if_the_heap(arena, values.ptr);
	}

	foreach (index, argument : args)
	{
		any value = sql::param_value(argument);
		if (sql::param_is_null(value))
		{
			types[index] = (Oid)0;
			formats[index] = pq::ColumnFormatCode.TEXT.ordinal;
			lengths[index] = 0;
			values[index] = null;
		}
		else if (is_native_type(value.type))
		{
			params[index] = encode_native(arena, value.type, value.ptr);
			types[index] = params[index].oid;
			formats[index] = params[index].format.ordinal;
			lengths[index] = params[index].wire_length();
			values[index] = (ZString)params[index].bytes.array_view().ptr;
		}
		else
		{
			DString text = {};
			text.init(arena);
			defer sql_free_dstring_if_the_heap(&text, arena);
			if (catch text.appendf("%s", value))
			{
				return sql::PARAM_BINDING_FAILED~;
			}
			if (text.str_view().contains_char('\0'))
			{
				return sql::PARAM_BINDING_FAILED~;
			}
			params[index] = encode_text(arena, text.str_view());
			types[index] = params[index].oid;
			formats[index] = params[index].format.ordinal;
			lengths[index] = params[index].wire_length();
			values[index] = (ZString)params[index].bytes.array_view().ptr;
		}
	}

	ZString command_copy = command.zstr_copy(arena);
	defer sql_free_if_the_heap(arena, command_copy);
	PGresult res = pq::exec_params(self.conn, command_copy, (CInt)argument_count, types.ptr,
	                               values.ptr, lengths.ptr, formats.ptr, 0);
	return self.checked_result(res);
}
