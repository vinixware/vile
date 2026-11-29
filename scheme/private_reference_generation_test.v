module scheme

import reader

fn private_reference_procedure(mut vm VM, binding SyntaxBinding, assignment bool) Value {
	code := vm.new_code(reader.read_all('') or { panic(err) }, vm.next_context(), unsafe { nil }, '')
	function := &Function{ code: code }
	mut builder := Builder{ code: code, function: function }
	if assignment {
		builder.constant(integer(77), reader.no_node)
		builder.assign_global_reference(binding, reader.no_node)
	} else {
		builder.global_reference(binding, reader.no_node)
	}
	builder.emit(.ret, 0, 0, reader.no_node)
	return procedure_value(&Procedure{ mode: .closure, owner: vm.owner, function: builder.finish_program() })
}

fn private_reference_pending(mut vm VM, exact string, canonical string, fallback string, slot int) SyntaxBinding {
	code := vm.new_code(reader.read_all('') or { panic(err) }, vm.next_context(), unsafe { nil }, '')
	result := SyntaxBinding{
		kind:                  .global
		name:                  fallback
		global_slot:           slot
		assignable:            true
		introduced:            exact
		introduced_key:        canonical
		introduced_globals:    vm.globals.len
		introduced_generation: code.syntax_global_generation_floor() or { panic(err) }
	}
	code.release_compile_borrows()
	return result
}

fn test_private_reference_cache_distinguishes_assignment_and_same_slot_redeclaration() {
	mut vm := new()
	public_slot := vm.bind_global('public-x', integer(1))
	key := '\x00~reference/exact'
	private_slot := vm.bind_global(key, integer(99))
	pending := private_reference_pending(mut vm, key, '', 'public-x', public_slot)
	procedure := private_reference_procedure(mut vm, pending, false)
	assert (vm.call(procedure, []) or { panic(err) }).as_integer() or { panic(err) } == 1
	container_store(mut vm.globals, private_slot, integer(100))
	assert (vm.call(procedure, []) or { panic(err) }).as_integer() or { panic(err) } == 1
	epoch := vm.binding_epoch
	assert vm.bind_global(key, integer(42)) == private_slot
	assert vm.binding_epoch == epoch
	assert (vm.call(procedure, []) or { panic(err) }).as_integer() or { panic(err) } == 42
	assert (vm.call(procedure, []) or { panic(err) }).as_integer() or { panic(err) } == 42
}

fn test_private_reference_can_resolve_its_canonical_key_and_assign_that_location() {
	mut vm := new()
	public_slot := vm.bind_global('public-x', integer(1))
	key := '\x00~reference/canonical'
	old := vm.bind_global(key, integer(99))
	pending := private_reference_pending(mut vm, '\x00~reference/absent-alias', key, 'public-x', public_slot)
	read := private_reference_procedure(mut vm, pending, false)
	assert (vm.call(read, []) or { panic(err) }).as_integer() or { panic(err) } == 1
	assert vm.bind_global(key, integer(42)) == old
	assert (vm.call(read, []) or { panic(err) }).as_integer() or { panic(err) } == 42
	assign := private_reference_procedure(mut vm, pending, true)
	vm.call(assign, []) or { panic(err) }
	assert vm.globals[old].as_integer() or { panic(err) } == 77
	assert vm.globals[public_slot].as_integer() or { panic(err) } == 1
}

fn test_private_reference_canonical_alias_keeps_imported_assignment_protection() {
	mut vm := new()
	public_slot := vm.bind_global('public-x', integer(1))
	provider := vm.new_environment() or { panic(err) }
	vm.define_in(provider, 'source', integer(42)) or { panic(err) }
	space := vm.environment_space(provider) or { panic(err) }
	key := '\x00~reference/imported'
	pending := private_reference_pending(mut vm, '\x00~reference/absent-import-alias', key, 'public-x', public_slot)
	vm.install_import(unsafe { nil }, NamespaceImport{ name: key, binding: vm.namespace_binding(space, 'source') })
	read := private_reference_procedure(mut vm, pending, false)
	assert (vm.call(read, []) or { panic(err) }).as_integer() or { panic(err) } == 42
	assign := private_reference_procedure(mut vm, pending, true)
	if _ := vm.call(assign, []) {
		assert false, 'the canonical imported target must remain read-only'
	} else {
		assert err.msg().contains('imported')
	}
	assert (vm.lookup_in(provider, 'source') or { panic(err) }).as_integer() or { panic(err) } == 42
	assert vm.globals[public_slot].as_integer() or { panic(err) } == 1
}
