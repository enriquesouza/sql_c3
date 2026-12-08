// Tests of what a pointer parameter carries: the value it points to, or a
// SQL NULL when it points to nothing. A parameter reaches a driver in a
// varargs list, so every argument here is passed through one.
module paramvaluetest;

import std::io;
import sql;

fn any the_value_of_the_first_argument(args...)
{
	foreach (argument : args) return sql::param_value(argument);
	return (any){};
}

fn typeid the_type_of_the_first_argument(args...)
{
	foreach (argument : args) return argument.type;
	return void::typeid;
}

fn void test_a_pointer_parameter_is_the_value_it_points_to() @test
{
	String note = "a note";
	double price = 1234.5;
	long whole = 42;

	assert(the_type_of_the_first_argument(&note) == String*::typeid, "A pointer argument reaches the driver as a pointer, which is why it has to be followed");
	assert(the_type_of_the_first_argument(whole) == long::typeid, "And a value argument reaches it as its value");

	any note_value = the_value_of_the_first_argument(&note);
	any price_value = the_value_of_the_first_argument(&price);
	any whole_value = the_value_of_the_first_argument(&whole);

	assert(note_value.type == String::typeid, "A String* parameter is a String");
	assert(note_value.ptr == &note, "And it is the string itself, and not the pointer");
	assert(*(String*)note_value.ptr == note, "The text of the value is the text of the variable");
	assert(price_value.type == double::typeid && price_value.ptr == &price, "A double* parameter is the double itself");
	assert(whole_value.type == long::typeid && whole_value.ptr == &whole, "A long* parameter is the long itself");
}

fn void test_a_null_pointer_parameter_is_a_sql_null() @test
{
	String* no_note = null;
	double* no_price = null;

	any note_value = the_value_of_the_first_argument(no_note);
	any price_value = the_value_of_the_first_argument(no_price);

	assert(sql::param_is_null(note_value), "A null String* is a NULL parameter");
	assert(sql::param_is_null(price_value), "A null double* is a NULL parameter");
}

fn void test_a_value_parameter_is_answered_as_it_came() @test
{
	long whole = 42;

	any whole_value = the_value_of_the_first_argument(whole);

	assert(whole_value.type == long::typeid && *(long*)whole_value.ptr == 42, "A value parameter is not a pointer, and keeps its value");
}

fn void test_a_zero_ended_text_is_answered_as_it_came() @test
{
	ZString note = "a note";

	any value = the_value_of_the_first_argument(note);
	DString text = {};
	text.init(mem);
	defer (void)text.free();
	text.appendf("%s", value)!!;

	assert(value.type == ZString::typeid, "A char* is a text, and is not read as a pointer to one character");
	assert(text.str_view() == "a note", "And it is bound as the text it holds");
}

fn void test_a_pointer_to_a_pointer_is_followed_to_its_value() @test
{
	String note = "a note";
	String* pointer = &note;
	String** pointer_to_pointer = &pointer;

	any value = the_value_of_the_first_argument(pointer_to_pointer);

	assert(value.type == String::typeid && value.ptr == &note, "A String** is followed to the string");

	pointer = null;
	any no_value = the_value_of_the_first_argument(pointer_to_pointer);

	assert(sql::param_is_null(no_value), "And to NULL when the pointer it points to is null");
}
