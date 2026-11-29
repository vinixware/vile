module scheme

import arena

fn test_enumeration_host_values_own_names_and_are_portable_but_procedures_are_vm_owned() {
	mut vm := new()
	mut host_name := 'owned-host-name'.clone()
	host_symbol := symbol(host_name) or { panic(err) }
	universe := vm.call(vm.lookup('make-enumeration') or { panic(err) }, [list([host_symbol])]) or { panic(err) }
	unsafe { vmemset(host_name.str, `x`, host_name.len) }
	unsafe { host_name.free() }
	constructor := vm.call(vm.lookup('enum-set-constructor') or { panic(err) }, [universe]) or { panic(err) }
	indexer := vm.call(vm.lookup('enum-set-indexer') or { panic(err) }, [universe]) or { panic(err) }
	for _ in 0 .. 3 {
		gc_collect()
		assert vm.call(indexer, [symbol('owned-host-name') or { panic(err) }]) or { panic(err) }.whole() == 0
	}
	vm.define('owned-universe', universe) or { panic(err) }
	vm.register('host-enumerate', fn (mut vm VM, args []Value) !Value {
		check_arity('host-enumerate', args.len, 2, 2)!
		constructor := vm.call(vm.lookup('enum-set-constructor')!, [args[0]])!
		return vm.call(constructor, [args[1]])
	}) or { panic(err) }
	assert write(vm.eval("(enum-set->list (host-enumerate owned-universe '(owned-host-name)))") or { panic(err) }) or { panic(err) } == '(owned-host-name)'
	mut other := new()
	other.define('host-universe', universe) or { panic(err) }
	other.define('foreign-constructor', constructor) or { panic(err) }
	assert write(other.eval('(enum-set->list host-universe)') or { panic(err) }) or { panic(err) } == '(owned-host-name)'
	if _ := other.call(constructor, [nil_value()]) {
		assert false
	} else {
		assert err.msg().contains('another VM')
	}
	assert write(other.eval("(enum-set->list ((enum-set-constructor host-universe) '(owned-host-name)))") or { panic(err) }) or { panic(err) } == '(owned-host-name)'
}

fn test_enumeration_immutable_noop_operations_and_predicates_allocate_no_arena_storage() {
	mut region := arena.new()
	defer { region.free() }
	region.push()
	mut vm := new()
	universe := vm.eval("(make-enumeration '(a b c))") or { panic(err) }
	set := vm.eval("((enum-set-constructor (make-enumeration '(a b c))) '(a))") or { panic(err) }
	// Make the nonempty subset and full set share the same generative type.
	full := set.enumeration_pointer().enumeration.full
	member_args := [text_value(.symbol, 'a'), set]
	universe_args := [set]
	indexer := enum_indexer(mut vm, universe_args) or { panic(err) }
	index_args := [text_value(.symbol, 'c')]
	mut wide_symbols := []Value{len: 130}
	for i in 0 .. wide_symbols.len { wide_symbols[i] = symbol('s${i}') or { panic(err) } }
	wide_full := new_enumeration(enumeration_universe(list(wide_symbols)) or { panic(err) })
	wide := enumeration_construct(wide_full.enumeration_pointer().enumeration, list([
		wide_symbols[0],
		wide_symbols[129],
	])) or { panic(err) }
	before := region.used()
	for _ in 0 .. 100 {
		assert enum_member(mut vm, member_args) or { panic(err) }.is_true()
		assert eqv(enum_universe(mut vm, universe_args) or { panic(err) }, full)
		assert enumeration_call(indexer.procedure_pointer(), index_args) or { panic(err) }.whole() == 2
		assert enumeration_subset(set.enumeration_pointer(), full.enumeration_pointer())
		assert enumeration_subset(wide.enumeration_pointer(), wide_full.enumeration_pointer())
		assert eqv(enumeration_combine(wide, wide_full, .intersection) or { panic(err) }, wide)
		assert eqv(enumeration_combine(set, set, .union) or { panic(err) }, set)
		assert eqv(enumeration_combine(set, full, .intersection) or { panic(err) }, set)
	}
	assert region.used() == before
	assert universe.enumeration_pointer().high.len == 0
	assert set.enumeration_pointer().high.len == 0
	region.pop()
	region.reset()
}

fn enumeration_region_scope(region &arena.Arena) !string {
	region.push()
	defer { region.pop() }
	mut vm := new()
	return write(vm.eval('(define-enumeration tag (a b c) tags)
	 (define saved #f) (define first (tags a))
	 (call/cc (lambda (k) (set! saved k) 0))
	 (enum-set->list (enum-set-complement first))')!)
}

fn test_enumeration_regions_reuse_capacity_and_exported_text_survives_reset() {
	mut region := arena.new(chunk_size: 1024 * 1024)
	defer { region.free() }
	mut capacity := 0
	mut initial_used := 0
	for i in 0 .. 16 {
		borrowed := enumeration_region_scope(&region) or { panic(err) }
		owned := borrowed.clone()
		if i > 1 {
			assert region.used() <= initial_used + 4096
			assert region.capacity() == capacity
		}
		if i == 0 { initial_used = region.used() }
		capacity = region.capacity()
		region.reset()
		assert region.used() == 0
		assert owned == '(b c)'
		unsafe { owned.free() }
	}
}
