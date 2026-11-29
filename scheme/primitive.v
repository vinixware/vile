module scheme

import math

enum Primitive {
	add
	subtract
	multiply
	divide
	num_eq
	less
	greater
	less_equal
	greater_equal
	not
	cons
	car
	cdr
	list
	append
	length
	nullp
	pairp
	listp
	booleanp
	numberp
	integerp
	rationalp
	realp
	exactp
	stringp
	symbolp
	characterp
	vectorp
	procedurep
	promisep
	eq
	eqv
	equal
	vector
	make_vector
	vector_length
	vector_ref
	string_length
	string_append
	symbol_to_string
	// The number library is kept out of the common arithmetic dispatcher.
	complexp
	inexactp
	zero
	positive
	negative
	odd
	even
	abs
	maximum
	minimum
	quotient
	remainder
	modulo
	gcd
	lcm
	numerator
	denominator
	floor
	ceiling
	truncate
	round
	rationalize
	exp
	log
	sin
	cos
	tan
	asin
	acos
	atan
	sqrt
	expt
	exact_to_inexact
	inexact_to_exact
	number_to_string
	string_to_number

	floor_quotient
	floor_divide
	truncate_divide
	exact_integerp
	exact_integer_root
	square
	finite
	infinite
	nan

	// Data/library primitives form a contiguous range routed through data_call.
	set_car
	set_cdr
	list_tail
	list_ref
	reverse
	memq
	memv
	member
	assq
	assv
	assoc
	string_chars
	make_string
	string_ref
	string_set
	substring
	string_copy
	string_fill
	string_to_list
	list_to_string
	string_to_symbol
	vector_set
	vector_fill
	vector_to_list
	list_to_vector
	char_alphabetic
	char_numeric
	char_whitespace
	char_upper
	char_lower
	char_to_integer
	integer_to_char
	char_upcase
	char_downcase
	string_eq
	string_less
	string_greater
	string_le
	string_ge
	string_ci_eq
	string_ci_less
	string_ci_greater
	string_ci_le
	string_ci_ge
	char_eq
	char_less
	char_greater
	char_le
	char_ge
	char_ci_eq
	char_ci_less
	char_ci_greater
	char_ci_le
	char_ci_ge
	cxr
	make_list
	list_copy
	list_set
	vector_copy
	vector_copy_into
	vector_append
	string_copy_into
	vector_to_string
	string_to_vector
	boolean_eq
	symbol_eq
	bytevectorp
	make_bytevector
	bytevector
	bytevector_length
	bytevector_ref
	bytevector_set
	bytevector_copy
	bytevector_copy_into
	bytevector_append
	utf8_to_string
	string_to_utf8
	make_rectangular
	make_polar
	real_part
	imag_part
	complex_magnitude
	complex_angle
}

const core_primitive_descriptors = [
	PrimitiveDescriptor{'+', Primitive.add}
	PrimitiveDescriptor{'-', .subtract}
	PrimitiveDescriptor{'*', .multiply}
	PrimitiveDescriptor{'/', .divide}
	PrimitiveDescriptor{'=', .num_eq}
	PrimitiveDescriptor{'<', .less}
	PrimitiveDescriptor{'>', .greater}
	PrimitiveDescriptor{'<=', .less_equal}
	PrimitiveDescriptor{'>=', .greater_equal}
	PrimitiveDescriptor{'not', .not}
	PrimitiveDescriptor{'cons', .cons}
	PrimitiveDescriptor{'car', .car}
	PrimitiveDescriptor{'cdr', .cdr}
	PrimitiveDescriptor{'list', .list}
	PrimitiveDescriptor{'append', .append}
	PrimitiveDescriptor{'length', .length}
	PrimitiveDescriptor{'null?', .nullp}
	PrimitiveDescriptor{'pair?', .pairp}
	PrimitiveDescriptor{'list?', .listp}
	PrimitiveDescriptor{'boolean?', .booleanp}
	PrimitiveDescriptor{'number?', .numberp}
	PrimitiveDescriptor{'integer?', .integerp}
	PrimitiveDescriptor{'rational?', .rationalp}
	PrimitiveDescriptor{'real?', .realp}
	PrimitiveDescriptor{'exact?', .exactp}
	PrimitiveDescriptor{'string?', .stringp}
	PrimitiveDescriptor{'symbol?', .symbolp}
	PrimitiveDescriptor{'char?', .characterp}
	PrimitiveDescriptor{'vector?', .vectorp}
	PrimitiveDescriptor{'procedure?', .procedurep}
	PrimitiveDescriptor{'eq?', .eq}
	PrimitiveDescriptor{'eqv?', .eqv}
	PrimitiveDescriptor{'equal?', .equal}
	PrimitiveDescriptor{'vector', .vector}
	PrimitiveDescriptor{'make-vector', .make_vector}
	PrimitiveDescriptor{'vector-length', .vector_length}
	PrimitiveDescriptor{'vector-ref', .vector_ref}
	PrimitiveDescriptor{'string-length', .string_length}
	PrimitiveDescriptor{'string-append', .string_append}
	PrimitiveDescriptor{'symbol->string', .symbol_to_string},
]!

fn (mut vm VM) install_primitives() {
	for index in 0 .. core_primitive_descriptors.len {
		entry := &core_primitive_descriptors[index]
		vm.bind_global(entry.name, procedure_value(&Procedure{
			mode:      .primitive
			name:      entry.name
			owner:     vm.owner
			primitive: entry.primitive
		}))
	}
	vm.bind_global('apply', procedure_value(&Procedure{ mode: .apply, name: 'apply', owner: vm.owner }))
	vm.install_data_primitives()
	vm.install_number_primitives()
	vm.install_bytevector_primitives()
}

// check_arity is also useful in native callbacks. A negative maximum means
// variadic; all failures are ordinary V errors that eval can locate at a call.
pub fn check_arity(name string, count int, minimum int, maximum int) ! {
	if count < minimum || (maximum >= 0 && count > maximum) {
		expected := if minimum == maximum {
			'${minimum}'
		} else if maximum < 0 {
			'at least ${minimum}'
		} else {
			'${minimum}..${maximum}'
		}
		return failure('${name}: expected ${expected} arguments, got ${count}')
	}
}

fn primitive_call(p Primitive, args []Value, name string) !Value {
	if int(p) >= int(Primitive.make_rectangular) { return number_call(p, args, name) }
	if int(p) >= int(Primitive.set_car) { return data_call(p, args, name) }
	if int(p) >= int(Primitive.complexp) { return number_call(p, args, name) }
	minimum, maximum := match p {
		.add, .multiply, .list, .append, .vector, .string_append { 0, -1 }
		.subtract, .divide { 1, -1 }
		.num_eq, .less, .greater, .less_equal, .greater_equal { 2, -1 }
		.cons, .eq, .eqv, .equal, .vector_ref { 2, 2 }
		.make_vector { 1, 2 }
		else { 1, 1 }
	}
	check_arity(name, args.len, minimum, maximum)!
	match p {
		.add, .subtract, .multiply, .divide {
			if p == .add && args.len > 0 && args[0].tag == .string {
				return append_strings(args)
			}
			mut value := if p == .multiply { integer(1) } else { integer(0) }
			mut start := 0
			if p in [.subtract, .divide] {
				value = args[0]
				start = 1
			}
			// Validate even the unary case; (- "x") is a type error.
			mut all_small := true
			for arg in args {
				all_small = all_small && arg.tag == .integer
				if !is_number(arg) { return failure('expected a number, got ${arg.tag}') }
			}
			if all_small && args.len > 2 && p in [.add, .subtract, .multiply] {
				return integer_small_fold(p, args)
			}
			if args.len == 1 && p == .subtract { return numeric_negate(value) }
			if args.len == 1 && p == .divide { return numeric_divide(integer(1), value) }
			for i in start .. args.len {
				value = match p {
					.add {
						numeric_add(value, args[i])!
					}
					.subtract {
						numeric_subtract(value, args[i])!
					}
					.multiply {
						numeric_multiply(value, args[i])!
					}
					else { numeric_divide(value, args[i])! }
				}
			}
			return value
		}
		.num_eq, .less, .greater, .less_equal, .greater_equal {
			for arg in args {
				if !is_number(arg) { return failure('expected a number, got ${arg.tag}') }
				if p != .num_eq && is_nonreal(arg) {
					return failure('ordering requires real numbers')
				}
			}
			mut result := true
			for i in 1 .. args.len {
				if p == .num_eq && (is_nonreal(args[i - 1]) || is_nonreal(args[i])) {
					result = numeric_equal(args[i - 1], args[i]) && result
					continue
				}
				order := numeric_compare(args[i - 1], args[i]) or {
					if number_is_nan(args[i - 1]) || number_is_nan(args[i]) {
						return boolean(false)
					}
					return err
				}
				result = result && match p {
					.num_eq { order == 0 }
					.less { order < 0 }
					.greater { order > 0 }
					.less_equal { order <= 0 }
					else { order >= 0 }
				}
			}
			return boolean(result)
		}
		.not { return boolean(!args[0].is_true()) }
		.cons { return cons(args[0], args[1]) }
		.car {
			a, _ := args[0].pair_parts()!
			return a
		}
		.cdr {
			_, d := args[0].pair_parts()!
			return d
		}
		.list { return list(args) }
		.append { return append_lists(args) }
		.length { return integer(i64(args[0].list_length()!)) }
		.nullp { return boolean(args[0].tag == .nil) }
		.pairp { return boolean(args[0].tag == .pair) }
		.listp {
			_ := args[0].list_length() or { return boolean(false) }
			return boolean(true)
		}
		.booleanp { return boolean(args[0].tag == .boolean) }
		.numberp { return boolean(is_number(args[0])) }
		.realp { return boolean(is_real_number(args[0])) }
		.rationalp {
			return boolean(is_real_number(args[0]) && (args[0].tag != .real
				|| (!math.is_nan(args[0].floating()) && !math.is_inf(args[0].floating(), 0))))
		}
		.integerp {
			v := args[0]
			return boolean(is_exact_integer(v) || (v.tag == .real && !math.is_inf(v.floating(), 0)
				&& !math.is_nan(v.floating()) && math.floor(v.floating()) == v.floating()))
		}
		.exactp {
			if !is_number(args[0]) { return failure('expected a number') }
			return boolean(!is_inexact_number(args[0]))
		}
		.stringp { return boolean(args[0].tag == .string) }
		.symbolp { return boolean(args[0].tag == .symbol) }
		.characterp { return boolean(args[0].tag == .character) }
		.vectorp { return boolean(args[0].tag == .vector) }
		.procedurep { return boolean(args[0].is_callable()) }
		.promisep { return boolean(args[0].tag == .promise) }
		.eq, .eqv { return boolean(eqv(args[0], args[1])) }
		.equal { return boolean(equal(args[0], args[1])) }
		.vector { return vector(args) }
		.make_vector {
			length := args[0].as_integer()!
			if length < 0 || length > max_int / int(sizeof(Value)) {
				return failure('invalid vector length')
			}
			fill := if args.len == 2 { args[1] } else { unspecified() }
			return payload_value(.vector, &Vector{ items: filled_storage(int(length), fill) })
		}
		.vector_length {
			if args[0].tag != .vector { return failure('expected a vector') }
			return integer(i64(args[0].vector_pointer().items.len))
		}
		.vector_ref {
			if args[0].tag != .vector { return failure('expected a vector') }
			index := args[1].as_integer()!
			items := args[0].vector_pointer().items
			if index < 0 || index >= items.len { return failure('vector index out of range') }
			return items[int(index)]
		}
		.string_length {
			if args[0].tag != .string { return failure('expected a string') }
			return integer(i64(args[0].string_pointer().length))
		}
		.string_append { return append_strings(args) }
		.symbol_to_string { return literal_value(text_value(.string, args[0].symbol_name()!)) }
		else { return data_call(p, args, name) }
	}
}

fn eqv(a Value, b Value) bool {
	if a.tag != b.tag { return false }
	return match a.tag {
		.unspecified, .nil { true }
		.boolean, .integer, .character, .codec, .transcoder { a.whole() == b.whole() }
		.real { a.floating() == b.floating() }
		.exact_complex, .inexact_complex { complex_eqv(a, b) }
		.rational {
			a.rational_pointer().numerator == b.rational_pointer().numerator
				&& a.rational_pointer().denominator == b.rational_pointer().denominator
		}
		.big_integer { a.big_integer_pointer().value == b.big_integer_pointer().value }
		.big_rational {
			a.big_rational_pointer().numerator == b.big_rational_pointer().numerator && a.big_rational_pointer().denominator == b.big_rational_pointer().denominator
		}
		.symbol, .keyword { a.text() == b.text() }
		.syntax { a.pointer() == b.pointer() && a.syntax_index == b.syntax_index }
		else { a.pointer() == b.pointer() }
	}
}

// Match V's rune iteration, including replacement characters for invalid host
// strings, without allocating a []rune. Scheme source itself is valid UTF-8.
fn unicode_length(text string) int {
	mut count := 0
	for _ in text.runes_iterator() { count++ }
	return count
}

// Two integer operands already establish type and arity for this contiguous
// group of primitives. Preserve checked overflow and exact division semantics.
fn binary_integer(p Primitive, a Value, b Value) !Value {
	return match p {
		.add { integer_add_value(a, b, false)! }
		.subtract { integer_add_value(a, b, true)! }
		.multiply { integer_multiply_value(a, b)! }
		.divide { numeric_divide(a, b)! }
		.num_eq { boolean(a.whole() == b.whole()) }
		.less { boolean(a.whole() < b.whole()) }
		.greater { boolean(a.whole() > b.whole()) }
		.less_equal { boolean(a.whole() <= b.whole()) }
		.greater_equal { boolean(a.whole() >= b.whole()) }
		else { return failure('invalid integer primitive') }
	}
}
