// The answer of a command in one block of memory that the library owns: the
// caller makes no arena, and frees no row.
//
// `collect_rows` makes a growing arena — the `DynamicArenaAllocator` of the
// standard library, whose pages beyond the first keep the arena's bump
// behaviour — reads the whole answer into it, and hands the list back
// together with the arena it lives in. One call, `Rows.free`, releases the
// rows, their strings and arrays, the list, and every page of the arena;
// until that call the rows are valid wherever they are taken, for the arena
// is not tied to a scope.

module sql;

import std::collections::list;

// How much memory one page of the arena holds. A page is taken from the heap
// whole, and the answer is carved out of it in pieces; a page that is too
// small makes many of them, and one that is too large sits unused. The page
// of an answer bigger than this is as big as the answer needs it to be.
const sz ROWS_PAGE_SIZE = 256 * mem::KB;

<*
	Every row of a command's answer, in one block of memory that
	`collect_rows` made for them.

	Release everything with one call, `free`: the rows, their strings and
	arrays, the list, and every page of the arena they live in. Nothing in it
	may be given to `@free_scanned` or `mem::free` — the memory is the
	arena's, and it leaves with `free`. The rows stay valid until then,
	wherever they are taken: the arena is not tied to a scope.
*>
struct Rows <Row>
{
	// The rows, in the order the result answered them.
	List{Row} items;

	// The arena the rows live in, which `free` releases page by page.
	allocators::DynamicArenaAllocator block;
}

// How many rows the answer holds.
fn sz Rows.len(&self)
{
	return self.items.len();
}

// Releases the whole answer in one call: the rows, their strings and arrays,
// the list, and the arena they live in.
fn void Rows.free(&self)
{
	self.block.free();
}

<*
	Runs a command and answers every row of its result in one block of memory
	that this function made, which `Rows.free` releases at once. No arena has
	to be made, and no row has to be freed: the block is the library's, and
	only the answer is the caller's. Use this in place of `query_rows` when
	the rows are done being used as a whole.

	Each field of `Row` is matched to a column as `query_rows_in` does, which
	reads every row. The block is made before the first row is read, sized by
	`Result.answer_size` when the driver knows it — PostgreSQL does, for its
	results are whole in the client by then — and the whole answer lands in
	ONE piece. A driver that cannot tell (SQLite, MySQL) leaves the arena to
	grow a page at a time. Either way the size is not a decision the caller
	makes.

	@param conn : "The connection to run the command on"
	@param command : "The command to run"
	@param args : "The values to bind to the parameters of the command"
	@return "Every row of the result, in order"
	@return? COMMAND_FAILED, PARSE_ERROR, UNSUPPORTED_SCAN_TYPE : "The command failed, or a row could not be scanned"
*>
fn Rows{Row}? collect_rows(sql::Connection conn, String command, args...) <Row>
{
	Result? made = conn.query(command, ...args);
	if (catch err = made)
	{
		return err~;
	}
	Result res = made;
	defer res.close();

	// One block for the whole answer when its size is known upfront: the
	// rows, the text of every value, and the breathing room the header of
	// each piece takes — twice the text covers the headers of the array
	// elements as well, whose count the size of the answer does not tell.
	// A driver that cannot tell keeps the page the answer starts in.
	sz block_size = ROWS_PAGE_SIZE;
	sz expected_rows = 0;
	if (try answer = res.answer_size())
	{
		expected_rows = answer.rows;
		if (answer.rows > 0 && answer.bytes > 0)
		{
			sz values = answer.rows * res.num_columns();
			block_size = answer.rows * Row::size
				+ 2 * answer.bytes + values * 24 + 64 * mem::KB;
		}
	}

	Rows{Row} out;
	out.block.init(mem, block_size);

	List{Row}? read = scan_result_in{Row}((Allocator)&out.block, res, expected_rows);
	if (catch err = read)
	{
		// Nothing of the answer is kept when it could not be read whole.
		out.block.free();
		return err~;
	}

	out.items = read;
	return out;
}
