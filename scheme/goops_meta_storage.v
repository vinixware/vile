module scheme

fn (vm &VM) goops_field_pointer(object Value, index int) !&Value {
	if index < 0 { return failure('slot has no allocated field') }
	if object.goops_kind() == .goops_instance {
		o := vm.checked_goops_instance(object)!
		if index >= o.field_count { return failure('slot index exceeds instance layout') }
		return unsafe { o.fields + index }
	}
	fields := match object.goops_kind() {
		.goops_class { vm.checked_goops_class(object)!.fields }
		.goops_slot { vm.checked_goops_slot_definition(object)!.fields }
		.goops_method { vm.checked_goops_method(object)!.fields }
		.procedure { vm.checked_goops_generic(object)!.fields }
		else { return failure('object has no instance fields') }
	}
	if index >= fields.len { return failure('slot index exceeds metaobject layout') }
	return unsafe { &Value(fields.data) + index }
}

fn goops_unbound_fields(vm &VM, count int) []Value {
	return filled_storage(count, vm.goops.unbound)
}

fn (mut vm VM) goops_allocate_object(class &GoopsClass) !Value {
	if !vm.goops_retains_owner(v_arena_current(), class.allocation_owner) {
		return failure('instance class crosses an arena boundary')
	}
	object := vm.goops_allocate_body(class)!
	return vm.register_goops_finalizer(class, object)
}

fn (mut vm VM) goops_allocate_body(class &GoopsClass) !Value {
	match class.representation {
		.class {
			return goops_class_value(&GoopsClass{
				owner:               vm.owner
				name:                '<uninitialized>'
				name_value:          vm.goops.unbound
				meta:                class
				meta_layout_version: class.version
				representation:      .object
				fields:              goops_unbound_fields(vm, class.instance_fields)
				layout:              vm.goops.unbound
				finalizer:           boolean(false)
				printer:             boolean(false)
			})
		}
		.slot {
			slot := &GoopsSlot{
				metadata:       &GoopsSlotMetadata{ name: vm.goops.unbound, allocation: keyword('instance')!, init_keyword: boolean(false), init_form: vm.goops.unbound, init_thunk: boolean(false), options: nil_value() }
				name:           '<uninitialized>'
				init_value:     vm.goops.unbound
				init_thunk:     boolean(false)
				getter:         boolean(false)
				setter:         boolean(false)
				accessor:       boolean(false)
				raw_getter:     boolean(false)
				checked_getter: boolean(false)
				raw_setter:     boolean(false)
			}
			return payload_value(.goops_slot, &GoopsSlotDefinition{ owner: vm.owner, class: vm.goops.slot_class, type_class: class, layout_version: class.version, slot: slot, options: nil_value(), fields: goops_unbound_fields(vm, class.instance_fields) })
		}
		.generic, .generic_setter, .accessor {
			generic := if class.representation == .generic {
				goops_new_generic(mut vm, boolean(false))
			} else {
				goops_new_accessor(mut vm, boolean(false), boolean(false), class.representation == .accessor)
			}
			mut data := vm.checked_goops_generic(generic)!
			data.type_class = class
			data.layout_version = class.version
			data.fields = goops_unbound_fields(vm, class.instance_fields)
			return generic
		}
		.method {
			return goops_method_value(&GoopsMethod{ owner: vm.owner, allocation_owner: v_arena_current(), type_class: class, layout_version: class.version, fields: goops_unbound_fields(vm, class.instance_fields), procedure: boolean(false), generic: boolean(false), formals: nil_value(), body: nil_value(), source: boolean(false), make_procedure: boolean(false), slot_definition: boolean(false) })
		}
		.object {
			if goops_cpl_rank(class, vm.goops.object) < 0 {
				return failure('cannot allocate a non-object builtin class')
			}
			if class.instance_fields > (max_int - goops_field_offset()) / int(sizeof(Value)) {
				return failure('class has too many fields')
			}
			offset := goops_field_offset()
			data := unsafe { vcalloc(offset + class.instance_fields * int(sizeof(Value))) }
			fields := if class.instance_fields == 0 {
				unsafe { &Value(nil) }
			} else {
				unsafe { &Value(data + offset) }
			}
			mut instance := unsafe { &GoopsInstance(data) }
			unsafe { *instance = GoopsInstance{ class: class, fields: fields, field_count: class.instance_fields, layout_version: class.version } }
			for i in 0 .. class.instance_fields {
				unsafe { fields[i] = vm.goops.unbound }
			}
			return payload_value(.goops_instance, instance)
		}
	}
}

fn (vm &VM) goops_set_direct_definitions(mut class GoopsClass, input Value) ! {
	values := proper_list_values(input)!
	mut slots := []GoopsSlot{cap: values.len}
	for value in values {
		slot := vm.goops_retained_slot(class.allocation_owner, value)!.slot
		if slot.metadata.name.tag != .symbol { return failure('class slot needs a symbol name') }
		for prior in slots {
			if prior.name == slot.name { return failure('duplicate direct slot ${slot.name}') }
		}
		slots << *slot
	}
	class.direct_slots = slots
	class.direct_definitions = values
}

fn (vm &VM) goops_set_effective_definitions(mut class GoopsClass, input Value) ! {
	return vm.goops_store_effective_definitions(mut class, proper_list_values(input)!, unsafe { nil })
}

fn goops_class_copy_owns_definition(definition &GoopsSlotDefinition, staged &GoopsClass, target &GoopsClass) bool {
	return voidptr(definition.class) == voidptr(staged) || voidptr(definition.class) == voidptr(target)
		|| definition.storage.len == 0
}

// A copied class's public slot list can refer to another class's canonical
// definitions. Copy those values without retargeting their private backing.
fn (vm &VM) goops_prepare_class_copy_definitions(mut staged GoopsClass, target &GoopsClass) ! {
	return vm.goops_store_effective_definitions(mut staged, staged.definitions, target)
}

fn (vm &VM) goops_store_effective_definitions(mut class GoopsClass, values []Value, copy_target &GoopsClass) ! {
	mut slots := []GoopsSlot{cap: values.len}
	for value in values {
		definition := vm.checked_goops_slot_definition(value)!
		if isnil(copy_target) || goops_class_copy_owns_definition(definition, class, copy_target) {
			vm.goops_require_mutation(definition.allocation_owner)!
		} else if !vm.goops_retains_owner(class.allocation_owner, definition.allocation_owner) {
			return failure('class dependency crosses an arena boundary')
		}
		slot := definition.slot
		if slot.metadata.name.tag != .symbol {
			return failure('effective slot needs a symbol name')
		}
		for prior in slots {
			if prior.name == slot.name { return failure('duplicate effective slot ${slot.name}') }
		}
		slots << *slot
	}
	// All definitions are checked before the first retarget. No callback runs
	// between this preflight and publication, so a later invalid target cannot
	// leave an earlier definition pointing at unpublished storage.
	// Retarget canonical definitions only after the entire storage is allocated.
	// Every handle retains that exact array, so later class layout replacement
	// cannot leave an escaped getter or slot handle pointing at reclaimed storage.
	for i, value in values {
		mut definition := value.goops_slot_pointer()
		if !isnil(copy_target) && !goops_class_copy_owns_definition(definition, class, copy_target) {
			continue
		}
		definition.slot = unsafe { &slots[i] }
		definition.class = if isnil(copy_target) { &class } else { copy_target }
		definition.storage = slots
	}
	class.slots = slots
	class.definitions = values
	class.call_slot = goops_slot_index(class, 'procedure')
	if goops_cpl_rank(class, vm.goops.applicable_struct) < 0 { class.call_slot = -1 }
	class.has_init_thunks = false
	for i in 0 .. class.slots.len {
		mut slot := &class.slots[i]
		slot.read_only = vm.goops_slot_kind_flag(values[i], '<read-only-slot>')
		slot.hidden = vm.goops_slot_kind_flag(values[i], '<hidden-slot>')
		slot.protected = vm.goops_slot_kind_flag(values[i], '<protected-slot>')
		slot.opaque = vm.goops_slot_kind_flag(values[i], '<opaque-slot>')
		if !slot.class_allocated {
			slot.has_init_value = false
			slot.has_init_thunk = slot.metadata.init_thunk.is_true()
			if slot.has_init_thunk && slot.metadata.init_thunk.tag == .procedure {
				p := slot.metadata.init_thunk.procedure_pointer()
				f := p.function
				if p.mode == .closure && !isnil(f) && isnil(f.code) && f.params == 0 && f.instructions.len == 2 && f.constants.len == 1 && f.instructions[0].op == .constant && f.instructions[1].op == .ret && eqv(f.constants[0], slot.init_value) {
					slot.has_init_value = true
					slot.has_init_thunk = false
				}
			}
			if slot.has_init_thunk || slot.virtual { class.has_init_thunks = true }
		}
	}
	class.representation = vm.goops_representation(class)
}

fn (vm &VM) goops_slot_kind_flag(value Value, name string) bool {
	wanted := vm.goops.protocol_classes[name] or { return false }
	definition := value.goops_slot_pointer()
	actual := if isnil(definition.type_class) { vm.goops.slot_class } else { definition.type_class }
	return goops_cpl_rank(actual, wanted) >= 0
}

fn (vm &VM) goops_representation(class &GoopsClass) GoopsRepresentation {
	if goops_cpl_rank(class, vm.goops.meta) >= 0 { return .class }
	if goops_cpl_rank(class, vm.goops.slot_class) >= 0 { return .slot }
	if goops_cpl_rank(class, vm.goops.accessor_class) >= 0 { return .accessor }
	if goops_cpl_rank(class, vm.goops.generic_setter_class) >= 0 { return .generic_setter }
	if goops_cpl_rank(class, vm.goops.generic_class) >= 0 { return .generic }
	if goops_cpl_rank(class, vm.goops.method_class) >= 0 { return .method }
	return .object
}

fn goops_allocate_native(mut vm VM, args []Value) !Value {
	check_arity('allocate-instance', args.len, 2, 2)!
	return vm.goops_allocate_object(vm.checked_goops_class(args[0])!)
}

fn goops_std_cpl_native(mut vm VM, args []Value) !Value {
	check_arity('compute-std-cpl', args.len, 1, 1)!
	class := vm.checked_goops_class(args[0])!
	for parent in class.supers {
		if voidptr(parent) == voidptr(class) || goops_cpl_rank(parent, class) >= 0 {
			return failure('circular class inheritance')
		}
	}
	mut result := []&GoopsClass{cap: 1 + class.supers.len * 3}
	result << class
	result << goops_merge_cpl(class.supers)!
	return goops_class_list(result)
}

fn goops_std_slots_native(mut vm VM, args []Value) !Value {
	check_arity('compute-slots', args.len, 1, 1)!
	class := vm.checked_goops_class(args[0])!
	mut values := []Value{}
	mut names := []string{}
	for ancestor_index := class.cpl.len - 1; ancestor_index >= 0; ancestor_index-- {
		ancestor := class.cpl[ancestor_index]
		for definition in ancestor.direct_definitions {
			slot := vm.checked_goops_slot(definition)!
			name := slot.metadata.name
			if name.tag != .symbol { return failure('slot name must be a symbol') }
			index := names.index(name.text())
			if index < 0 {
				names << name.text()
				values << definition
			} else {
				container_store_validated(mut values, index, definition)
			}
		}
	}
	return list(values)
}

fn goops_direct_initargs_native(mut vm VM, args []Value) !Value {
	check_arity('compute-direct-slot-definition-initargs', args.len, 2, 2)!
	vm.checked_goops_class(args[0])!
	if args[1].tag == .symbol { return list([keyword('name')!, args[1]]) }
	if args[1].tag != .pair { return failure('slot specification must be a symbol or a list') }
	pair := args[1].pair_pointer()
	if pair.car.tag != .symbol { return failure('slot name must be a symbol') }
	_ = goops_option_list_length(pair.cdr)!
	mut options := copy_list(pair.cdr)!
	thunk := goops_option_value(options, 'init-thunk', boolean(false))
	value := goops_option_value(options, 'init-value', vm.goops.unbound)
	if !thunk.is_true() && !vm.goops_unbound(value) {
		options = cons(keyword('init-thunk')!, cons(goops_constant_initializer(vm, value), options))
	}
	return cons(keyword('name')!, cons(pair.car, options))
}

fn goops_get_keyword_native(mut _vm VM, args []Value) !Value {
	check_arity('get-keyword', args.len, 2, 3)!
	if args[0].tag != .keyword { return failure('get-keyword needs a keyword') }
	_ = goops_option_list_length(args[1])!
	return goops_option_value(args[1], args[0].text(), if args.len == 3 {
		args[2]
	} else {
		boolean(false)
	})
}

fn goops_unbound_native(mut vm VM, args []Value) !Value {
	check_arity('unbound?', args.len, 1, 1)!
	return boolean(vm.goops_unbound(args[0]))
}

fn goops_validate_initargs_native(mut _vm VM, args []Value) !Value {
	check_arity('validate-initargs', args.len, 1, 1)!
	_ = goops_option_list_length(args[0])!
	return args[0]
}

fn goops_configure_slot_native(mut vm VM, args []Value) !Value {
	check_arity('configure-slot', args.len, 2, 2)!
	mut d := vm.checked_goops_slot_definition(args[0])!
	vm.goops_require_mutation(d.allocation_owner)!
	_ = goops_option_list_length(args[1])!
	mut slot := d.slot
	id := goops_option_value(args[1], '%native-field', boolean(false))
	if id.is_true() {
		n := id.as_integer()!
		if n <= 0 || n > int(GoopsNativeField.method_source) {
			return failure('invalid native slot field')
		}
		slot.native_field = unsafe { GoopsNativeField(n) }
	}
	d.options = args[1]
	slot.metadata.options = args[1]
	vm.goops_check_init_thunk(slot.metadata.init_thunk)!
	return args[0]
}

fn goops_goops_error_native(mut _vm VM, args []Value) !Value {
	check_arity('goops-error', args.len, 1, -1)!
	mut message := if args[0].tag == .string { args[0].text() } else { write(args[0])! }
	for value in args[1..] { message += ' ' + write(value)! }
	return failure(message)
}
