module scheme

import reader

// Kind identifies a runtime value. Value{} is the unspecified result of a
// definition or an empty begin. Only #f is false in a Scheme conditional.
pub enum Kind as u8 {
	unspecified
	nil
	boolean
	integer
	rational
	real
	character
	string
	symbol
	pair
	vector
	procedure
	multiple
	iteration
	promise
	wind_frame
	wind_plan
	uninitialized
	input_port
	output_port
	eof
	file_extent
	environment
	parameter_context
	indexed_iteration
	port_default
	bytevector
	record
	record_type
	record_spec
	global_reference
	library_declaration
	library_imports
	library_instance
	library_import_state
	sorting
	list_utility
	enumeration
	big_integer
	big_rational
	hashtable
	hashtable_operation
	exact_complex
	inexact_complex
	record_constructor_descriptor
	record_uid
	codec
	transcoder
	scope_function
	syntax
	syntax_captures
	port_position
	port_operation
	custom_port_position
	input_output_port
	keyword
	goops_class
	goops_instance
	goops_generic_data
	goops_method
	goops_next_data
	goops_equal_cursor
	goops_slot
	goops_migration
}

// Value is a copyable handle. Scalars live inline; compound payloads are
// GC objects; literal handles carry a read-only flag. Keeping a Value keeps
// its payload and closures alive.
// Payload tags and pointers are private, so only the constructors below can
// establish them. There is no process-global VM or permanent object registry.
pub struct Value {
	tag       Kind
	read_only bool
	// A graph-bearing literal may be cyclic; this flag uses existing header padding.
	datum_graph bool
	// Wrapped syntax uses this existing alignment gap as an arena node index.
	// Ordinary values keep zero; the payload union retains its original offset.
	syntax_index i32
	// Default the containing field, rather than a union member: this compiler
	// otherwise emits that member after an explicitly selected scalar member.
	bits ValueBits = ValueBits{ payload: unsafe { nil } }
}

// The tag selects one active member. A real pointer member keeps compound
// handles visible to the conservative GC; no pointer bits are hidden in a
// float, offset, or compressed integer representation.
union ValueBits {
	whole   i64
	float   f64
	payload voidptr
}

@[inline]
fn (v Value) whole() i64 {
	return unsafe { v.bits.whole }
}

@[inline]
fn (v Value) floating() f64 {
	return unsafe { v.bits.float }
}

@[inline]
fn (v Value) pointer() voidptr {
	return unsafe { v.bits.payload }
}

@[inline]
fn payload_value(tag Kind, payload voidptr) Value {
	return Value{ tag: tag, bits: ValueBits{ payload: payload } }
}

@[heap]
struct Text {
	value string
}

@[heap]
struct StringData {
	// Character replacement/fill preserves this count even when byte width changes.
	length int
mut:
	value    string
	revision u64
	// A character/byte cursor is numeric metadata, with no borrowed storage.
	// Atomic access allows readers of immutable strings to share the cursor.
	cursor_position u64
	cursor_revision u64
}

@[heap]
struct Pair {
mut:
	car Value
	cdr Value
}

@[heap]
struct Vector {
mut:
	items []Value
}

struct Rational {
	numerator   i64
	denominator i64
}

pub fn (v Value) kind() Kind {
	return v.goops_kind()
}

pub fn unspecified() Value {
	return Value{}
}

pub fn nil_value() Value {
	return Value{ tag: .nil }
}

pub fn boolean(value bool) Value {
	return Value{ tag: .boolean, bits: ValueBits{ whole: if value { 1 } else { 0 } } }
}

pub fn integer(value i64) Value {
	return Value{ tag: .integer, bits: ValueBits{ whole: value } }
}

pub fn real(value f64) Value {
	return Value{ tag: .real, bits: ValueBits{ float: value } }
}

pub fn character(value rune) !Value {
	if value < 0 || value > 0x10ffff || (value >= 0xd800 && value <= 0xdfff) {
		return failure('invalid Unicode character')
	}
	return Value{ tag: .character, bits: ValueBits{ whole: i64(value) } }
}

// string_value owns a copy, independent of the caller's string allocation.
pub fn string_value(value string) Value {
	return text_value(.string, value.clone())
}

// symbol reads one source identifier. Default case folding matches Scheme
// source; pass fold_case:false for a case-sensitive host name.
pub fn symbol(name string, options reader.ReadOptions) !Value {
	return text_value(.symbol, identifier(name, options)!)
}

fn text_value(tag Kind, value string) Value {
	if tag == .string { return owned_string(value, unicode_length(value)) }
	return payload_value(tag, &Text{ value: value })
}

fn owned_string(value string, length int) Value {
	return payload_value(.string, &StringData{ value: value, length: length })
}

pub fn cons(car Value, cdr Value) Value {
	return payload_value(.pair, &Pair{ car: car, cdr: cdr })
}

pub fn list(items []Value) Value {
	mut result := nil_value()
	for i := items.len - 1; i >= 0; i-- { result = cons(items[i], result) }
	return result
}

pub fn vector(items []Value) Value {
	return payload_value(.vector, &Vector{ items: items.clone() })
}

// values returns zero, one, or several Scheme results. The single-result case
// needs no box; a multiple-result box owns its argument container.
pub fn values(items []Value) Value {
	if items.len == 1 { return items[0] }
	if items.len == 0 { return Value{ tag: .multiple } }
	return payload_value(.multiple, &Vector{ items: items.clone() })
}

// as_values returns an independent result container, including for ordinary
// single-valued eval/call results. Individual compound handles remain shared.
pub fn (v Value) as_values() []Value {
	if v.tag != .multiple { return [v] }
	if v.pointer() == unsafe { nil } { return []Value{} }
	return v.vector_pointer().items.clone()
}

pub fn (v Value) is_true() bool {
	return v.tag != .boolean || v.whole() != 0
}

pub fn (v Value) as_boolean() !bool {
	if v.tag != .boolean { return failure('expected a boolean, got ${v.tag}') }
	return v.whole() != 0
}

pub fn (v Value) as_integer() !i64 {
	if v.tag == .big_integer { return failure('exact integer exceeds signed-64-bit host range') }
	if v.tag != .integer { return failure('expected an integer, got ${v.tag}') }
	return v.whole()
}

// as_real converts any supported number to an inexact V f64.
pub fn (v Value) as_real() !f64 {
	match v.tag {
		.integer { return f64(v.whole()) }
		.real { return v.floating() }
		.big_integer, .big_rational {
			n, d := big_exact_parts(v)!
			return big_fraction_real(n, d)
		}
		.rational {
			r := v.rational_pointer()
			return rational_real(r.numerator, r.denominator)
		}
		else { return failure('expected a number, got ${v.tag}') }
	}
}

pub fn (v Value) as_rational() !(i64, i64) {
	if v.tag == .integer { return v.whole(), i64(1) }
	if is_big_exact(v) { return failure('exact rational exceeds signed-64-bit host components') }
	if v.tag != .rational { return failure('expected an exact number, got ${v.tag}') }
	r := v.rational_pointer()
	return r.numerator, r.denominator
}

// Text and array accessors copy their containers. A V host can free or modify
// the returned container without changing a value retained by Scheme.
pub fn (v Value) as_string() !string {
	if v.tag != .string { return failure('expected a string, got ${v.tag}') }
	return v.string_pointer().value.clone()
}

pub fn (v Value) symbol_name() !string {
	if v.tag != .symbol { return failure('expected a symbol, got ${v.tag}') }
	return v.symbol_pointer().value.clone()
}

pub fn (v Value) as_character() !rune {
	if v.tag != .character { return failure('expected a character, got ${v.tag}') }
	return rune(v.whole())
}

pub fn (v Value) pair_parts() !(Value, Value) {
	if v.tag != .pair { return failure('expected a pair, got ${v.tag}') }
	p := v.pair_pointer()
	return p.car, p.cdr
}

pub fn (v Value) vector_items() ![]Value {
	if v.tag != .vector { return failure('expected a vector, got ${v.tag}') }
	return v.vector_pointer().items.clone()
}

pub fn (v Value) list_items() ![]Value {
	length := v.list_length()!
	mut items := value_storage(length)
	mut current := v
	for i in 0 .. length {
		pair := current.pair_pointer()
		container_store_validated(mut items, i, pair.car)
		current = pair.cdr
	}
	return items
}

// Count and detect circular cdr chains with constant scratch space.
fn (v Value) list_length() !int {
	// Ordinary literal trees cannot acquire cycles. Labelled literals can be
	// cyclic at construction, so graph data still needs the bounded check.
	if v.read_only && !v.datum_graph {
		mut length := 0
		mut cursor := v
		for cursor.tag == .pair {
			length++
			cursor = cursor.pair_pointer().cdr
		}
		if cursor.tag != .nil { return failure('expected a proper list') }
		return length
	}
	mut count := 0
	mut current := v
	mut slow := v
	for current.tag == .pair {
		count++
		current = current.pair_pointer().cdr
		if count % 2 == 0 {
			slow = slow.pair_pointer().cdr
			if current.tag == .pair && current.pointer() == slow.pointer() {
				return failure('expected a proper list, got a circular list')
			}
		}
	}
	if current.tag != .nil { return failure('expected a proper list') }
	return count
}

fn literal_value(value Value) Value {
	return Value{ ...value, read_only: true }
}

fn (v Value) require_mutable(kind Kind) ! {
	if v.tag != kind { return failure('expected a ${kind}, got ${v.tag}') }
	if v.read_only { return failure('cannot modify a literal or constant ${kind}') }
}

// These private casts are the only type-erased payload access. Each call is
// guarded by its tag, and constructors allocate exactly the corresponding
// GC-managed type. Compound values expose no raw payload pointer.
fn (v Value) symbol_pointer() &Text {
	return unsafe { &Text(v.pointer()) }
}

fn (v Value) pair_pointer() &Pair {
	return unsafe { &Pair(v.pointer()) }
}

fn (v Value) vector_pointer() &Vector {
	return unsafe { &Vector(v.pointer()) }
}

fn (v Value) rational_pointer() &Rational {
	return unsafe { &Rational(v.pointer()) }
}

fn (v Value) procedure_pointer() &Procedure {
	return unsafe { &Procedure(v.pointer()) }
}

fn (v Value) string_pointer() &StringData {
	return unsafe { &StringData(v.pointer()) }
}

fn (v Value) text() string {
	return if v.tag == .string { v.string_pointer().value } else { v.symbol_pointer().value }
}
