module reader

import strings
import lexer

// NodeId is an index, never a pointer into a growable array.
pub type NodeId = i32

pub const no_node = NodeId(-1)
pub const nil_node = NodeId(0)
pub const max_depth = 512

pub enum Kind as u8 {
	empty_list
	boolean
	number
	character
	string_literal
	symbol
	pair
	vector
	bytevector
	reference
	keyword
}

// Abbreviation records a generated symbol without allocating its name.
pub enum Abbreviation as u8 {
	none
	quote
	quasiquote
	unquote
	unquote_splicing
	// Alt syntax shares the existing generated-symbol representation.
	alt_vector
	alt_remainder
	alt_not
	alt_and
	alt_or
	alt_define
	alt_set
	alt_begin
	alt_if
	alt_do
	alt_lambda
	alt_vector_ref
	alt_vector_set
	alt_let
	alt_statement
	syntax_quote
	syntax_quasiquote
	syntax_unquote
	syntax_unquote_splicing
	alt_lambda_star
	alt_define_star
}

// Node is a descriptive by-value view of one compact stored cell.
// It contains only scalar data and indices. Atoms refer to the arena's source.
// Pair links address nodes; vector first/count address the shared element buffer.
// Source offsets and columns use the lexer's UTF-8 byte convention.
pub struct Node {
pub:
	kind         Kind
	abbreviation Abbreviation
	car          NodeId = no_node
	cdr          NodeId = no_node
	first        int
	count        int
	start        int
	end          int
	line         int
	column       int
}

// Cell is the compact arena storage. Pair links and vector ranges are mutually
// exclusive, so they share two i32 payload fields. The line reference fills the
// alignment gap before full-width source offsets. node() exposes the unchanged
// descriptive Node view; neither source offsets nor positions are narrowed.
struct Cell {
	kind         Kind
	abbreviation Abbreviation
	flags        u8
	car          NodeId = no_node // pair car, keyword name cell, or vector offset
	cdr          NodeId = no_node // pair cdr, or vector element count
	line_index   u32 // zero is implicit source line 1; otherwise 1-based in lines
	start        int
	end          int
}

struct SourceLine {
	start  int
	number int
}

// DatumArena owns one source string, a contiguous node buffer and a flat vector-ID
// buffer. Nodes are read-only outside this module; IDs survive buffer growth.
pub struct DatumArena {
mut:
	source string
	flags    u8
	nodes    CellPool
	elements []NodeId
	lines    []SourceLine
}

// Document retains the arena and top-level form IDs from one source file.
pub struct Document {
pub:
	arena DatumArena
	forms []NodeId
}

// len includes the source-free empty-list sentinel at nil_node.
pub fn (a &DatumArena) len() int {
	return a.nodes.len
}

// storage_bytes reports reserved node/element/line buffer bytes, excluding source,
// top-level form IDs, allocator metadata and temporary parsing scratch space.
pub fn (a &DatumArena) storage_bytes() int {
	return a.nodes.cap * int(sizeof(Cell)) + a.elements.cap * int(sizeof(NodeId)) +
		a.lines.cap * int(sizeof(SourceLine))
}

// source_text returns the retained source without copying its bytes.
pub fn (a &DatumArena) source_text() string {
	return a.source
}

// node returns a node by value, so array reallocation cannot invalidate it.
pub fn (a &DatumArena) node(id NodeId) !Node {
	span := a.cell(id)!
	n := a.semantic_cell(id)!
	if id == nil_node {
		return Node{ kind: .empty_list }
	}
	line, column := a.position(span)
	return Node{
		kind:         n.kind
		abbreviation: n.abbreviation
		car:          if n.kind == .pair { n.car } else { no_node }
		cdr:          if n.kind == .pair { n.cdr } else { no_node }
		first:        if n.kind in [.vector, .bytevector] { int(n.car) } else { 0 }
		count:        if n.kind in [.vector, .bytevector] { int(n.cdr) } else { 0 }
		start:        span.start
		end:          span.end
		line:         line
		column:       column
	}
}

fn (a &DatumArena) position(n Cell) (int, int) {
	if n.line_index == 0 {
		return 1, n.start + 1
	}
	line := a.lines[int(n.line_index) - 1]
	return line.number, n.start - line.start + 1
}

fn (a &DatumArena) cell(id NodeId) !Cell {
	if id < 0 || int(id) >= a.nodes.len {
		return error('invalid reader node ID ${id}')
	}
	return a.stored(id)
}

@[inline]
fn (a &DatumArena) stored(id NodeId) Cell {
	// All internal IDs come from initialized arena cells; public entry points
	// validate before calling this. No pointer escapes or crosses a growth.
	unsafe {
		return (&Cell(a.nodes.data))[int(id)]
	}
}

@[inline]
fn (mut a DatumArena) initialize_sentinel() {
	// The constructor reserved capacity but left len zero. Initialize only the
	// sentinel and publish it, avoiding capacity-wide zeroing/default filling
	// followed by a second write of the same cell.
	unsafe {
		(&Cell(a.nodes.data))[0] = Cell{ kind: .empty_list }
		a.nodes.len = 1
	}
}

@[inline]
fn (mut a DatumArena) put_reserved(index int, value Cell) {
	// A batch reservation put this slot within len. The value
	// has no pointers/owned payload, and no arena view or slice is exposed.
	unsafe { (&Cell(a.nodes.data))[index] = value }
}

@[inline]
fn (a &DatumArena) element(index int) NodeId {
	// A validated vector index, or an internal traversal of its stored range,
	// establishes this flat-buffer index. Parsing initializes the whole range;
	// the arena is immutable during access and no pointer escapes.
	unsafe {
		return (&NodeId(a.elements.data))[index]
	}
}

// vector_at returns an element's node ID, with type and bounds checks.
pub fn (a &DatumArena) vector_at(id NodeId, index int) !NodeId {
	n := a.semantic_cell(id)!
	if n.kind != .vector || index < 0 || index >= int(n.cdr) {
		return error('invalid vector element ${index} for reader node ${id}')
	}
	return a.element(int(n.car) + index)
}

// raw_text copies the node's original source range. The sentinel has no source.
pub fn (a &DatumArena) raw_text(id NodeId) !string {
	n := a.cell(id)!
	return copy_source_range(a.source, n.start, n.end)
}

// symbol_name decodes R5RS's case-insensitive identifier spelling on demand.
pub fn (a &DatumArena) symbol_name(id NodeId) !string {
	n := a.semantic_cell(id)!
	if n.kind != .symbol {
		return error('reader node ${id} is not a symbol')
	}
	return a.symbol_text(n)
}

// The caller has already validated the cell's ID and symbol kind.
fn (a &DatumArena) symbol_text(n Cell) string {
	if n.abbreviation != .none {
		return abbreviation_name(n.abbreviation)
	}
	if n.flags & (2 | 4 | 16) != 0 { return decoded_identifier(a.source, n) }
	if n.flags & 1 != 0 { return copy_source_range(a.source, n.start, n.end) }
	first := first_upper(a.source, n.start, n.end)
	if first == n.end {
		return copy_source_range(a.source, n.start, n.end)
	}
	return folded_source(a.source, n.start, n.end, first)
}

// boolean_value decodes a boolean without allocating a string.
pub fn (a &DatumArena) boolean_value(id NodeId) !bool {
	n := a.semantic_cell(id)!
	if n.kind != .boolean {
		return error('reader node ${id} is not a boolean')
	}
	return a.source[n.start + 1] in [`t`, `T`]
}

// string_value decodes the two R5RS string escapes, allocating only the result.
pub fn (a &DatumArena) string_value(id NodeId) !string {
	n := a.semantic_cell(id)!
	if n.kind != .string_literal {
		return error('reader node ${id} is not a string')
	}
	start := n.start + 1
	end := n.end - 1
	if n.flags & 8 != 0 { return decoded_extended_string(a.source, start, end) }
	mut i := next_backslash(a.source, start, end)
	if i == end {
		return copy_source_range(a.source, start, end)
	}
	$if gcc || clang {
		$if !vile_scalar ? {
			return decoded_source(a.source, start, end, i)
		}
	}
	mut out := strings.new_buffer(end - start)
	mut run := start
	for {
		append_source(mut out, a.source, run, i)
		// The lexer validated the escape and its following byte. Copy that
		// byte in the next run, without rescanning it as another backslash.
		run = i + 1
		i = next_backslash(a.source, i + 2, end)
		if i == end {
			append_source(mut out, a.source, run, end)
			break
		}
	}
	return out.take_string()
}

// character_value decodes a lexer-validated named character or UTF-8 scalar.
pub fn (a &DatumArena) character_value(id NodeId) !rune {
	n := a.semantic_cell(id)!
	if n.kind != .character {
		return error('reader node ${id} is not a character')
	}
	return lexer.character_value(a.source, n.start, n.end, n.flags & 1 == 0)
}

@[inline]
fn (mut a DatumArena) add(n Cell) !NodeId {
	if a.nodes.len >= 2147483647 {
		return error('reader node arena exceeds NodeId range')
	}
	id := NodeId(a.nodes.len)
	if a.nodes.len == a.nodes.cap {
		a.nodes.ensure_cap(a.nodes.len + 1)
	}
	// Grow before taking the pointer; initialize the slot before publishing len.
	// The private, slice-free buffer owns plain scalar Cells, so there is no
	// copy-on-write or element ownership work for generic array.push to perform.
	unsafe {
		(&Cell(a.nodes.data))[int(id)] = n
		a.nodes.len++
	}
	return id
}

fn (mut a DatumArena) reserve_cells(count int, final bool) !int {
	// Callers supply either a nonempty list's pending count or exactly three
	// abbreviation cells; count is positive before reaching this helper.
	if count > 2147483647 - a.nodes.len {
		return error('reader node arena exceeds NodeId range')
	}
	start := a.nodes.len
	required := start + count
	// At EOF the final large list has an exact known size. Avoid doubling a
	// large arena merely to accommodate its final few cells (plus sentinel).
	if final && count >= 256 && required > a.nodes.cap {
		a.reserve_exact(required)
	}
	// The parser immediately initializes every reserved slot, without further
	// allocation or error paths. The NodeId check above also bounds new length.
	a.nodes.ensure_cap(required)
	a.nodes.len = required
	return start
}

fn (mut a DatumArena) reserve_exact(capacity int) {
	a.nodes.resize(capacity)
}

fn (mut a DatumArena) append_elements(pending []NodeId, start int, count int) {
	if count == 0 {
		return
	}
	// The live scratch range is initialized and bounded by pending.len. Source
	// and destination are distinct private buffers; only the destination grows.
	// No pointer survives this copy. Avoid a slice, which marks scratch shared.
	unsafe { a.elements.push_many(&pending[start], count) }
}

fn abbreviation_name(kind Abbreviation) string {
	return match kind {
		.none { '' }
		.quote { 'quote' }
		.quasiquote { 'quasiquote' }
		.unquote { 'unquote' }
		.unquote_splicing { 'unquote-splicing' }
		.alt_vector { 'vector' }
		.alt_remainder { 'remainder' }
		.alt_not { 'not' }
		.alt_and { 'and' }
		.alt_or { 'or' }
		.alt_define { 'define' }
		.alt_set { 'set!' }
		.alt_begin { 'begin' }
		.alt_if { 'if' }
		.alt_do { 'do' }
		.alt_lambda { 'lambda' }
		.alt_lambda_star { 'lambda*' }
		.alt_define_star { 'define*' }
		.alt_vector_ref { 'vector-ref' }
		.alt_vector_set { 'vector-set!' }
		.alt_let { 'let' }
		.alt_statement { 'vile:statement' }
		.syntax_quote { 'syntax' }
		.syntax_quasiquote { 'quasisyntax' }
		.syntax_unquote { 'unsyntax' }
		.syntax_unquote_splicing { 'unsyntax-splicing' }
	}
}

fn write_symbol(mut out strings.Buffer, source string, n Cell) {
	if n.abbreviation != .none {
		out.write_string(abbreviation_name(n.abbreviation))
		return
	}
	if n.end - n.start <= 4 {
		for i := n.start; i < n.end; i++ {
			c := source[i]
			out.write_u8(if c >= `A` && c <= `Z` { c + 32 } else { c })
		}
		return
	}
	first := first_upper(source, n.start, n.end)
	write_folded_symbol(mut out, source, n, first)
}

// first was found by the caller; do not repeat case detection or kind checks.
fn write_folded_symbol(mut out strings.Buffer, source string, n Cell, first int) {
	start := out.len()
	append_source(mut out, source, n.start, n.end)
	for i := first; i < n.end; i++ {
		c := source[i]
		if c >= `A` && c <= `Z` {
			unsafe { out.set_byte_unchecked(start + i - n.start, c + 32) }
		}
	}
}

@[inline]
fn append_source(mut out strings.Buffer, source string, start int, end int) {
	if end - start <= 4 {
		for i := start; i < end; i++ {
			out.write_u8(source[i])
		}
		return
	}
	// Only validated source ranges from immutable arena cells reach here.
	// The arena retains source; write_ptr copies synchronously into separate
	// storage, and no pointer is retained.
	unsafe { out.write_ptr(source.str + start, end - start) }
}
