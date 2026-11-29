module scheme

fn goops_field_accessor_native(mut vm VM, args []Value) !Value {
	check_arity('field-accessor', args.len, 3, 3)!
	class := vm.checked_goops_class(args[1])!
	if args[0].tag != .symbol || args[2].tag != .symbol {
		return failure('field accessor names must be symbols')
	}
	index := goops_slot_index(class, args[2].text())
	if index < 0 { return failure('unknown metaobject field ${args[2].text()}') }
	accessor := goops_new_accessor(mut vm, args[0], goops_new_generic(mut vm, args[0]), true)
	getter, setter := vm.goops_checked_slot_accessor(accessor)!
	mut getter_data := vm.checked_goops_generic(getter)!
	mut setter_data := vm.checked_goops_generic(setter)!
	getter_data.intrinsic_applicability = true
	setter_data.intrinsic_applicability = true
	method_value := vm.goops_accessor_method(class, class.definitions[index], false)!
	mut method := method_value.goops_method_pointer()
	// Dedicated MOP property queries return metadata, including the unbound
	// marker. Ordinary slot-ref retains its checked/unbound-hook behavior.
	raw := procedure_value(&Procedure{
		owner: vm.owner
		mode:  .goops_low_get
		name:  args[0].text()
		env:   &Environment{ slots: [class.definitions[index]], escaped: true }
	})
	method.procedure = raw
	method.public_procedure = raw
	vm.goops_add_method(getter, method_value)!
	vm.goops_add_method(setter, vm.goops_accessor_method(class, class.definitions[index], true)!)!
	return accessor
}

// Slot accessors may be ordinary procedure-with-setter wrappers around two
// generics. Keep the wrapper's public identity and publish on its getter.
fn goops_slot_accessor_target_native(mut vm VM, args []Value) !Value {
	check_arity('slot-accessor-target', args.len, 1, 1)!
	getter, setter := vm.goops_checked_slot_accessor(args[0])!
	vm.goops_require_mutation(vm.checked_goops_generic(getter)!.allocation_owner)!
	vm.goops_require_mutation(vm.checked_goops_generic(setter)!.allocation_owner)!
	return if args[0].procedure_pointer().mode == .with_setter { getter } else { args[0] }
}

fn goops_add_default_native(mut vm VM, args []Value) !Value {
	check_arity('add-default', args.len, 2, 2)!
	vm.checked_goops_generic(args[0])!
	vm.check_callable_owner(args[1])!
	method := goops_method_value(&GoopsMethod{ owner: vm.owner, allocation_owner: v_arena_current(), type_class: vm.goops.method_class, specializers: []&GoopsClass{}, rest: true, rest_class: vm.goops.top, procedure: args[1], public_procedure: args[1], formals: nil_value(), body: nil_value(), source: boolean(false), make_procedure: boolean(false), slot_definition: boolean(false) })
	vm.goops_add_method(args[0], method)!
	return args[0]
}

fn goops_normalize_metas_native(mut vm VM, args []Value) !Value {
	check_arity('normalize-metaclasses', args.len, 1, 1)!
	classes := vm.goops_class_array(args[0])!
	mut selected := []&GoopsClass{}
	for class in classes {
		if goops_cpl_rank(class, vm.goops.meta) < 0 {
			return failure('metaclass must be a subclass of <class>')
		}
		mut redundant := false
		for other in classes {
			if voidptr(other) != voidptr(class) && goops_cpl_rank(other, class) >= 0 {
				redundant = true
				break
			}
		}
		if redundant { continue }
		for other in selected {
			if voidptr(other) == voidptr(class) {
				redundant = true
				break
			}
		}
		if !redundant { selected << class }
	}
	if selected.len == 0 { selected << vm.goops.meta }
	return goops_class_list(selected)
}

fn goops_common_meta_native(mut vm VM, args []Value) !Value {
	check_arity('common-metaclass', args.len, 1, 1)!
	classes := vm.goops_class_array(args[0])!
	if classes.len == 1 { return goops_class_value(classes[0]) }
	if cached := vm.goops_cached_metaclass(classes) { return cached }
	return boolean(false)
}

fn goops_cache_meta_native(mut vm VM, args []Value) !Value {
	check_arity('cache-metaclass', args.len, 2, 2)!
	parents := vm.goops_class_array(args[0])!
	class := vm.checked_goops_class(args[1])!
	if goops_cpl_rank(class, vm.goops.meta) < 0 {
		return failure('cached metaclass must extend <class>')
	}
	vm.goops_cache_metaclass(parents, args[1])
	return args[1]
}

fn goops_finish_class_native(mut vm VM, args []Value) !Value {
	check_arity('finish-class', args.len, 1, 1)!
	mut class := vm.checked_goops_class(args[0])!
	vm.goops_require_mutation(class.allocation_owner)!
	if class.cpl.len == 0 || voidptr(class.cpl[0]) != voidptr(class) {
		return failure('class precedence list must start with its class')
	}
	for parent in class.supers {
		if goops_cpl_rank(class, parent) < 0 {
			return failure('class precedence list omits a direct superclass')
		}
	}
	class.representation = vm.goops_representation(class)
	if class.retired {
		class.registered = false
		class.retired = false
	}
	vm.goops_register_class(mut class)
	return args[0]
}

fn goops_enable_protocols_native(mut vm VM, args []Value) !Value {
	check_arity('enable-goops-protocols', args.len, 4, 4)!
	mut data := vm.checked_goops_generic(args[0])!
	vm.checked_goops_generic(args[1])!
	vm.checked_goops_generic(args[2])!
	vm.check_callable_owner(args[3])!
	wrapper := procedure_value(&Procedure{
		owner: vm.owner
		mode:  .goops_make
		name:  'make-instance'
		env:   &Environment{
			slots:   [
				payload_value(.goops_generic_data, data),
				args[0],
			]
			escaped: true
		}
	})
	data.public_value = wrapper
	for mut method in data.methods { if eqv(method.generic, args[0]) { method.generic = wrapper } }
	vm.goops.equal_graph = procedure_value(&Procedure{ owner: vm.owner, name: 'equal?', mode: .closure, function: &goops_equal_bridge })
	vm.goops.compare_chain = vm.global_lookup('%goops-compare-chain')!
	vm.goops.reduce_chain = vm.global_lookup('%goops-reduce-chain')!
	vm.goops.primitive_setter = vm.global_lookup('setter')!
	vm.goops.make_instance = wrapper
	vm.goops.initialize = args[1]
	vm.goops.allocate_instance = args[2]
	vm.goops.class_constructor = args[3]
	vm.goops.migration_procedure = vm.global_lookup('%goops-migrate')!
	vm.goops.class_redefinition = vm.global_lookup('class-redefinition')!
	vm.goops.extended_constructor = vm.global_lookup('make-extended-generic')!
	vm.goops.print_parts = vm.global_lookup('%goops-print-parts')!
	vm.goops.print_text = vm.global_lookup('write-string')!
	vm.goops.make_generation = data.generation
	vm.goops.initialize_generation = vm.checked_goops_generic(args[1])!.generation
	vm.goops.allocate_generation = vm.checked_goops_generic(args[2])!.generation
	vm.goops.make_binding = (*vm.bindings)['make-instance']
	vm.goops.initialize_binding = (*vm.bindings)['initialize']
	vm.goops.allocate_binding = (*vm.bindings)['allocate-instance']
	vm.goops.applicability_binding = (*vm.bindings)['compute-applicable-methods']
	vm.goops.effective_binding = (*vm.bindings)['compute-effective-method']
	vm.goops.specialized_binding = (*vm.bindings)['compute-specialized-effective-method']
	vm.goops.standard_applicability = vm.global_lookup('%compute-applicable-methods')!
	vm.goops.standard_effective = vm.global_lookup('%goops-build-effective-method')!
	vm.goops.primitive_abs = vm.global_lookup('abs')!
	vm.goops.protocols_ready = true
	return wrapper
}

fn goops_swap_instances_native(mut vm VM, args []Value) !Value {
	check_arity('swap-instances', args.len, 2, 2)!
	if args[0].goops_kind() != args[1].goops_kind() {
		if args[0].goops_kind() in [.goops_instance, .goops_method]
			&& args[1].goops_kind() in [.goops_instance, .goops_method] {
			class := vm.goops_class_for(args[0])!
			vm.goops_class_for(args[1])!
			vm.goops_exchange_roles(args[0], args[1], class)!
			return args[0]
		}
		return failure('change-class cannot change a native representation')
	}
	match args[0].goops_kind() {
		.goops_instance {
			mut a := vm.checked_goops_instance(args[0])!
			mut b := vm.checked_goops_instance(args[1])!
			vm.goops_require_mutation(a.physical_owner())!
			vm.goops_require_mutation(b.physical_owner())!
			goops_exchange_ordinary_layout(mut a, mut b)
		}
		.goops_class {
			mut a := vm.checked_goops_class(args[0])!
			mut b := vm.checked_goops_class(args[1])!
			vm.goops_require_mutation(a.allocation_owner)!
			vm.goops_require_mutation(b.allocation_owner)!
			saved := *a
			unsafe {
				*a = *b
				*b = saved
			}
		}
		.goops_slot {
			mut a := vm.checked_goops_slot_definition(args[0])!
			mut b := vm.checked_goops_slot_definition(args[1])!
			vm.goops_require_mutation(a.allocation_owner)!
			vm.goops_require_mutation(b.allocation_owner)!
			saved := *a
			unsafe {
				*a = *b
				*b = saved
			}
		}
		.goops_method {
			vm.goops_require_mutation(vm.checked_goops_method(args[0])!.allocation_owner)!
			vm.goops_require_mutation(vm.checked_goops_method(args[1])!.allocation_owner)!
			vm.goops_commit_native_layout(args[0], args[1], vm.goops_class_for(args[0])!)!
		}
		.procedure {
			vm.checked_goops_generic(args[0])!
			vm.checked_goops_generic(args[1])!
			mut a := args[0].procedure_pointer()
			mut b := args[1].procedure_pointer()
			saved := *a
			unsafe {
				*a = *b
				*b = saved
			}
			mut ga := vm.checked_goops_generic(args[0])!
			mut gb := vm.checked_goops_generic(args[1])!
			ga.public_value = args[0]
			gb.public_value = args[1]
			if eqv(ga.procedure_override, args[0]) { ga.procedure_override = boolean(false) }
			if eqv(gb.procedure_override, args[1]) { gb.procedure_override = boolean(false) }
		}
		else { return failure('cannot change class of a non-object') }
	}
	return args[0]
}

fn goops_redefine_class_native(mut vm VM, args []Value) !Value {
	check_arity('redefine-class', args.len, 2, 2)!
	return vm.goops_redefine_class(args[0], args[1])
}

fn goops_obsolete_native(mut vm VM, args []Value) !Value {
	check_arity('obsolete-class', args.len, 1, 1)!
	object := args[0].goops_layout()
	if isnil(object.class) { return boolean(false) }
	vm.goops_class_for(args[0])!
	if object.migrating || object.version == object.class.version { return boolean(false) }
	for entry in object.class.history {
		if entry.version == object.version { return goops_class_value(entry.snapshot) }
	}
	return failure('instance layout history is unavailable')
}
