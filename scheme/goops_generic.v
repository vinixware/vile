module scheme

@[heap]
struct GoopsGeneric {
	owner            &Owner
	allocation_owner voidptr
mut:
	name                    Value
	type_class              &GoopsClass = unsafe { nil }
	layout_version          u64         = 1
	migrating               bool
	migration_copy          bool
	fields                  []Value
	generation              u64
	extends                 []Value
	effective_methods       []&GoopsMethod
	extends_generations     []u64
	extends_dependencies    []&GoopsGeneric
	procedure_override      Value
	reverse_children        &GoopsExtendedEdge = unsafe { nil }
	public_value            Value
	methods                 []&GoopsMethod
	registered_extended     bool
	intrinsic_applicability bool
	applicability_entries   []GoopsApplicabilityEntry
	migration_children      &GoopsPublicReferences = unsafe { nil }
	migration_has_children  bool
}

@[heap]
struct GoopsMethod {
	owner            &Owner
	allocation_owner voidptr
mut:
	role                &GoopsRole = unsafe { nil }
	generation          u64
	type_class          &GoopsClass = unsafe { nil }
	layout_version      u64         = 1
	migrating           bool
	migration_copy      bool
	fields              []Value
	specializers        []&GoopsClass
	rest                bool
	rest_class          &GoopsClass = unsafe { nil }
	procedure           Value
	needs_next          bool
	generic             Value
	formals             Value
	body                Value
	source              Value
	make_procedure      Value = boolean(false)
	slot_definition     Value
	public_procedure    Value
	registered          bool
	installed           bool
	specializer_tickets []GoopsWeakValue
}

@[heap]
struct GoopsNextState {
	owner         &Owner
	generic       Value
	method        &GoopsMethod
	methods       []&GoopsMethod
	dispatch_args []Value
}

fn (value Value) goops_next_state() &GoopsNextState {
	assert value.tag == .goops_next_data
	return unsafe { &GoopsNextState(value.pointer()) }
}

fn goops_next_procedure(vm &VM, generic Value, method &GoopsMethod, methods []&GoopsMethod, dispatch_args []Value) Value {
	state := &GoopsNextState{
		owner:         vm.owner
		generic:       generic
		method:        method
		methods:       methods
		dispatch_args: dispatch_args
	}
	return procedure_value(&Procedure{
		owner: vm.owner
		mode:  .goops_next
		name:  'next-method'
		env:   &Environment{ slots: [payload_value(.goops_next_data, state)], escaped: true }
	})
}

fn (value Value) goops_generic_data_pointer() &GoopsGeneric {
	assert value.tag == .goops_generic_data
	return unsafe { &GoopsGeneric(value.pointer()) }
}

fn (value Value) goops_method_pointer() &GoopsMethod {
	if value.tag == .goops_instance { return unsafe { (&GoopsInstance(value.pointer())).role().method } }
	return unsafe { &GoopsMethod(value.pointer()) }
}

fn goops_method_value(method &GoopsMethod) Value {
	if !isnil(method.role) { return method.role.public }
	return payload_value(.goops_method, method)
}

fn (vm &VM) checked_goops_generic(value Value) !&GoopsGeneric {
	if value.tag != .procedure { return failure('expected a generic function') }
	p := value.procedure_pointer()
	if voidptr(p.owner) != voidptr(vm.owner) { return failure('generic belongs to another VM') }
	if p.mode in [.goops_generic_setter, .goops_accessor] {
		return vm.checked_goops_generic(p.env.slots[0])
	}
	if p.mode !in [.goops_generic, .goops_make] { return failure('expected a generic function') }
	return p.env.slots[0].goops_generic_data_pointer()
}

fn (vm &VM) goops_checked_slot_accessor(value Value) !(Value, Value) {
	if value.tag != .procedure || value.procedure_pointer().mode !in [.with_setter,
		.goops_generic_setter, .goops_accessor] {
		return failure('slot accessor must be a generic function with setter')
	}
	vm.check_callable_owner(value)!
	getter := value.procedure_pointer().env.slots[0]
	setter := value.procedure_pointer().env.slots[1]
	vm.checked_goops_generic(getter)!
	vm.checked_goops_generic(setter)!
	return getter, setter
}

fn (mut vm VM) goops_add_slot_method(generic Value, class &GoopsClass, name Value, setter bool) ! {
	mut specializers := []&GoopsClass{cap: if setter { 2 } else { 1 }}
	specializers << class
	if setter { specializers << vm.goops.top }
	method_procedure := procedure_value(&Procedure{
		owner: vm.owner
		mode:  if setter { .goops_slot_set } else { .goops_slot_get }
		name:  name.text()
		env:   &Environment{ slots: [name], escaped: true }
	})
	method := goops_method_value(&GoopsMethod{
		owner:            vm.owner
		allocation_owner: v_arena_current()
		type_class: vm.goops.method_class
		specializers:     specializers
		procedure:        method_procedure
	})
	vm.goops_add_method(generic, method)!
}

fn (vm &VM) checked_goops_method(value Value) !&GoopsMethod {
	if value.goops_kind() != .goops_method { return failure('expected a method') }
	method := value.goops_method_pointer()
	if voidptr(method.owner) != voidptr(vm.owner) { return failure('method belongs to another VM') }
	return method
}

fn goops_new_generic(mut vm VM, name Value) Value {
	mut data := &GoopsGeneric{ owner: vm.owner, allocation_owner: v_arena_current(), name: name, type_class: vm.goops.generic_class, methods: []&GoopsMethod{cap: 4} }
	spelling := if name.tag in [.symbol, .string] { name.text() } else { 'generic' }
	value := procedure_value(&Procedure{ owner: vm.owner, mode: .goops_generic, name: spelling, env: &Environment{ slots: [payload_value(.goops_generic_data, data)], escaped: true } })
	data.public_value = value
	return value
}

fn goops_make_generic_native(mut vm VM, args []Value) !Value {
	check_arity('make-generic', args.len, 0, 1)!
	name := if args.len == 1 && args[0].is_true() {
		args[0]
	} else {
		text_value(.symbol, 'cache-miss')
	}
	return goops_new_generic(mut vm, name)
}

fn goops_new_accessor(mut vm VM, name Value, setter Value, accessor bool) Value {
	getter := goops_new_generic(mut vm, name)
	return goops_wrap_generic(vm, getter, setter, accessor)
}

fn goops_wrap_generic(vm &VM, getter Value, setter Value, accessor bool) Value {
	value := procedure_value(&Procedure{
		owner: vm.owner
		mode:  if accessor { .goops_accessor } else { .goops_generic_setter }
		name:  getter.procedure_pointer().name
		env:   &Environment{ slots: [getter, setter], escaped: true }
	})
	mut data := getter.procedure_pointer().env.slots[0].goops_generic_data_pointer()
	data.public_value = value
	data.type_class = if accessor { vm.goops.accessor_class } else { vm.goops.generic_setter_class }
	for mut method in data.methods {
		previous_generic := method.generic
		method.generic = value
		method.generation++
		vm.goops_method_changed(method, previous_generic)
	}
	return value
}

fn goops_make_accessor_native(mut vm VM, args []Value) !Value {
	check_arity('make-accessor', args.len, 0, 1)!
	name := if args.len == 1 && args[0].is_true() {
		args[0]
	} else {
		text_value(.symbol, 'cache-miss')
	}
	setter := goops_new_generic(mut vm, name)
	return goops_new_accessor(mut vm, name, setter, true)
}

fn (mut vm VM) goops_make_generic_with_setter(args []Value, accessor bool) !Value {
	if (args.len - 1) % 2 != 0 { return failure('generic initargs need keyword/value pairs') }
	mut name := text_value(.symbol, 'cache-miss')
	mut setter := boolean(false)
	for index := 1; index < args.len; index += 2 {
		if args[index].tag != .keyword { return failure('generic initarg must be a keyword') }
		match args[index].text() {
			'name' {
				if args[index + 1].is_true() { name = args[index + 1] }
			}
			'setter' {
				setter = args[index + 1]
				if setter.is_true() { vm.check_callable_owner(setter)! }
			}
			else { return failure('unsupported generic initarg ${args[index].text()}') }
		}
	}
	return goops_new_accessor(mut vm, name, setter, accessor)
}

fn (mut vm VM) goops_make_generic(args []Value) !Value {
	if (args.len - 1) % 2 != 0 { return failure('generic initargs need keyword/value pairs') }
	mut name := text_value(.symbol, 'cache-miss')
	for index := 1; index < args.len; index += 2 {
		if args[index].tag != .keyword { return failure('generic initarg must be a keyword') }
		match args[index].text() {
			'name' {
				if args[index + 1].is_true() { name = args[index + 1] }
			}
			else { return failure('unsupported generic initarg ${args[index].text()}') }
		}
	}
	return goops_new_generic(mut vm, name)
}

fn (mut vm VM) goops_make_method(args []Value) !Value {
	if (args.len - 1) % 2 != 0 { return failure('method initargs need keyword/value pairs') }
	mut specializers_value := nil_value()
	mut procedure := boolean(false)
	for index := 1; index < args.len; index += 2 {
		if args[index].tag != .keyword { return failure('method initarg must be a keyword') }
		match args[index].text() {
			'specializers' { specializers_value = args[index + 1] }
			'procedure' { procedure = args[index + 1] }
			else { return failure('unsupported method initarg ${args[index].text()}') }
		}
	}
	return vm.goops_new_method(specializers_value, procedure, false)
}

fn (vm &VM) goops_method_specializers(owner voidptr, specializers_value Value, rest bool) !([]&GoopsClass, &GoopsClass) {
	mut cursor := specializers_value
	mut slow := specializers_value
	mut count := 0
	for cursor.tag == .pair {
		count++
		cursor = cursor.pair_pointer().cdr
		if count % 2 == 0 {
			slow = slow.pair_pointer().cdr
			if cursor.tag == .pair && cursor.pointer() == slow.pointer() {
				return failure('circular method specializers')
			}
		}
	}
	mut rest_class := unsafe { &GoopsClass(nil) }
	if cursor.tag != .nil {
		rest_class = vm.goops_retained_class(owner, cursor)!
	} else if rest {
		rest_class = vm.goops.top
	}
	specializers := vm.goops_retained_class_prefix(owner, specializers_value, count)!
	return specializers, rest_class
}

fn (vm &VM) goops_new_method(specializers_value Value, procedure Value, rest bool) !Value {
	if procedure.is_callable() { vm.check_callable_owner(procedure)! }
	owner := v_arena_current()
	specializers, rest_class := vm.goops_method_specializers(owner, specializers_value, rest)!
	needs_next := procedure.tag == .procedure && procedure.procedure_pointer().mode in [
		.closure,
		.closure_star,
	]
		&& !isnil(procedure.procedure_pointer().function)
		&& procedure.procedure_pointer().function.goops_needs_next
	factory := if needs_next {
		procedure_value(&Procedure{ owner: vm.owner, mode: .goops_method_factory, name: 'method factory', env: &Environment{ slots: [procedure], escaped: true } })
	} else {
		boolean(false)
	}
	return goops_method_value(&GoopsMethod{
		owner:            vm.owner
		allocation_owner: owner
		type_class: vm.goops.method_class
		specializers:     specializers
		rest:             !isnil(rest_class)
		rest_class:       rest_class
		procedure:        procedure
		needs_next:       needs_next
		public_procedure: if needs_next {
			boolean(false)
		} else {
			procedure
		}
		formals:          nil_value()
		body:             nil_value()
		source:           boolean(false)
		make_procedure:   factory
		slot_definition:  boolean(false)
	})
}

fn goops_add_method_native(mut vm VM, args []Value) !Value {
	check_arity('add-method!', args.len, 2, 2)!
	vm.goops_add_method(args[0], args[1])!
	return unspecified()
}

fn (mut vm VM) goops_add_method(target Value, method_value Value) ! {
	mut method := vm.checked_goops_method(method_value)!
	generic_value := if target.tag == .procedure && target.procedure_pointer().goops_primitive_capable() {
		vm.goops_primitive_generic(target, false)!
	} else {
		target
	}
	mut generic := vm.checked_goops_generic(generic_value)!
	previous_generic := method.generic
	if generic.allocation_owner != v_arena_current()
		|| method.allocation_owner != generic.allocation_owner {
		return failure('method publication crosses an arena boundary')
	}

	// Guile replaces a method with the same specializer tuple. Keep the most
	// recently added method at the end, where dispatch checks it first.
	for index, mut previous in generic.methods {
		if !isnil(previous.role) && previous.role.kind != .goops_method { continue }
		if previous.specializers.len != method.specializers.len || previous.rest != method.rest
			|| (method.rest && voidptr(previous.rest_class) != voidptr(method.rest_class)) {
			continue
		}
		mut same := true
		for specializer_index, class in method.specializers {
			if voidptr(previous.specializers[specializer_index]) != voidptr(class) {
				same = false
				break
			}
		}
		if same {
			goops_unpublish_method_fields(previous)
			previous.installed = false
			generic.methods.delete(index)
			break
		}
	}
	generic.methods << method
	generic.generation++

	method.generic = generic_value
	method.installed = true
	goops_publish_method_fields(method)
	method.generation++
	vm.goops_method_changed(method, previous_generic)
	vm.goops_register_method(mut method)
}

// Definitions carry a resolved local slot or a global name-table index. A
// missing binding is created once; later method definitions reuse its generic.
fn (mut m Machine) goops_definition_generic(mut vm VM, depth int, slot int, name Value, reset bool, replace_nonprocedure bool) !Value {
	mut previous := Value{ tag: .uninitialized }
	mut global_slot := -1
	if depth >= 0 {
		previous = m.env.ancestor(depth).slots[slot]
	} else {
		global_slot = m.function.global_slots[slot]
		if global_slot < 0 {
			if found := vm.global_index_in(m.function.code.namespace, m.function.names[slot]) {
				global_slot = found
				m.function.global_slots[slot] = found
			}
		}
		if global_slot >= 0 { previous = vm.globals[global_slot] }
	}
	if previous.tag == .procedure && previous.procedure_pointer().goops_primitive_capable() {
		vm.check_callable_owner(previous)!
		return previous
	}
	if previous.tag == .procedure && previous.procedure_pointer().mode in [
		.goops_generic,
		.goops_make,
		.goops_generic_setter,
		.goops_accessor,
	] && !reset {
		return previous
	}
	if previous.tag == .procedure && previous.procedure_pointer().mode == .with_setter && !reset {
		getter, _ := vm.goops_checked_slot_accessor(previous)!
		return getter
	}
	if previous.tag !in [.uninitialized, .boolean, .procedure] && !replace_nonprocedure {
		return failure('generic definition cannot replace a non-procedure value')
	}
	if previous.tag == .boolean && previous.is_true() && !replace_nonprocedure {
		return failure('generic definition cannot replace a non-procedure value')
	}
	generic := goops_new_generic(mut vm, name)
	if previous.tag == .procedure && previous.procedure_pointer().mode !in [
		.goops_generic,
		.goops_make,
	] {
		if voidptr(previous.procedure_pointer().owner) != voidptr(vm.owner) {
			return failure('procedure belongs to another VM')
		}
		method := &GoopsMethod{
			owner:            vm.owner
			allocation_owner: v_arena_current()
			type_class: vm.goops.method_class
			rest:             true
			rest_class:       vm.goops.top
			procedure:        previous
			generic:          generic
		}
		mut data := generic.procedure_pointer().env.slots[0].goops_generic_data_pointer()
		data.methods << method
	}
	if depth >= 0 {
		m.env.ancestor(depth).slots[slot] = generic
	} else {
		index := vm.bind_global_in(m.function.code.namespace, m.function.names[slot], generic)!
		m.function.global_slots[slot] = index
	}
	return generic
}

fn (mut m Machine) goops_definition_accessor(mut vm VM, depth int, slot int, name Value, reset bool) !Value {
	mut previous := Value{ tag: .uninitialized }
	if depth >= 0 {
		previous = m.env.ancestor(depth).slots[slot]
	} else {
		mut global_slot := m.function.global_slots[slot]
		if global_slot < 0 {
			if found := vm.global_index_in(m.function.code.namespace, m.function.names[slot]) {
				global_slot = found
				m.function.global_slots[slot] = found
			}
		}
		if global_slot >= 0 { previous = vm.globals[global_slot] }
	}
	if !reset && previous.tag == .procedure && previous.procedure_pointer().mode in [
		.with_setter,
		.goops_generic_setter,
		.goops_accessor,
	] {
		vm.goops_checked_slot_accessor(previous)!
		return previous
	}
	setter_name := if reset { text_value(.symbol, 'setter:' + name.text()) } else { name }
	mut getter := Value{}
	mut setter := Value{}
	if reset && previous.tag == .procedure && previous.procedure_pointer().mode == .goops_accessor {
		getter = goops_new_generic(mut vm, name)
		setter = goops_new_generic(mut vm, setter_name)
	} else if reset && previous.tag == .procedure && previous.procedure_pointer().mode in [
		.with_setter,
		.goops_generic_setter,
	] {
		vm.check_callable_owner(previous)!
		old_getter := previous.procedure_pointer().env.slots[0]
		old_setter := previous.procedure_pointer().env.slots[1]
		getter = goops_ensure_generic_native(mut vm, [old_getter, name])!
		setter = goops_ensure_generic_native(mut vm, [old_setter, setter_name])!
	} else {
		getter = if reset {
			goops_ensure_generic_native(mut vm, [previous, name])!
		} else {
			m.goops_definition_generic(mut vm, depth, slot, name, false, true)!
		}
		setter = goops_new_generic(mut vm, setter_name)
	}
	// An accessor declaration upgrades to a distinct generic container.
	// Retained aliases keep their previous class and method set; method objects
	// themselves remain shared, as in Guile's upgrade-accessor protocol.
	if reset && previous.tag == .procedure && previous.procedure_pointer().mode in [
		.goops_generic,
		.goops_make,
		.goops_generic_setter,
		.with_setter,
	] {
		old := vm.checked_goops_generic(getter)!
		vm.goops_require_mutation(old.allocation_owner)!
		for method in old.methods { vm.goops_require_mutation(method.allocation_owner)! }
		upgraded := goops_new_generic(mut vm, old.name)
		mut next := vm.checked_goops_generic(upgraded)!
		next.type_class = old.type_class
		next.fields = old.fields.clone()
		next.methods = old.methods.clone()
		next.extends = old.extends.clone()
		vm.goops_copy_extended_children(old, next)!
		next.procedure_override = old.procedure_override
		getter = upgraded
	}
	mut data := vm.checked_goops_generic(getter)!
	if data.allocation_owner != v_arena_current() {
		return failure('accessor publication crosses an arena boundary')
	}
	accessor := procedure_value(&Procedure{
		owner: vm.owner
		mode:  .goops_accessor
		name:  name.text()
		env:   &Environment{ slots: [getter, setter], escaped: true }
	})
	data.public_value = accessor
	data.type_class = if reset && (data.extends.len > 0 || goops_cpl_rank(data.type_class, vm.goops_protocol_class('<extended-generic>')) >= 0) {
		vm.goops_protocol_class('<extended-generic-with-setter>')
	} else {
		vm.goops.accessor_class
	}
	if reset {
		for mut method in data.methods {
			vm.goops_require_mutation(method.allocation_owner)!
			previous_generic := method.generic
			method.generic = accessor
			method.generation++
			vm.goops_method_changed(method, previous_generic)
		}
		if data.extends.len > 0 { vm.goops_register_extended(accessor)! }
	}
	if depth >= 0 {
		m.env.ancestor(depth).slots[slot] = accessor
	} else {
		index := vm.bind_global_in(m.function.code.namespace, m.function.names[slot], accessor)!
		m.function.global_slots[slot] = index
	}
	return accessor
}

fn goops_generic_name_native(mut vm VM, args []Value) !Value {
	check_arity('generic-function-name', args.len, 1, 1)!
	return vm.checked_goops_generic(args[0])!.name
}

fn goops_generic_methods_native(mut vm VM, args []Value) !Value {
	check_arity('generic-function-methods', args.len, 1, 1)!
	generic := vm.checked_goops_generic(args[0])!
	mut result := nil_value()
	view := vm.goops_all_methods(generic)!
	defer { view.release() }
	for method in view.values {
		result = cons(goops_method_value(method), result)
	}
	return result
}

fn goops_method_specializers_native(mut vm VM, args []Value) !Value {
	check_arity('method-specializers', args.len, 1, 1)!
	method := vm.checked_goops_method(args[0])!
	if !method.rest { return goops_class_list(method.specializers) }
	mut result := goops_class_value(method.rest_class)
	for index := method.specializers.len - 1; index >= 0; index-- {
		result = cons(goops_class_value(method.specializers[index]), result)
	}
	return result
}

fn goops_method_procedure_native(mut vm VM, args []Value) !Value {
	check_arity('method-procedure', args.len, 1, 1)!
	m := vm.checked_goops_method(args[0])!
	return m.goops_public_procedure()
}

fn goops_method_generic_native(mut vm VM, args []Value) !Value {
	check_arity('method-generic-function', args.len, 1, 1)!
	value := vm.checked_goops_method(args[0])!.generic
	return if value.tag == .unspecified { boolean(false) } else { value }
}

fn goops_cpl_rank(actual &GoopsClass, wanted &GoopsClass) int {
	for index, class in actual.cpl {
		if voidptr(class) == voidptr(wanted) { return index }
	}
	return -1
}

fn (vm &VM) goops_method_applicable(method &GoopsMethod, args []Value) !bool {
	if !isnil(method.role) && method.role.kind != .goops_method { return failure('expected a method') }
	if method.rest {
		if method.specializers.len > args.len { return false }
	} else if method.specializers.len != args.len {
		return false
	}
	for index, wanted in method.specializers {
		if goops_cpl_rank(vm.goops_class_for(args[index])!, wanted) < 0 { return false }
	}
	if method.rest && !isnil(method.rest_class) {
		for value in args[method.specializers.len..] {
			if goops_cpl_rank(vm.goops_class_for(value)!, method.rest_class) < 0 { return false }
		}
	}
	return true
}

fn (vm &VM) goops_method_more_specific(candidate &GoopsMethod, previous &GoopsMethod, args []Value) !bool {
	for index in 0 .. args.len {
		actual := vm.goops_class_for(args[index])!
		candidate_rank := if index < candidate.specializers.len {
			goops_cpl_rank(actual, candidate.specializers[index])
		} else if !isnil(candidate.rest_class) {
			goops_cpl_rank(actual, candidate.rest_class)
		} else {
			max_int
		}
		previous_rank := if index < previous.specializers.len {
			goops_cpl_rank(actual, previous.specializers[index])
		} else if !isnil(previous.rest_class) {
			goops_cpl_rank(actual, previous.rest_class)
		} else {
			max_int
		}
		if candidate_rank != previous_rank { return candidate_rank < previous_rank }
	}
	if candidate.rest != previous.rest { return !candidate.rest }
	return false
}

fn (vm &VM) goops_generic_method(generic &GoopsGeneric, args []Value) !&GoopsMethod {
	view := vm.goops_all_methods(generic)!
	defer { view.release() }
	return vm.goops_select_method(view.values, args)
}

fn (vm &VM) goops_select_method(methods []&GoopsMethod, args []Value) !&GoopsMethod {
	mut best := unsafe { &GoopsMethod(nil) }
	for index := methods.len - 1; index >= 0; index-- {
		method := methods[index]
		if !vm.goops_method_applicable(method, args)! { continue }
		if isnil(best) || vm.goops_method_more_specific(method, best, args)! { best = method }
	}
	if isnil(best) { return GoopsNoApplicable{} }
	if !best.goops_public_procedure().is_callable() && !best.make_procedure.is_callable() {
		return failure('method has no callable procedure')
	}
	return best
}

fn (vm &VM) goops_generic_target(generic &GoopsGeneric, args []Value) !Value {
	return vm.goops_generic_method(generic, args)!.procedure
}

fn (vm &VM) goops_next_method(methods []&GoopsMethod, current &GoopsMethod, dispatch_args []Value) !&GoopsMethod {
	mut current_index := -1
	for i, method in methods {
		if voidptr(method) == voidptr(current) {
			current_index = i
			break
		}
	}
	mut best := unsafe { &GoopsMethod(nil) }
	for index := methods.len - 1; index >= 0; index-- {
		candidate := methods[index]
		if voidptr(candidate) == voidptr(current)
			|| !vm.goops_method_applicable(candidate, dispatch_args)! {
			continue
		}
		if !vm.goops_method_more_specific(current, candidate, dispatch_args)! {
			// Distinct inherited methods can have equal specializers. Follow
			// their stable reverse-snapshot order without revisiting a method.
			if index >= current_index || vm.goops_method_more_specific(candidate, current, dispatch_args)! {
				continue
			}
		}
		if isnil(best) || vm.goops_method_more_specific(candidate, best, dispatch_args)! {
			best = candidate
		}
	}
	if isnil(best) { return GoopsNoNext{} }
	if !best.goops_public_procedure().is_callable() && !best.make_procedure.is_callable() {
		return failure('method has no callable procedure')
	}
	return best
}
