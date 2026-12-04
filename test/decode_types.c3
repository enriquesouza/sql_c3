// Types with their own `decode` for the tests, shared by the test modules.
module decodetypes;

// A struct that inlines a type the scanner reads by itself. Its text is read
// by its own `decode`, which only sets the cents.
struct Money
{
	inline long cents;
	String currency;
}

fn void? Money.decode(&self, ZString raw_value) @dynamic
{
	self.cents = raw_value.str_view().to_long()!!;
}

// A distinct type of a type the scanner reads by itself, with its own `decode`.
typedef Sku = long;

fn void? Sku.decode(&self, ZString raw_value) @dynamic
{
	*self = (Sku)(raw_value.str_view().to_long()!!);
}

// A struct without `decode`, which cannot be scanned.
struct Plain
{
	long value;
}
