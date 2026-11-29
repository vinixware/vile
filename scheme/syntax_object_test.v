module scheme

import arena
import reader

fn frozen_object(source string) Value {
	mut code := &Code{ doc: reader.read_all(source) or { panic(err.msg()) } }
	function := &Function{ code: code }
	mut builder := Builder{ code: code, function: function }
	tree, roots := builder.freeze_syntax(code.doc.forms) or { panic(err.msg()) }
	return wrapped_syntax(&SyntaxObjectData{ tree: tree }, int(roots[0])) or { panic(err.msg()) }
}

fn identifier_object(name string, spelling string, binding SyntaxBinding, owner &Owner) Value {
	tree := &SyntaxTree{
		nodes:       [SyntaxTreeNode{ kind: .symbol, car: 0 }]
		identifiers: [SyntaxIdentifier{ name: name, raw_name: spelling, binding: binding }]
	}
	return wrapped_syntax(&SyntaxObjectData{ tree: tree, owner: owner }, 0) or { panic(err.msg()) }
}

fn test_wrapped_syntax_is_distinct_from_raw_symbols_and_scalar_datums() {
	x := frozen_object('x')
	assert syntax_identifier(x)
	assert !syntax_identifier(symbol('x') or { panic(err.msg()) })
	assert !syntax_identifier(integer(42))
	assert !syntax_identifier(frozen_object('42'))
	assert !syntax_identifier(frozen_object('(x)'))
	assert write(x) or { panic(err.msg()) } == '#<syntax>'
}

fn test_wrapped_syntax_subforms_have_stable_distinct_identity_without_wrapper_boxes() {
	value := frozen_object('(x y)')
	x := syntax_car(value) or { panic(err.msg()) }
	tail := syntax_cdr(value) or { panic(err.msg()) }
	y := syntax_car(tail) or { panic(err.msg()) }
	assert eqv(x, syntax_car(value) or { panic(err.msg()) })
	assert !eqv(x, y)
	assert syntax_identifier_info(x) or { panic(err.msg()) }.raw_name == 'x'
	assert syntax_identifier_info(y) or { panic(err.msg()) }.raw_name == 'y'
	assert identity_key_hash(x) == identity_key_hash(syntax_car(value) or { panic(err.msg()) })
	mut vm := new()
	table := vm.eval('(make-eq-hashtable)') or { panic(err.msg()) }
	set := vm.lookup('hashtable-set!') or { panic(err.msg()) }
	get := vm.lookup('hashtable-ref') or { panic(err.msg()) }
	vm.call(set, [table, x, integer(20)]) or { panic(err.msg()) }
	vm.call(set, [table, y, integer(22)]) or { panic(err.msg()) }
	assert vm.call(get, [table, x, integer(0)]) or { panic(err.msg()) }.as_integer() or { panic(err.msg()) } == 20
	assert vm.call(get, [table, y, integer(0)]) or { panic(err.msg()) }.as_integer() or { panic(err.msg()) } == 22
}

fn test_wrapped_syntax_vector_subforms_and_range_errors() {
	value := frozen_object('#(x (y) 42)')
	assert syntax_identifier(syntax_vector_ref(value, 0) or { panic(err.msg()) })
	assert syntax_identifier(syntax_car(syntax_vector_ref(value, 1) or { panic(err.msg()) }) or { panic(err.msg()) })
	for index in [-1, 3, 2147483648] {
		if _ := syntax_vector_ref(value, index) {
			assert false
		} else {
			assert err.msg().contains('out of range')
		}
	}
	object := syntax_object_ref(value) or { panic(err.msg()) }
	for index in [-1, object.data.tree.nodes.len, 2147483648] {
		if _ := wrapped_syntax(object.data, index) {
			assert false
		} else {
			assert err.msg().contains('invalid syntax node')
		}
	}
}

fn test_identifier_equivalence_distinguishes_marks_from_lexical_locations() {
	mut code := &Code{ doc: reader.read_all('0') or { panic(err.msg()) } }
	f := &Function{ code: code }
	g := &Function{ code: code }
	a := identifier_object('x', 'x', SyntaxBinding{ kind: .lexical, name: 'x', function: f, slot: 0 }, unsafe { nil })
	b := identifier_object('x', 'x', SyntaxBinding{ kind: .lexical, name: 'x', function: g, slot: 0 }, unsafe { nil })
	c := identifier_object('alias', 'other', SyntaxBinding{ kind: .lexical, name: 'x', function: f, slot: 0 }, unsafe { nil })
	assert bound_syntax_identifier_equal(a, b) or { panic(err.msg()) }
	assert !(free_syntax_identifier_equal(a, b) or { panic(err.msg()) })
	assert free_syntax_identifier_equal(a, c) or { panic(err.msg()) }
	assert !(bound_syntax_identifier_equal(a, c) or { panic(err.msg()) })
	marked := marked_identifier_object('\x001.2/x', 'x', SyntaxBinding{ kind: .lexical, name: 'x', function: f, slot: 0 }, fresh_syntax_mark(unsafe { nil }))
	other_mark := marked_identifier_object('\x001.3/x', 'x', SyntaxBinding{ kind: .lexical, name: 'x', function: f, slot: 0 }, fresh_syntax_mark(unsafe { nil }))
	assert !(bound_syntax_identifier_equal(a, marked) or { panic(err.msg()) })
	assert !(bound_syntax_identifier_equal(marked, other_mark) or { panic(err.msg()) })
	assert free_syntax_identifier_equal(a, marked) or { panic(err.msg()) }
}

fn test_identifier_equivalence_preserves_global_import_locations_and_vm_owners() {
	a_owner := &Owner{ token: 1 }
	b_owner := &Owner{ token: 1 }
	a := identifier_object('original', 'original', SyntaxBinding{ kind: .global, name: 'original', global_slot: 42 }, a_owner)
	b := identifier_object('prefix:alias', 'prefix:alias', SyntaxBinding{ kind: .global, name: 'renamed', global_slot: 42 }, a_owner)
	c := identifier_object('original', 'original', SyntaxBinding{ kind: .global, name: 'original', global_slot: 42 }, b_owner)
	assert free_syntax_identifier_equal(a, b) or { panic(err.msg()) }
	assert !(bound_syntax_identifier_equal(a, b) or { panic(err.msg()) })
	assert !(free_syntax_identifier_equal(a, c) or { panic(err.msg()) })
	unbound_a := identifier_object('u', 'u', SyntaxBinding{ kind: .global, name: 'u', unbound: true }, a_owner)
	unbound_b := identifier_object('u', 'u', SyntaxBinding{ kind: .global, name: 'u', unbound: true }, b_owner)
	assert free_syntax_identifier_equal(unbound_a, unbound_b) or { panic(err.msg()) }
}

fn test_identifier_equivalence_handles_transformer_owners_and_external_nul_slashes() {
	a_owner := &Owner{ token: 1 }
	b_owner := &Owner{ token: 1 }
	transformer := &SyntaxTransformer{}
	a := identifier_object('macro', 'macro', SyntaxBinding{ kind: .transformer, name: 'macro', transformer: transformer, top_level: true }, a_owner)
	b := identifier_object('macro', 'macro', SyntaxBinding{ kind: .transformer, name: 'macro', transformer: transformer, top_level: true }, b_owner)
	assert !(free_syntax_identifier_equal(a, b) or { panic(err.msg()) })
	for spelling in ['', '\x00external/part', '\x001.2/x'] {
		key := external_identifier_key(spelling)
		x := identifier_object(key, spelling, SyntaxBinding{ kind: .global, name: key, unbound: true }, a_owner)
		y := identifier_object(key, spelling, SyntaxBinding{ kind: .global, name: key, unbound: true }, b_owner)
		assert bound_syntax_identifier_equal(x, y) or { panic(err.msg()) }
	}
}

fn test_syntax_handles_use_existing_value_padding_and_allocate_no_subform_wrappers() {
	assert sizeof(Value) == 16
	value := frozen_object('(x y)')
	mut region := arena.new()
	region.push()
	defer {
		region.pop()
		region.free()
	}
	before := region.used()
	for _ in 0 .. 1001 {
		x := syntax_car(value) or { panic(err.msg()) }
		y := syntax_car(syntax_cdr(value) or { panic(err.msg()) }) or { panic(err.msg()) }
		assert syntax_identifier(x) && syntax_identifier(y)
		assert !eqv(x, y)
	}
	assert region.used() == before
}

fn marked_identifier_object(name string, spelling string, binding SyntaxBinding, wrap &SyntaxWrap) Value {
	tree := &SyntaxTree{
		nodes:       [SyntaxTreeNode{ kind: .symbol, car: 0 }]
		identifiers: [SyntaxIdentifier{ name: name, raw_name: spelling, binding: binding, wrap: wrap }]
	}
	return wrapped_syntax(&SyntaxObjectData{ tree: tree }, 0) or { panic(err.msg()) }
}
