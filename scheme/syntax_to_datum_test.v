module scheme

import arena
import reader

fn conversion_fixture(source string) Value {
	code := &Code{ doc: reader.read_all(source) or { panic(err) } }
	mut builder := Builder{ code: code, function: &Function{ code: code } }
	tree, roots := builder.freeze_syntax_input(code.doc.forms) or { panic(err) }
	return wrapped_syntax(&SyntaxObjectData{ tree: tree }, int(roots[0])) or { panic(err) }
}

fn test_syntax_to_datum_converts_atoms_lists_vectors_and_dotted_tails() {
	for source, expected in {
		'()':                '()'
		'42':                '42'
		'#t':                '#t'
		'x':                 'x'
		'"λ😀"':             '"λ😀"'
		'#\\space':          '#\\space'
		'#vu8(0 127 255)':   '#u8(0 127 255)'
		'(x 1 . z)':         '(x 1 . z)'
		'#(x (1 2) #u8(3))': '#(x (1 2) #u8(3))'
	} {
		value := syntax_to_datum(conversion_fixture(source)) or { panic(err) }
		assert write(value) or { panic(err) } == expected
	}
	assert syntax_to_datum(integer(1)) or { panic(err) }.as_integer() or { panic(err) } == 1
	if _ := syntax_to_datum(text_value(.symbol, 'unwrapped')) {
		assert false
	} else {
		assert err.msg().contains('syntax identifier')
	}
}

fn test_syntax_to_datum_strips_private_introduction_names_and_marks() {
	mut code := &Code{ doc: reader.read_all('') or { panic(err) } }
	key := code.identifier_alias(IdentifierAlias{ binding: SyntaxBinding{ kind: .global, name: 'x', unbound: true }, wrap: fresh_syntax_mark(unsafe { nil }) }) or { panic(err) }
	node := code.syntax_symbol(key, 'x', reader.no_node) or { panic(err) }
	mut builder := Builder{ code: code, function: &Function{ code: code } }
	tree, roots := builder.freeze_syntax_input([node]) or { panic(err) }
	assert tree.identifiers[0].name != 'x' && !isnil(tree.identifiers[0].wrap)
	value := syntax_to_datum(wrapped_syntax(&SyntaxObjectData{ tree: tree }, int(roots[0])) or { panic(err) }) or { panic(err) }
	assert value.kind() == .symbol && value.symbol_name() or { panic(err) } == 'x'
}

fn test_syntax_to_datum_preserves_cycles_and_pair_vector_sharing() {
	pair := syntax_to_datum(conversion_fixture('#1=(7 . #1#)')) or { panic(err) }
	assert eqv(pair, pair.pair_pointer().cdr)
	assert pair.pair_pointer().car.as_integer() or { panic(err) } == 7
	vector := syntax_to_datum(conversion_fixture('#1=#(1 #1#)')) or { panic(err) }
	assert eqv(vector, vector.vector_pointer().items[1])
	shared := syntax_to_datum(conversion_fixture('#(#1=(x y) #1#)')) or { panic(err) }
	assert eqv(shared.vector_pointer().items[0], shared.vector_pointer().items[1])
	mutual := syntax_to_datum(conversion_fixture('#1=(#2=#(#1# #2#) . #2#)')) or { panic(err) }
	inner := mutual.pair_pointer().car
	assert eqv(inner, mutual.pair_pointer().cdr)
	assert eqv(mutual, inner.vector_pointer().items[0])
	assert eqv(inner, inner.vector_pointer().items[1])
	gc_collect()
	assert write(mutual) or { panic(err) }.contains('#0=')
}

fn test_syntax_to_datum_builds_fresh_mutable_structure_and_preserves_source_atom_immutability() {
	input := conversion_fixture('(1 "abc" #u8(1 2) #(3))')
	first := syntax_to_datum(input) or { panic(err) }
	second := syntax_to_datum(input) or { panic(err) }
	assert !eqv(first, second) && equal(first, second)
	assert !first.read_only
	mut pair := first.pair_pointer()
	pair.car = integer(99)
	assert write(second) or { panic(err) } == '(1 "abc" #u8(1 2) #(3))'
	text := second.pair_pointer().cdr.pair_pointer().car
	bytes := second.pair_pointer().cdr.pair_pointer().cdr.pair_pointer().car
	assert text.read_only && bytes.read_only
	assert write(syntax_to_datum(input) or { panic(err) }) or { panic(err) } == '(1 "abc" #u8(1 2) #(3))'
}

fn test_syntax_to_datum_long_flat_spines_do_not_use_native_recursion() {
	input := conversion_fixture('(' + '1 '.repeat(20000) + ')')
	mut value := syntax_to_datum(input) or { panic(err) }
	mut count := 0
	for value.tag == .pair {
		assert value.pair_pointer().car.as_integer() or { panic(err) } == 1
		count++
		value = value.pair_pointer().cdr
	}
	assert count == 20000 && value.tag == .nil
}

fn test_syntax_to_datum_atomic_reads_allocate_no_work_or_memo_storage() {
	inputs := ['42', '#t', '()', '"abc"', '#u8(1 2)'].map(conversion_fixture(it))
	mut region := arena.new()
	region.push()
	defer {
		region.pop()
		region.free()
	}
	before := region.used()
	for _ in 0 .. 1001 {
		for input in inputs { syntax_to_datum(input) or { panic(err) } }
	}
	assert region.used() == before
}

fn test_syntax_to_datum_only_materializes_the_requested_subform() {
	input := conversion_fixture('(42 (' + '1 '.repeat(20000) + '))')
	child := syntax_car(input) or { panic(err) }
	mut region := arena.new()
	region.push()
	defer {
		region.pop()
		region.free()
	}
	before := region.used()
	assert syntax_to_datum(child) or { panic(err) }.as_integer() or { panic(err) } == 42
	assert region.used() == before
}

fn conversion_pair_storage(input Value) int {
	mut region := arena.new()
	region.push()
	value := syntax_to_datum(input) or { panic(err) }
	assert region.owns(value.pointer())
	used := region.used()
	region.pop()
	region.free()
	return used
}

fn test_syntax_to_datum_releases_transient_memo_storage_and_only_retains_result_pairs() {
	small := conversion_fixture('(' + '1 '.repeat(8) + ')')
	large := conversion_fixture('(' + '1 '.repeat(4096) + ')')
	small_bytes := conversion_pair_storage(small)
	large_bytes := conversion_pair_storage(large)
	assert large_bytes - small_bytes == (4096 - 8) * int(sizeof(Pair))
}

fn test_syntax_to_datum_reuses_one_symbol_wrapper_for_repeated_identifier_nodes() {
	input := conversion_fixture('(x x x)')
	result := syntax_to_datum(input) or { panic(err) }
	first := result.pair_pointer().car
	second := result.pair_pointer().cdr.pair_pointer().car
	assert first.tag == .symbol && first.symbol_name() or { panic(err) } == 'x'
	assert voidptr(first.pointer()) == voidptr(second.pointer())
	small := conversion_fixture('(' + 'x '.repeat(8) + ')')
	large := conversion_fixture('(' + 'x '.repeat(4096) + ')')
	assert conversion_pair_storage(large) - conversion_pair_storage(small) == (4096 - 8) * int(sizeof(Pair))
}
