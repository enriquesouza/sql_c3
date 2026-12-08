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

// The format of a parameter on the wire: 0 text, 1 binary.
const CInt PARAM_FORMAT_TEXT = 0;

const CInt PARAM_FORMAT_BINARY = 1;

// The microseconds of a second.
const long MICROSECONDS_PER_SECOND = (long)time::SEC;

// 2000-01-01, the epoch of PostgreSQL, in microseconds before the Unix epoch.
const long POSTGRES_EPOCH_OFFSET_MICROSECONDS = 946684800 * MICROSECONDS_PER_SECOND;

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

// The bytes of one element of the array of the element `element`: 0 for a
// text, whose length travels with each element.
fn sz element_size_of(typeid element)
{
	if (element == long::typeid || element == double::typeid) return 8;
	if (element == int::typeid) return 4;
	if (element == bool::typeid) return 1;
	return 0;
}

// Appends an unsigned 32-bit number, network byte order, the unit of every
// count, dimension and length of the binary formats.
fn void append_unit(List{char}* bytes, uint unit)
{
	for (int bit_index = 24; bit_index >= 0; bit_index -= 8)
	{
		bytes.push((char)((unit >> bit_index) & 0xff));
	}
}

// Appends a signed 64-bit number, network byte order.
fn void append_int64(List{char}* bytes, long number)
{
	for (int bit_index = 56; bit_index >= 0; bit_index -= 8)
	{
		bytes.push((char)((number >> bit_index) & 0xff));
	}
}

// Appends a double as its IEEE 754 bits, network byte order.
fn void append_double(List{char}* bytes, double number)
{
	ulong bits = bitcast(number, ulong);
	for (int bit_index = 56; bit_index >= 0; bit_index -= 8)
	{
		bytes.push((char)((bits >> bit_index) & 0xff));
	}
}

// Appends the bytes of the value at `slot`.
fn void append_bytes(List{char}* bytes, char* slot, sz count)
{
	for (sz byte_index = 0; byte_index < count; byte_index++)
	{
		bytes.push(slot[byte_index]);
	}
}

// Appends one element of the array of the element type `element`, read at
// `slot`: a text as its length and bytes, a bool as one byte, a whole number
// or a real number as its length and its bytes in the network byte order.
fn void append_element(List{char}* bytes, typeid element, char* slot)
{
	if (element == String::typeid)
	{
		String text = *(String*)slot;
		append_unit(bytes, (uint)text.len);
		append_bytes(bytes, text.ptr, text.len);
	}
	else if (element == long::typeid)
	{
		append_unit(bytes, (uint)8);
		append_int64(bytes, *(long*)slot);
	}
	else if (element == int::typeid)
	{
		append_unit(bytes, (uint)4);
		append_unit(bytes, (uint)*(int*)slot);
	}
	else if (element == double::typeid)
	{
		append_unit(bytes, (uint)8);
		append_double(bytes, *(double*)slot);
	}
	else
	{
		append_unit(bytes, (uint)1);
		bytes.push(*(char*)slot != 0 ? 1 : 0);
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
struct SliceLayout
{
	void* ptr;
	sz len;
}

// One parameter as libpq receives it: its type, its format and its bytes.
struct NativeParam
{
	Oid oid;

	CInt format;

	// The bytes of the parameter in its format, in the list that owns them. A
	// text parameter ends with a zero byte, which the count in `length` does
	// not include.
	List{char} bytes;

	CInt length;
}

// Appends the binary format of one timestamp: the microseconds since the
// epoch of PostgreSQL, as a signed 64-bit number. The time of a TzDateTime is
// an absolute instant already, so its offset never reaches the wire.
fn void append_timestamp(List{char}* bytes, Time instant)
{
	append_int64(bytes, (long)instant - POSTGRES_EPOCH_OFFSET_MICROSECONDS);
}

// Fills `param` from the value of type `t` at `value`, which is bound in the
// binary format.
fn void encode_native(NativeParam* param, Allocator allocator, typeid t, void* value)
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
			SliceLayout slice = *(SliceLayout*)value;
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
	param.oid = native_oid_of(t);
	param.format = PARAM_FORMAT_BINARY;
	param.bytes = bytes;
	param.length = (CInt)bytes.len();
}

// Fills `param` with the text of one parameter: a zero-ended copy of `text`.
fn void encode_text(NativeParam* param, Allocator allocator, String text)
{
	List{char} bytes = {};
	bytes.init(allocator);
	append_bytes(&bytes, text.ptr, text.len);
	bytes.push(0);
	param.oid = (Oid)0;
	param.format = PARAM_FORMAT_TEXT;
	param.bytes = bytes;
	param.length = (CInt)(bytes.len() - 1);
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
	sz argument_count = args.len;
	NativeParam[] params = alloc::new_array(mem, NativeParam, argument_count);
	defer
	{
		foreach (&param : params) param.bytes.free();
		mem::free(params.ptr);
	}

	Oid[] types = alloc::new_array(mem, Oid, argument_count);
	CInt[] lengths = alloc::new_array(mem, CInt, argument_count);
	CInt[] formats = alloc::new_array(mem, CInt, argument_count);
	ZString[] values = alloc::new_array(mem, ZString, argument_count);
	defer
	{
		mem::free(types.ptr);
		mem::free(lengths.ptr);
		mem::free(formats.ptr);
		mem::free(values.ptr);
	}

	foreach (index, argument : args)
	{
		any value = sql::param_value(argument);
		if (sql::param_is_null(value))
		{
			types[index] = (Oid)0;
			formats[index] = PARAM_FORMAT_TEXT;
			lengths[index] = 0;
			values[index] = null;
		}
		else if (is_native_type(value.type))
		{
			encode_native(&params[index], mem, value.type, value.ptr);
			types[index] = params[index].oid;
			formats[index] = PARAM_FORMAT_BINARY;
			lengths[index] = params[index].length;
			values[index] = (ZString)params[index].bytes.array_view().ptr;
		}
		else
		{
			DString text = {};
			text.init(mem);
			defer text.free();
			if (catch text.appendf("%s", value)) return sql::PARAM_BINDING_FAILED~;
			foreach (byte : text.str_view())
			{
				if (byte == 0) return sql::PARAM_BINDING_FAILED~;
			}
			encode_text(&params[index], mem, text.str_view());
			types[index] = (Oid)0;
			formats[index] = PARAM_FORMAT_TEXT;
			lengths[index] = params[index].length;
			values[index] = (ZString)params[index].bytes.array_view().ptr;
		}
	}

	ZString command_copy = command.zstr_copy(mem);
	defer mem::free(command_copy);
	PGresult res = pq::exec_params(self.conn, command_copy, (CInt)argument_count, types.ptr,
	                               values.ptr, lengths.ptr, formats.ptr, 0);
	return self.checked_result(res);
}
