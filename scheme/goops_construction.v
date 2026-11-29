module scheme

// Constructor options are validated once. GOOPS uses the first occurrence of
// each keyword; retaining the whole list also preserves extension metadata.
fn goops_check_initargs(args []Value, name string) ! {
	if args.len % 2 != 0 { return failure('${name} initargs need keyword/value pairs') }
	for i := 0; i < args.len; i += 2 {
		if args[i].tag != .keyword { return failure('${name} initarg must be a keyword') }
	}
}

fn goops_find_initarg(args []Value, key string) ?Value {
	for i := 0; i < args.len; i += 2 {
		if args[i].text() == key { return args[i + 1] }
	}
	return none
}

fn goops_initarg(args []Value, key string, fallback Value) Value {
	return goops_find_initarg(args, key) or { fallback }
}

fn (vm &VM) goops_check_init_thunk(thunk Value) ! {
	if !thunk.is_true() { return }
	if !thunk.is_callable() { return failure('slot init-thunk must be a procedure or #f') }
	vm.check_callable_owner(thunk)!
	if thunk.tag == .procedure {
		p := thunk.procedure_pointer()
		if p.mode in [.closure, .closure_star] && p.function.params != 0 {
			return failure('slot init-thunk must accept zero arguments')
		}
		if p.mode == .case_lambda { _ = p.select_case_clause(0)! }
	}
}

fn (vm &VM) goops_make_slot(args []Value) !Value {
	options := args[1..]
	goops_check_initargs(options, 'slot')!
	name := goops_initarg(options, 'name', vm.goops.unbound)
	allocation := goops_find_initarg(options, 'allocation') or { keyword('instance')! }
	init_keyword := goops_initarg(options, 'init-keyword', boolean(false))
	init_value := goops_initarg(options, 'init-value', vm.goops.unbound)
	init_form := goops_initarg(options, 'init-form', vm.goops.unbound)
	thunk := goops_initarg(options, 'init-thunk', boolean(false))
	vm.goops_check_init_thunk(thunk)!
	slot := &GoopsSlot{
		name:             if name.tag == .symbol { name.text() } else { '<anonymous>' }
		metadata:         &GoopsSlotMetadata{
			name:          name
			allocation:    allocation
			init_keyword:  init_keyword
			options:       list(options)
			init_form:     init_form
			has_init_form: !vm.goops_unbound(init_form)
			init_thunk:    thunk
		}
		init_value:       init_value
		has_init_value:   !vm.goops_unbound(init_value)
		init_thunk:       thunk
		has_init_thunk:   thunk.is_true()
		init_keyword:     if init_keyword.tag == .keyword { init_keyword.text() } else { '' }
		has_init_keyword: init_keyword.tag == .keyword
		getter:           goops_initarg(options, 'getter', boolean(false))
		setter:           goops_initarg(options, 'setter', boolean(false))
		accessor:         goops_initarg(options, 'accessor', boolean(false))
	}
	return payload_value(.goops_slot, &GoopsSlotDefinition{
		owner:   vm.owner
		class:   vm.goops.slot_class
		slot:    slot
		options: slot.metadata.options
	})
}

// Materialize layout state from a prebuilt definition without changing the
// source object. In particular, a shared cell belongs to the new class, and a
// raw <slot> with only init-value has no instance initializer thunk.
fn (vm &VM) goops_materialize_slot(value Value, owner voidptr) !GoopsSlot {
	original := vm.goops_retained_slot(owner, value)!.slot
	if original.metadata.name.tag != .symbol { return failure('class slot name must be a symbol') }
	allocation := original.metadata.allocation
	if allocation.tag != .keyword { return failure('slot allocation must be a keyword') }
	mut slot := GoopsSlot{ ...*original, shared: unsafe { nil }, instance_index: -1, class_allocated: false, each_subclass: false, virtual: false }
	match allocation.text() {
		'instance' {}
		'class' { slot.class_allocated = true }
		'each-subclass' {
			slot.class_allocated = true
			slot.each_subclass = true
		}
		'virtual' { slot.virtual = true }
		else { return failure('unsupported slot allocation ${allocation.text()}') }
	}
	slot.init_thunk = original.metadata.init_thunk
	slot.has_init_thunk = slot.init_thunk.is_true()
	if !slot.class_allocated && !slot.has_init_thunk { slot.has_init_value = false }
	if slot.virtual {
		options := value.goops_slot_pointer().options
		count := options.list_length()!
		if count % 2 != 0 { return failure('slot options need keyword/value pairs') }
		mut cursor := options
		mut has_getter := false
		mut has_setter := false
		for cursor.tag == .pair {
			pair := cursor.pair_pointer()
			argument := pair.cdr.pair_pointer()
			if pair.car.tag != .keyword { return failure('slot option must be a keyword') }
			if pair.car.text() == 'slot-ref' && !has_getter {
				slot.virtual_getter = argument.car
				has_getter = true
			} else if pair.car.text() == 'slot-set!' && !has_setter {
				slot.virtual_setter = argument.car
				has_setter = true
			}
			cursor = argument.cdr
		}
	}
	return slot
}

fn goops_make_class_object(mut vm VM, args []Value) !Value {
	options := args[1..]
	goops_check_initargs(options, 'class')!
	name := goops_find_initarg(options, 'name') or { text_value(.symbol, '???') }
	return vm.goops_construct_class(goops_initarg(options, 'dsupers', nil_value()),
		goops_initarg(options, 'slots', nil_value()),
		name, false)
}
