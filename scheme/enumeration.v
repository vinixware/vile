module scheme

// An immutable universe owns its index and canonical symbol container. Sets
// from a declaration execution share this metadata but retain a fresh type.
@[heap]
struct EnumerationUniverse {
	symbols []Value
	indices map[string]int
}

@[heap]
struct Enumeration {
	universe &EnumerationUniverse
mut:
	full Value
}

// The usual small universe needs one box and no array. Large sets own just the
// additional words; no mutable word view or symbol container escapes.
@[heap]
struct EnumerationSet {
	enumeration &Enumeration
	low         u64
	high        []u64
}

fn (value Value) enumeration_pointer() &EnumerationSet {
	return unsafe { &EnumerationSet(value.pointer()) }
}

fn checked_enumeration(value Value) !&EnumerationSet {
	if value.tag != .enumeration { return failure('expected an enumeration set') }
	return value.enumeration_pointer()
}

fn enumeration_words(universe &EnumerationUniverse) int {
	return if universe.symbols.len == 0 { 1 } else { (universe.symbols.len - 1) / 64 + 1 }
}

fn enumeration_mask(universe &EnumerationUniverse, word int) u64 {
	remaining := universe.symbols.len - word * 64
	return if remaining >= 64 {
		~u64(0)
	} else if remaining <= 0 {
		u64(0)
	} else {
		(u64(1) << remaining) - 1
	}
}

@[inline]
fn enumeration_word(set &EnumerationSet, word int) u64 {
	return if word == 0 { set.low } else { set.high[word - 1] }
}

@[inline]
fn enumeration_contains(set &EnumerationSet, index int) bool {
	return enumeration_word(set, index / 64) & (u64(1) << (index % 64)) != 0
}

fn new_enumeration(universe &EnumerationUniverse) Value {
	mut enumeration := &Enumeration{ universe: universe }
	mut high := []u64{len: enumeration_words(universe) - 1}
	for i in 0 .. high.len { high[i] = enumeration_mask(universe, i + 1) }
	value := payload_value(.enumeration, &EnumerationSet{ enumeration: enumeration, low: enumeration_mask(universe, 0), high: high })
	enumeration.full = value
	return value
}

fn enumeration_universe(symbols Value) !&EnumerationUniverse {
	count := symbols.list_length()!
	mut indices := map[string]int{}
	mut cursor := symbols
	for _ in 0 .. count {
		pair := cursor.pair_pointer()
		if pair.car.tag != .symbol { return failure('enumeration members must be symbols') }
		name := pair.car.text()
		if name !in indices {
			indices[name] = indices.len
		}
		cursor = pair.cdr
	}
	// Symbols are already immutable, independently owned Values. Reuse their
	// handles instead of cloning their names or retaining input list cells.
	// A second pass allocates the exact unique length even with duplicates;
	// ordinary map-key iteration would implicitly clone every escaping key.
	mut canonical := []Value{cap: indices.len}
	cursor = symbols
	for _ in 0 .. count {
		pair := cursor.pair_pointer()
		index := indices[pair.car.text()] or { return failure('invalid enumeration index') }
		if index == canonical.len { canonical << pair.car }
		cursor = pair.cdr
	}
	return &EnumerationUniverse{ symbols: canonical, indices: indices }
}

const enumeration_native_descriptors = [
	NativeDescriptor{'make-enumeration', enum_make}
	NativeDescriptor{'enum-set-universe', enum_universe}
	NativeDescriptor{'enum-set-indexer', enum_indexer}
	NativeDescriptor{'enum-set-constructor', enum_constructor}
	NativeDescriptor{'enum-set->list', enum_list}
	NativeDescriptor{'enum-set-member?', enum_member}
	NativeDescriptor{'enum-set-subset?', enum_subset}
	NativeDescriptor{'enum-set=?', enum_equal}
	NativeDescriptor{'enum-set-union', enum_union}
	NativeDescriptor{'enum-set-intersection', enum_intersection}
	NativeDescriptor{'enum-set-difference', enum_difference}
	NativeDescriptor{'enum-set-complement', enum_complement}
	NativeDescriptor{'enum-set-projection', enum_projection},
]!

fn (mut vm VM) install_enumeration_primitives() {
	for index in 0 .. enumeration_native_descriptors.len {
		entry := &enumeration_native_descriptors[index]
		vm.bind_global(entry.name, procedure_value(&Procedure{ owner: vm.owner, mode: .native, name: entry.name, native: entry.callback }))
	}
}

fn enum_make(mut _vm VM, args []Value) !Value {
	check_arity('make-enumeration', args.len, 1, 1)!
	return new_enumeration(enumeration_universe(args[0])!)
}

fn enum_universe(mut _vm VM, args []Value) !Value {
	check_arity('enum-set-universe', args.len, 1, 1)!
	return checked_enumeration(args[0])!.enumeration.full
}

fn enumeration_procedure(mut vm VM, args []Value, constructor bool) !Value {
	name := if constructor { 'enum-set-constructor' } else { 'enum-set-indexer' }
	check_arity(name, args.len, 1, 1)!
	set := checked_enumeration(args[0])!
	return procedure_value(&Procedure{
		owner: vm.owner
		name:  name
		mode:  if constructor {
			.enumeration_constructor
		} else {
			.enumeration_indexer
		}
		env:   &Environment{ slots: [set.enumeration.full] }
	})
}

fn enum_indexer(mut vm VM, args []Value) !Value {
	return enumeration_procedure(mut vm, args, false)
}

fn enum_constructor(mut vm VM, args []Value) !Value {
	return enumeration_procedure(mut vm, args, true)
}

fn enumeration_call(procedure &Procedure, args []Value) !Value {
	check_arity(procedure.name, args.len, 1, 1)!
	set := procedure.env.slots[0].enumeration_pointer()
	if procedure.mode == .enumeration_indexer {
		if args[0].tag != .symbol { return boolean(false) }
		index := set.enumeration.universe.indices[args[0].text()] or { return boolean(false) }
		return integer(index)
	}
	return enumeration_construct(set.enumeration, args[0])
}

fn enumeration_construct(enumeration &Enumeration, symbols Value) !Value {
	count := symbols.list_length()!
	mut low := u64(0)
	mut high := []u64{len: enumeration_words(enumeration.universe) - 1}
	mut cursor := symbols
	for _ in 0 .. count {
		pair := cursor.pair_pointer()
		if pair.car.tag != .symbol { return failure('enumeration members must be symbols') }
		index := enumeration.universe.indices[pair.car.text()] or { return failure('symbol is outside the enumeration universe') }
		bit := u64(1) << (index % 64)
		if index < 64 { low |= bit } else { high[index / 64 - 1] |= bit }
		cursor = pair.cdr
	}
	if enumeration_is_full(enumeration.universe, low, high) { return enumeration.full }
	return payload_value(.enumeration, &EnumerationSet{ enumeration: enumeration, low: low, high: high })
}

fn enumeration_is_full(universe &EnumerationUniverse, low u64, high []u64) bool {
	if low != enumeration_mask(universe, 0) { return false }
	for i, word in high { if word != enumeration_mask(universe, i + 1) { return false } }
	return true
}

fn enum_list(mut _vm VM, args []Value) !Value {
	check_arity('enum-set->list', args.len, 1, 1)!
	set := checked_enumeration(args[0])!
	mut result := nil_value()
	for i := set.enumeration.universe.symbols.len - 1; i >= 0; i-- {
		if enumeration_contains(set, i) {
			result = cons(set.enumeration.universe.symbols[i], result)
		}
	}
	return result
}

fn enum_member(mut _vm VM, args []Value) !Value {
	check_arity('enum-set-member?', args.len, 2, 2)!
	set := checked_enumeration(args[1])!
	if args[0].tag != .symbol { return failure('enumeration member must be a symbol') }
	index := set.enumeration.universe.indices[args[0].text()] or { return boolean(false) }
	return boolean(enumeration_contains(set, index))
}

fn enumeration_subset(a &EnumerationSet, b &EnumerationSet) bool {
	if voidptr(a.enumeration.universe) == voidptr(b.enumeration.universe) {
		if a.low & ~b.low != 0 { return false }
		for i, word in a.high { if word & ~b.high[i] != 0 { return false } }
		return true
	}
	// Universe inclusion is required even for an empty member set. Different
	// canonical orders are translated by the second universe's existing index.
	for i, symbol in a.enumeration.universe.symbols {
		index := b.enumeration.universe.indices[symbol.text()] or { return false }
		if enumeration_contains(a, i) && !enumeration_contains(b, index) { return false }
	}
	return true
}

fn enum_subset(mut _vm VM, args []Value) !Value {
	check_arity('enum-set-subset?', args.len, 2, 2)!
	return boolean(enumeration_subset(checked_enumeration(args[0])!, checked_enumeration(args[1])!))
}

fn enum_equal(mut _vm VM, args []Value) !Value {
	check_arity('enum-set=?', args.len, 2, 2)!
	a := checked_enumeration(args[0])!
	b := checked_enumeration(args[1])!
	return boolean(enumeration_subset(a, b) && enumeration_subset(b, a))
}

enum EnumerationOperation {
	union
	intersection
	difference
	complement
}

@[inline]
fn enumeration_operation(a u64, b u64, mask u64, operation EnumerationOperation) u64 {
	return match operation {
		.union { a | b }
		.intersection { a & b }
		.difference { a & ~b }
		.complement { ~a & mask }
	}
}

fn enumeration_combine(left Value, right Value, operation EnumerationOperation) !Value {
	a := checked_enumeration(left)!
	b := checked_enumeration(right)!
	if voidptr(a.enumeration) != voidptr(b.enumeration) {
		return failure('enumeration sets must have the same enumeration type')
	}
	universe := a.enumeration.universe
	mut same_a := true
	mut same_b := true
	mut full := true
	for i in 0 .. enumeration_words(universe) {
		mask := enumeration_mask(universe, i)
		word := enumeration_operation(enumeration_word(a, i), enumeration_word(b, i), mask, operation)
		same_a = same_a && word == enumeration_word(a, i)
		same_b = same_b && word == enumeration_word(b, i)
		full = full && word == mask
	}
	// Immutable inputs/universes can be reused. Predicates, no-op set operations,
	// and universe lookup need no result allocation or copy of a word array.
	if same_a { return left }
	if same_b { return right }
	if full { return a.enumeration.full }
	mut high := []u64{len: a.high.len}
	for i in 0 .. high.len {
		high[i] = enumeration_operation(a.high[i], b.high[i], enumeration_mask(universe, i + 1), operation)
	}
	low := enumeration_operation(a.low, b.low, enumeration_mask(universe, 0), operation)
	return payload_value(.enumeration, &EnumerationSet{ enumeration: a.enumeration, low: low, high: high })
}

fn enum_union(mut _vm VM, args []Value) !Value {
	check_arity('enum-set-union', args.len, 2, 2)!
	return enumeration_combine(args[0], args[1], .union)
}

fn enum_intersection(mut _vm VM, args []Value) !Value {
	check_arity('enum-set-intersection', args.len, 2, 2)!
	return enumeration_combine(args[0], args[1], .intersection)
}

fn enum_difference(mut _vm VM, args []Value) !Value {
	check_arity('enum-set-difference', args.len, 2, 2)!
	return enumeration_combine(args[0], args[1], .difference)
}

fn enum_complement(mut _vm VM, args []Value) !Value {
	check_arity('enum-set-complement', args.len, 1, 1)!
	return enumeration_combine(args[0], args[0], .complement)
}

fn enum_projection(mut _vm VM, args []Value) !Value {
	check_arity('enum-set-projection', args.len, 2, 2)!
	a := checked_enumeration(args[0])!
	b := checked_enumeration(args[1])!
	if voidptr(a.enumeration) == voidptr(b.enumeration) { return args[0] }
	mut low := u64(0)
	mut high := []u64{len: b.high.len}
	for i, symbol in a.enumeration.universe.symbols {
		if !enumeration_contains(a, i) { continue }
		if index := b.enumeration.universe.indices[symbol.text()] {
			bit := u64(1) << (index % 64)
			if index < 64 { low |= bit } else { high[index / 64 - 1] |= bit }
		}
	}
	if enumeration_is_full(b.enumeration.universe, low, high) { return b.enumeration.full }
	return payload_value(.enumeration, &EnumerationSet{ enumeration: b.enumeration, low: low, high: high })
}
