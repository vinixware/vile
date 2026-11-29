module scheme

import arena
import reader

fn partial_template() Value {
	mut globals := {
		'g': 7
	}
	code := &Code{ doc: reader.read_all('k') or { panic(err) }, known_globals: &globals }
	function := &Function{ code: code }
	mut scope := &Scope{ function: function }
	scope.declare('x')
	scope.declare('not-in-input')
	mut builder := Builder{ code: code, function: function, scope: scope }
	context := builder.capture_syntax_lookup_context() or { panic(err) }
	mut tree, roots := builder.freeze_syntax_input(code.doc.forms) or { panic(err) }
	tree.identifiers[0] = SyntaxIdentifier{ ...tree.identifiers[0], wrap: fresh_syntax_mark(unsafe { nil }) }
	return wrapped_syntax(&SyntaxObjectData{ tree: tree, owner: &Owner{}, context: context }, int(roots[0])) or { panic(err) }
}

fn partial_wrapped(source string) Value {
	code := &Code{ doc: reader.read_all(source) or { panic(err) } }
	mut builder := Builder{ code: code, function: &Function{ code: code } }
	tree, roots := builder.freeze_syntax_input(code.doc.forms) or { panic(err) }
	return wrapped_syntax(&SyntaxObjectData{ tree: tree }, int(roots[0])) or { panic(err) }
}

fn test_datum_to_syntax_manufactures_names_absent_from_template_input() {
	template := partial_template()
	for name in ['x', 'not-in-input', 'g', 'missing'] {
		value := datum_to_syntax(template, text_value(.symbol, name)) or { panic(err) }
		assert syntax_identifier(value)
		info := syntax_identifier_info(value) or { panic(err) }
		assert info.raw_name == name
		object := syntax_object_ref(template) or { panic(err) }
		assert same_syntax_binding(info.binding, object.data.context.binding(name))
		assert same_syntax_marks(info.wrap, syntax_identifier_info(template) or { panic(err) }.wrap)
		assert (syntax_object_ref(value) or { panic(err) }).data.owner == object.data.owner
		assert syntax_to_datum(value) or { panic(err) }.symbol_name() or { panic(err) } == name
	}
}

fn test_datum_to_syntax_leaves_existing_fragments_and_atomic_values_unchanged() {
	template := partial_template()
	fragment := partial_wrapped('#1=(x . #1#)')
	for value in [fragment, integer(42), boolean(false), nil_value(), string_value('text')] {
		assert eqv(datum_to_syntax(template, value) or { panic(err) }, value)
	}
	if _ := datum_to_syntax(integer(1), integer(2)) {
		assert false
	} else {
		assert err is EvalError
	}
	if _ := datum_to_syntax(partial_wrapped('(x)'), integer(2)) {
		assert false
	} else {
		assert err.msg().contains('identifier')
	}
}

fn test_datum_to_syntax_builds_partial_lists_and_vectors_without_copying_wrapped_fragments() {
	template := partial_template()
	fragment := partial_wrapped('(kept z)')
	x := text_value(.symbol, 'x')
	input := list([x, fragment, vector([x, fragment])])
	output := datum_to_syntax(template, input) or { panic(err) }
	assert output.tag == .pair && !eqv(input, output)
	assert input.pair_pointer().car.tag == .symbol
	first := output.pair_pointer().car
	assert syntax_identifier(first)
	assert eqv(output.pair_pointer().cdr.pair_pointer().car, fragment)
	items := output.pair_pointer().cdr.pair_pointer().cdr.pair_pointer().car.vector_pointer().items
	assert eqv(items[0], first) && eqv(items[1], fragment)
	assert write(syntax_to_datum(output) or { panic(err) }) or { panic(err) } == '(x (kept z) #(x (kept z)))'
}

fn test_partial_conversion_preserves_raw_cycles_and_shared_pair_vector_structure() {
	template := partial_template()
	input := cons(text_value(.symbol, 'x'), nil_value())
	mut pair := input.pair_pointer()
	pair.cdr = input
	output := datum_to_syntax(template, input) or { panic(err) }
	assert !eqv(input, output) && eqv(output, output.pair_pointer().cdr)
	assert syntax_identifier(output.pair_pointer().car)
	plain := syntax_to_datum(output) or { panic(err) }
	assert eqv(plain, plain.pair_pointer().cdr)
	assert plain.pair_pointer().car.symbol_name() or { panic(err) } == 'x'
	shared := vector([input, input])
	converted := datum_to_syntax(template, shared) or { panic(err) }
	assert eqv(converted.vector_pointer().items[0], converted.vector_pointer().items[1])
}

fn test_syntax_to_datum_mixed_wrapped_subforms_preserves_cross_fragment_backreferences() {
	parent := partial_wrapped('#1=#(#2=(7 . #1#) #2#)')
	child := syntax_vector_ref(parent, 0) or { panic(err) }
	input := list([parent, child, parent])
	output := syntax_to_datum(input) or { panic(err) }
	vector := output.pair_pointer().car
	pair := output.pair_pointer().cdr.pair_pointer().car
	assert eqv(vector, output.pair_pointer().cdr.pair_pointer().cdr.pair_pointer().car)
	assert eqv(pair, vector.vector_pointer().items[0]) && eqv(pair, vector.vector_pointer().items[1])
	assert eqv(vector, pair.pair_pointer().cdr)
	gc_collect()
	assert pair.pair_pointer().car.as_integer() or { panic(err) } == 7
}

fn test_datum_to_syntax_symbol_pool_is_frozen_after_publication_and_preserves_external_names() {
	template := partial_template()
	for name in ['', '\x00source/name', '\x001.2/x', 'MiXeD/a', 'λ😀'] {
		input := list([text_value(.symbol, name), text_value(.symbol, name)])
		output := datum_to_syntax(template, input) or { panic(err) }
		first := output.pair_pointer().car
		second := output.pair_pointer().cdr.pair_pointer().car
		assert eqv(first, second)
		info := syntax_identifier_info(first) or { panic(err) }
		assert info.raw_name == name
		assert info.name == external_identifier_key(name)
		before := voidptr(info)
		datum_to_syntax(template, text_value(.symbol, 'another')) or { panic(err) }
		gc_collect()
		assert voidptr(syntax_identifier_info(first) or { panic(err) }) == before
		assert syntax_to_datum(first) or { panic(err) }.symbol_name() or { panic(err) } == name
	}
}

fn test_datum_to_syntax_owns_new_identifier_spellings_after_source_scratch_release() {
	mut published := arena.new()
	published.push()
	template := partial_template()
	mut scratch := arena.new()
	scratch.push()
	name := ('owned-' + 'x'.repeat(4096)).clone()
	input := text_value(.symbol, name)
	assert scratch.owns(name.str)
	scratch.pop()
	output := datum_to_syntax(template, input) or { panic(err) }
	info := syntax_identifier_info(output) or { panic(err) }
	assert published.owns(info.raw_name.str)
	assert info.raw_name.len == 4102
	scratch.free()
	gc_collect()
	assert info.raw_name.starts_with('owned-') && info.raw_name[4101] == `x`
	assert syntax_to_datum(output) or { panic(err) }.symbol_name() or { panic(err) } == info.raw_name
	published.pop()
	published.free()
}

fn test_partial_conversion_traverses_deep_runtime_vectors_iteratively() {
	template := partial_template()
	mut input := text_value(.symbol, 'x')
	for _ in 0 .. 5000 { input = vector([input]) }
	mut output := syntax_to_datum(datum_to_syntax(template, input) or { panic(err) }) or { panic(err) }
	mut depth := 0
	for output.tag == .vector {
		output = output.vector_pointer().items[0]
		depth++
	}
	assert depth == 5000 && output.symbol_name() or { panic(err) } == 'x'
}

fn test_datum_to_syntax_failures_restore_outer_arena_and_expose_no_partial_pool() {
	mut published := arena.new()
	published.push()
	for _ in 0 .. 5 {
		if _ := datum_to_syntax(partial_wrapped('k'), list([integer(1), text_value(.symbol, 'x')])) {
			assert false
		} else {
			assert err.msg().contains('syntax context')
		}
		assert published.is_current()
	}
	valid := datum_to_syntax(partial_template(), text_value(.symbol, 'x')) or { panic(err) }
	assert syntax_identifier(valid)
	published.pop()
	published.free()
}

fn partial_retained_storage(template Value, input Value) int {
	mut region := arena.new()
	region.push()
	value := datum_to_syntax(template, input) or { panic(err) }
	assert region.owns(value.pointer())
	bytes := region.used()
	region.pop()
	region.free()
	return bytes
}

fn test_partial_conversion_retains_one_identifier_pool_and_only_output_pair_storage_scales() {
	template := partial_template()
	x := text_value(.symbol, 'x')
	mut small := nil_value()
	mut large := nil_value()
	for _ in 0 .. 8 { small = cons(x, small) }
	for _ in 0 .. 4096 { large = cons(x, large) }
	assert partial_retained_storage(template, large) - partial_retained_storage(template, small) == (4096 - 8) * int(sizeof(Pair))
}

fn test_datum_to_syntax_encoded_identifier_spelling_is_owned_without_a_redundant_full_copy() {
	template := partial_template()
	ordinary := text_value(.symbol, 'x'.repeat(5000))
	encoded := text_value(.symbol, '\x00' + 'x'.repeat(4999))
	ordinary_bytes := partial_retained_storage(template, ordinary)
	encoded_bytes := partial_retained_storage(template, encoded)
	// Both inputs have the same byte length; encoding adds just the source-key
	// prefix and allocator alignment, rather than a second whole spelling.
	assert encoded_bytes >= ordinary_bytes && encoded_bytes - ordinary_bytes <= 32
}

fn test_datum_to_syntax_atomic_and_existing_wrapped_inputs_allocate_nothing() {
	template := partial_template()
	fragment := partial_wrapped('(x y)')
	mut region := arena.new()
	region.push()
	defer {
		region.pop()
		region.free()
	}
	region.pop()
	inputs := [integer(42), nil_value(), boolean(false), fragment]
	region.push()
	before := region.used()
	for _ in 0 .. 1001 {
		for input in inputs {
			datum_to_syntax(template, input) or { panic(err) }
		}
	}
	assert region.used() == before
}

fn syntax_constructor_retained(input Value, template Value, mode int) int {
	mut region := arena.new(chunk_size: 1024 * 1024)
	region.push()
	result := match mode {
		0 { datum_to_syntax(template, input) or { panic(err) } }
		1 { syntax_to_datum(input) or { panic(err) } }
		2 { vector(input.vector_pointer().items) }
		else { list(input.vector_pointer().items) }
	}
	assert region.owns(result.pointer())
	used := region.used()
	region.pop()
	region.free()
	return used
}

fn test_partial_conversion_retained_storage_equals_direct_container_construction() {
	template := partial_template()
	items := []Value{len: 4096, init: integer(1)}
	input := vector(items)
	direct_vector := syntax_constructor_retained(input, template, 2)
	assert syntax_constructor_retained(input, template, 0) == direct_vector
	assert syntax_constructor_retained(input, template, 1) == direct_vector
	pairs := list(items)
	direct_list := syntax_constructor_retained(input, template, 3)
	assert syntax_constructor_retained(pairs, template, 0) == direct_list
	assert syntax_constructor_retained(pairs, template, 1) == direct_list
	wrapped := partial_wrapped('#(' + '1 '.repeat(4096) + ')')
	assert syntax_constructor_retained(wrapped, template, 1) == direct_vector
}
