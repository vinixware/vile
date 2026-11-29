module scheme

import math
import reader

fn test_generated_syntax_has_stable_flat_indices_and_keeps_source_and_generated_nodes_separate() {
	mut code := &Code{ doc: reader.read_all('11 22') or { panic(err) } }
	assert isnil(code.generated)
	assert sizeof(SyntaxNode) == 16
	origin := code.doc.forms[0]
	third := code.syntax_atom(integer(33), origin) or { panic(err) }
	tail := code.syntax_list([code.doc.forms[1], third], origin) or { panic(err) }
	root := code.syntax_pair(code.doc.forms[0], tail, origin) or { panic(err) }
	assert root < reader.no_node
	assert write(code.datum(root) or { panic(err) }) or { panic(err) } == '(11 22 33)'
	for _ in 0 .. 10000 { code.syntax_atom(integer(0), origin) or { panic(err) } }
	assert write(code.datum(root) or { panic(err) }) or { panic(err) } == '(11 22 33)'
	assert code.node(root) or { panic(err) }.car == origin
	assert code.source_origin(root) == origin
}

fn test_generated_symbols_separate_binding_identity_from_the_quoted_symbol_name() {
	mut code := &Code{ doc: reader.read_all('example') or { panic(err) } }
	origin := code.doc.forms[0]
	private_name := '\x00introduced-42'
	id := code.syntax_symbol(private_name, 'temporary', origin) or { panic(err) }
	assert code.name(id) or { panic(err) } == private_name
	assert write(code.datum(id) or { panic(err) }) or { panic(err) } == 'temporary'
	other := code.syntax_symbol('\x00introduced-43', 'temporary', origin) or { panic(err) }
	assert eqv(code.datum(id) or { panic(err) }, code.datum(other) or { panic(err) })
}

fn test_generated_atoms_and_vectors_preserve_values_ieee_bits_and_owned_child_ranges() {
	mut code := &Code{ doc: reader.read_all('example') or { panic(err) } }
	origin := code.doc.forms[0]
	mut children := []reader.NodeId{}
	for value in [integer(exact_min), integer(exact_max), rational(1, 3) or { panic(err) },
		boolean(true), character(`λ`) or { panic(err) }, string_value('λ😀')] {
		id := code.syntax_atom(value, origin) or { panic(err) }
		assert equal(code.datum(id) or { panic(err) }, value)
		children << id
	}
	for bits in [u64(0), u64(1) << 63, u64(1), u64(0x7fefffffffffffff)] {
		id := code.syntax_atom(real(math.f64_from_bits(bits)), origin) or { panic(err) }
		assert math.f64_bits(code.datum(id) or { panic(err) }.floating()) == bits
	}
	vector_id := code.syntax_vector(children, origin) or { panic(err) }
	first := children[0]
	children[0] = children[1]
	assert code.vector_at(vector_id, 0) or { panic(err) } == first
	assert code.datum(vector_id) or { panic(err) }.vector_pointer().items.len == 6
	if _ := code.vector_at(vector_id, -1) {
		assert false
	} else {
		assert err is EvalError
	}
	if _ := code.vector_at(vector_id, 6) {
		assert false
	} else {
		assert err is EvalError
	}
	gc_collect()
	assert write(code.datum(code.vector_at(vector_id, 5) or { panic(err) }) or { panic(err) }) or { panic(err) } == '"λ😀"'
}

fn test_compilation_discards_generated_ast_but_retains_error_provenance() {
	mut code := &Code{ doc: reader.read_all('\n  (macro-call)') or { panic(err) } }
	origin := code.doc.forms[0]
	integer_id := code.syntax_atom(integer(1), origin) or { panic(err) }
	call := code.syntax_list([integer_id], origin) or { panic(err) }
	function := compile_program(code, [call])
	assert code.generated.compiled
	assert code.generated.nodes.len == 0
	assert code.generated.elements.len == 0
	for instruction in function.instructions {
		assert instruction.origin == origin
	}
	code.freeze_syntax_locations()
	assert code.generated.nodes.len == 0
	gc_collect()
	mut vm := new()
	procedure := procedure_value(&Procedure{ mode: .closure, owner: vm.owner, function: function })
	if _ := vm.call(procedure, []) {
		assert false
	} else {
		assert err is EvalError
		if err is EvalError {
			assert err.line == 2 && err.column == 3
		}
	}
	if _ := code.syntax_atom(integer(2), origin) {
		assert false
	} else {
		assert err is EvalError
	}
}

fn test_long_generated_quoted_lists_compile_without_recursive_cdr_traversal() {
	mut code := &Code{ doc: reader.read_all('(macro-call)') or { panic(err) } }
	origin := code.doc.forms[0]
	mut elements := []reader.NodeId{len: 20000}
	for i in 0 .. elements.len {
		elements[i] = code.syntax_atom(integer(i), origin) or { panic(err) }
	}
	data := code.syntax_list(elements, origin) or { panic(err) }
	quote := code.syntax_symbol('quote', 'quote', origin) or { panic(err) }
	form := code.syntax_list([quote, data], origin) or { panic(err) }
	function := compile_program(code, [form])
	mut vm := new()
	procedure := procedure_value(&Procedure{ mode: .closure, owner: vm.owner, function: function })
	mut result := vm.call(procedure, []) or { panic(err) }
	assert result.list_length() or { panic(err) } == 20000
	for i in 0 .. 20000 {
		assert result.read_only
		pair := result.pair_pointer()
		assert pair.car.as_integer() or { panic(err) } == i
		result = pair.cdr
	}
	assert result.tag == .nil
}
