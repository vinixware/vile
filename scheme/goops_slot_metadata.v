module scheme

@[heap]
struct GoopsSlotMetadata {
mut:
	allocation    Value
	init_keyword  Value
	name          Value
	options       Value
	init_form     Value
	has_init_form bool
	init_thunk    Value
}

@[heap]
struct GoopsSlotDefinition {
	owner            &Owner
	allocation_owner voidptr = v_arena_current()
mut:
	accessor_generation u64
	class          &GoopsClass
	type_class     &GoopsClass = unsafe { nil }
	layout_version u64         = 1
	migrating      bool
	migration_copy bool
	slot           &GoopsSlot
	options        Value
	fields         []Value
	storage        []GoopsSlot
}

fn (value Value) goops_slot_pointer() &GoopsSlotDefinition {
	return unsafe { &GoopsSlotDefinition(value.pointer()) }
}

fn (vm &VM) checked_goops_slot_definition(value Value) !&GoopsSlotDefinition {
	if value.tag != .goops_slot { return failure('expected a slot definition') }
	definition := value.goops_slot_pointer()
	if voidptr(definition.owner) != voidptr(vm.owner) {
		return failure('slot belongs to another VM')
	}
	return definition
}

// Reading a definition may borrow an ancestor's storage. Rebuilding or retargeting
// its metadata requires the same mutation domain as ordinary slot-set!.
fn (vm &VM) checked_goops_slot_mutation(value Value) !&GoopsSlotDefinition {
	definition := vm.checked_goops_slot_definition(value)!
	vm.goops_require_mutation(definition.allocation_owner)!
	return definition
}

fn (vm &VM) goops_retained_slot(owner voidptr, value Value) !&GoopsSlotDefinition {
	definition := vm.checked_goops_slot_definition(value)!
	vm.goops_require_retention(owner, definition.allocation_owner)!
	return definition
}

fn (vm &VM) checked_goops_slot(value Value) !&GoopsSlot {
	return vm.checked_goops_slot_definition(value)!.slot
}

fn (vm &VM) goops_unbound(value Value) bool {
	return value.tag == .uninitialized || (value.tag == .pair && value.pointer() == vm.goops.unbound.pointer())
}

fn goops_constant_initializer(vm &VM, value Value) Value {
	function := &Function{
		code:         unsafe { nil }
		params:       0
		slot_count:   0
		constants:    [value]
		instructions: [
			bridge_instruction(.constant, 0, 0),
			bridge_instruction(.ret, 0, 0),
		]
	}
	return procedure_value(&Procedure{ owner: vm.owner, mode: .closure, name: 'slot initializer', function: function })
}

fn (vm &VM) install_goops_slot_definitions(mut class GoopsClass) {
	mut direct := if class.direct_definitions.len == class.direct_slots.len {
		class.direct_definitions
	} else {
		value_storage(class.direct_slots.len)
	}
	for i in 0 .. class.direct_slots.len {
		if direct[i].tag == .goops_slot { continue }
		container_store_validated(mut direct, i, payload_value(.goops_slot, &GoopsSlotDefinition{ owner: vm.owner, class: class, slot: &class.direct_slots[i], options: class.direct_slots[i].metadata.options }))
	}
	mut effective := value_storage(class.slots.len)
	for i in 0 .. class.slots.len {
		container_store_validated(mut effective, i, payload_value(.goops_slot, &GoopsSlotDefinition{ owner: vm.owner, class: class, slot: &class.slots[i], options: copy_list(class.slots[i].metadata.options) or { panic(err) } }))
	}
	class.direct_definitions = direct
	class.definitions = effective
}

fn goops_definition_list(definitions []Value) Value {
	mut result := nil_value()
	for i := definitions.len - 1; i >= 0; i-- { result = cons(definitions[i], result) }
	return result
}

fn goops_class_direct_slots_native(mut vm VM, args []Value) !Value {
	check_arity('class-direct-slots', args.len, 1, 1)!
	return goops_definition_list(vm.checked_goops_class(args[0])!.direct_definitions)
}

fn goops_class_slots_native(mut vm VM, args []Value) !Value {
	check_arity('class-slots', args.len, 1, 1)!
	return goops_definition_list(vm.checked_goops_class(args[0])!.definitions)
}

fn goops_class_slot_definition_native(mut vm VM, args []Value) !Value {
	check_arity('class-slot-definition', args.len, 2, 2)!
	class := vm.checked_goops_class(args[0])!
	if args[1].tag != .symbol { return failure('class-slot-definition needs a symbol slot name') }
	index := goops_slot_index(class, args[1].text())
	return if index < 0 { boolean(false) } else { class.definitions[index] }
}

fn goops_slot_name_native(mut vm VM, args []Value) !Value {
	check_arity('slot-definition-name', args.len, 1, 1)!
	return vm.checked_goops_slot(args[0])!.metadata.name
}

fn goops_slot_options_native(mut vm VM, args []Value) !Value {
	check_arity('slot-definition-options', args.len, 1, 1)!
	return vm.checked_goops_slot_definition(args[0])!.options
}

fn goops_slot_allocation_native(mut vm VM, args []Value) !Value {
	check_arity('slot-definition-allocation', args.len, 1, 1)!
	slot := vm.checked_goops_slot(args[0])!
	return slot.metadata.allocation
}

fn goops_slot_getter_native(mut vm VM, args []Value) !Value {
	check_arity('slot-definition-getter', args.len, 1, 1)!
	return vm.checked_goops_slot(args[0])!.getter
}

fn goops_slot_setter_native(mut vm VM, args []Value) !Value {
	check_arity('slot-definition-setter', args.len, 1, 1)!
	return vm.checked_goops_slot(args[0])!.setter
}

fn goops_slot_accessor_native(mut vm VM, args []Value) !Value {
	check_arity('slot-definition-accessor', args.len, 1, 1)!
	return vm.checked_goops_slot(args[0])!.accessor
}

fn goops_slot_init_value_native(mut vm VM, args []Value) !Value {
	check_arity('slot-definition-init-value', args.len, 1, 1)!
	slot := vm.checked_goops_slot(args[0])!
	return slot.init_value
}

fn goops_slot_init_form_native(mut vm VM, args []Value) !Value {
	check_arity('slot-definition-init-form', args.len, 1, 1)!
	metadata := vm.checked_goops_slot(args[0])!.metadata
	return if metadata.has_init_form { metadata.init_form } else { vm.goops.unbound }
}

fn goops_slot_init_thunk_native(mut vm VM, args []Value) !Value {
	check_arity('slot-definition-init-thunk', args.len, 1, 1)!
	return vm.checked_goops_slot(args[0])!.metadata.init_thunk
}

fn goops_slot_init_keyword_native(mut vm VM, args []Value) !Value {
	check_arity('slot-definition-init-keyword', args.len, 1, 1)!
	slot := vm.checked_goops_slot(args[0])!
	return slot.metadata.init_keyword
}

fn goops_slot_init_function_native(mut vm VM, args []Value) !Value {
	check_arity('slot-init-function', args.len, 2, 2)!
	class := vm.checked_goops_class(args[0])!
	if args[1].tag != .symbol { return failure('slot-init-function needs a symbol slot name') }
	index := goops_slot_index(class, args[1].text())
	if index < 0 { return failure('slot not found ${args[1].text()}') }
	return class.slots[index].metadata.init_thunk
}
