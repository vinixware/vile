module scheme

fn (vm &VM) goops_direct_slot(value Value) !GoopsSlot {
	if value.tag != .pair { return failure('class slot definition must be a list') }
	_ = value.list_length()!
	pair := value.pair_pointer()
	if pair.car.tag != .symbol { return failure('class slot name must be a symbol') }
	mut slot := GoopsSlot{ name: pair.car.text(), init_value: vm.goops.unbound, getter: boolean(false), setter: boolean(false), accessor: boolean(false) }
	mut form := Value{ tag: .uninitialized }
	mut has_form := false
	mut has_allocation := false
	mut options := pair.cdr
	for options.tag == .pair {
		option := options.pair_pointer()
		if option.car.tag != .keyword { return failure('class slot option must be a keyword') }
		if option.cdr.tag != .pair { return failure('class slot option needs a value') }
		argument := option.cdr.pair_pointer()
		match option.car.text() {
			'allocation' {
				if has_allocation { return failure('duplicate slot allocation option') }
				if argument.car.tag != .keyword {
					return failure('slot allocation must be a keyword')
				}
				match argument.car.text() {
					'instance' {}
					'class' { slot.class_allocated = true }
					'virtual' { slot.virtual = true }
					'each-subclass' {
						slot.class_allocated = true
						slot.each_subclass = true
					}
					else { return failure('unsupported slot allocation ${argument.car.text()}') }
				}
				has_allocation = true
			}
			'init-keyword' {
				if argument.car.tag != .keyword {
					return failure('slot init-keyword must be a keyword')
				}
				if slot.has_init_keyword { return failure('duplicate slot init-keyword option') }
				slot.init_keyword = argument.car.text()
				slot.has_init_keyword = true
			}
			'init-value' {
				if slot.has_init_value { return failure('duplicate slot init-value option') }
				slot.init_value = argument.car
				slot.has_init_value = true
			}
			'init-form' {
				if has_form { return failure('duplicate slot init-form option') }
				form = argument.car
				has_form = true
			}
			'init-thunk' {
				if slot.has_init_thunk { return failure('duplicate slot init-thunk option') }
				if !argument.car.is_callable() {
					return failure('slot init-thunk must be a procedure')
				}
				slot.init_thunk = argument.car
				slot.has_init_thunk = true
			}
			'slot-ref' {
				if slot.has_virtual_getter {
					return failure('duplicate virtual slot getter')
				}
				slot.virtual_getter = argument.car
				slot.has_virtual_getter = true
			}
			'slot-set!' {
				if slot.has_virtual_setter {
					return failure('duplicate virtual slot setter')
				}
				slot.virtual_setter = argument.car
				slot.has_virtual_setter = true
			}
			'getter', 'setter', 'accessor' {
				if !argument.car.is_callable() {
					return failure('slot ${option.car.text()} must be a generic function')
				}
				match option.car.text() {
					'getter' {
						if slot.getter.is_true() {
							return failure('duplicate slot getter')
						}
						slot.getter = argument.car
					}
					'setter' {
						if slot.setter.is_true() {
							return failure('duplicate slot setter')
						}
						slot.setter = argument.car
					}
					else {
						if slot.accessor.is_true() {
							return failure('duplicate slot accessor')
						}
						slot.accessor = argument.car
					}
				}
			}
			else { return failure('unsupported class slot option ${option.car.text()}') }
		}
		options = argument.cdr
	}
	if options.tag != .nil { return failure('improper class slot definition') }
	mut thunk := if slot.has_init_thunk { slot.init_thunk } else { boolean(false) }
	mut options_copy := copy_list(pair.cdr)!
	if !slot.has_init_thunk && slot.has_init_value {
		thunk = goops_constant_initializer(vm, slot.init_value)
		options_copy = cons(keyword('init-thunk')!, cons(thunk, options_copy))
	}
	slot.metadata = &GoopsSlotMetadata{
		name:          pair.car
		options:       cons(keyword('name')!, cons(pair.car, options_copy))
		init_form:     form
		has_init_form: has_form
		init_thunk:    thunk
		allocation:    keyword(if slot.virtual {
			'virtual'
		} else if slot.each_subclass {
			'each-subclass'
		} else if slot.class_allocated {
			'class'
		} else {
			'instance'
		})!
		init_keyword:  if slot.has_init_keyword {
			keyword(slot.init_keyword)!
		} else {
			boolean(false)
		}
	}
	return slot
}

fn goops_slot_index(class &GoopsClass, name string) int {
	for index, slot in class.slots {
		if slot.name == name { return index }
	}
	return -1
}

fn (mut vm VM) goops_shared_slot_cell(slot GoopsSlot) !&Value {
	mut initial := Value{ tag: .uninitialized }
	if slot.has_init_thunk {
		initial = vm.call(slot.init_thunk, []Value{})!
	} else if slot.has_init_value {
		initial = slot.init_value
	}
	if initial.tag == .multiple { return failure('slot initializer requires one value') }
	cell := unsafe { &Value(vcalloc(int(sizeof(Value)))) }
	unsafe { *cell = initial }
	return cell
}

fn goops_make_class_native(mut vm VM, args []Value) !Value {
	check_arity('make-class', args.len, 2, -1)!
	if (args.len - 2) % 2 != 0 { return failure('make-class options need keyword/value pairs') }
	mut name_value := vm.goops.unbound
	for index := 2; index < args.len; index += 2 {
		if args[index].tag != .keyword { return failure('make-class option must be a keyword') }
		match args[index].text() {
			'name' {
				if args[index + 1].tag != .symbol { return failure('class name must be a symbol') }
				name_value = args[index + 1]
			}
			else { return failure('unsupported make-class option ${args[index].text()}') }
		}
	}
	return vm.goops_construct_class(args[0], args[1], name_value, true)
}

fn (mut vm VM) goops_construct_class(supers_value Value, slots_value Value, supplied_name Value, include_object bool) !Value {
	name_value := supplied_name
	name := if vm.goops_unbound(name_value) {
		'<anonymous>'
	} else if name_value.tag == .symbol {
		name_value.text()
	} else {
		write(name_value)!
	}
	owner := v_arena_current()
	mut supers := []&GoopsClass{cap: supers_value.list_length()! + 1}
	mut cursor := supers_value
	mut has_object := false
	for cursor.tag == .pair {
		pair := cursor.pair_pointer()
		super := vm.goops_retained_class(owner, pair.car)!
		for ancestor in super.cpl {
			if voidptr(ancestor) == voidptr(vm.goops.object) { has_object = true }
		}
		supers << super
		cursor = pair.cdr
	}
	if include_object && !has_object { supers << vm.goops.object }
	slot_count := slots_value.list_length()!
	mut direct := []GoopsSlot{cap: slot_count}
	mut definitions := value_storage(slot_count)
	cursor = slots_value
	for cursor.tag == .pair {
		pair := cursor.pair_pointer()
		prebuilt := pair.car.tag == .goops_slot
		mut slot := if prebuilt {
			vm.goops_materialize_slot(pair.car, owner)!
		} else if !include_object && pair.car.tag == .symbol {
			vm.goops_direct_slot(cons(pair.car, nil_value()))!
		} else {
			vm.goops_direct_slot(pair.car)!
		}
		if prebuilt { container_store_validated(mut definitions, direct.len, pair.car) }
		if slot.virtual {
			if !slot.virtual_getter.is_callable() || !slot.virtual_setter.is_callable() {
				return failure('virtual slot needs #:slot-ref and #:slot-set! procedures')
			}
			vm.check_callable_owner(slot.virtual_getter)!
			vm.check_callable_owner(slot.virtual_setter)!
		} else {
			slot.virtual_getter = Value{}
			slot.virtual_setter = Value{}
		}
		if slot.getter.is_true() { vm.checked_goops_generic(slot.getter)! }
		if slot.setter.is_true() { vm.checked_goops_generic(slot.setter)! }
		if slot.accessor.is_true() { vm.goops_checked_slot_accessor(slot.accessor)! }
		for existing in direct {
			if existing.name == slot.name { return failure('duplicate direct slot ${slot.name}') }
		}
		if slot.class_allocated && !slot.each_subclass {
			slot.shared = vm.goops_shared_slot_cell(slot)!
		}
		direct << slot
		cursor = pair.cdr
	}
	mut class := goops_new_class(vm.owner, name, name_value, supers, vm.goops.meta)!
	class.direct_slots = direct
	class.direct_definitions = definitions
	mut capacity := direct.len
	for ancestor in class.cpl[1..] { capacity += ancestor.direct_slots.len }
	mut slots := []GoopsSlot{cap: capacity}
	// Guile lays out inherited slots from the least specific class first.
	// A more specific definition replaces metadata at that slot's index.
	for ancestor_index := class.cpl.len - 1; ancestor_index >= 0; ancestor_index-- {
		ancestor := class.cpl[ancestor_index]
		for slot in ancestor.direct_slots {
			mut found_index := -1
			for index, previous in slots {
				if previous.name == slot.name {
					found_index = index
					break
				}
			}
			if found_index >= 0 {
				slots[found_index] = slot
			} else {
				slots << slot
			}
		}
	}
	class.slots = slots
	for index, slot in slots {
		if slot.each_subclass {
			// Every class, including the defining class, owns one cell. Direct
			// metadata keeps no cell so a later subclass cannot inherit this one.
			class.slots[index].shared = vm.goops_shared_slot_cell(slot)!
		}
		if !slot.class_allocated && !slot.virtual {
			class.slots[index].instance_index = class.instance_fields
			class.instance_fields++
		}
		if (slot.virtual && (slot.has_init_keyword || slot.has_init_value || slot.has_init_thunk))
			|| (!slot.class_allocated && slot.has_init_thunk) {
			class.has_init_thunks = true
		}
	}
	for ancestor in class.cpl {
		if voidptr(ancestor) == voidptr(vm.goops.applicable_struct) {
			class.call_slot = goops_slot_index(class, 'procedure')
			if class.call_slot < 0 { return failure('applicable class has no procedure slot') }
			break
		}
	}
	for slot in direct {
		if slot.getter.is_true() {
			vm.goops_add_slot_method(slot.getter, class, slot.metadata.name, false)!
		}
		if slot.setter.is_true() {
			vm.goops_add_slot_method(slot.setter, class, slot.metadata.name, true)!
		}
		if slot.accessor.is_true() {
			getter, setter := vm.goops_checked_slot_accessor(slot.accessor)!
			vm.goops_add_slot_method(if slot.accessor.procedure_pointer().mode in [
				.goops_accessor,
				.goops_generic_setter,
			] {
				slot.accessor
			} else {
				getter
			}, class, slot.metadata.name, false)!
			vm.goops_add_slot_method(setter, class, slot.metadata.name, true)!
		}
	}
	vm.install_goops_slot_definitions(mut class)
	return goops_class_value(class)
}

@[inline]
fn goops_field_offset() int {
	width := int(sizeof(Value))
	return ((int(sizeof(GoopsInstance)) + width - 1) / width) * width
}

fn (vm &VM) checked_goops_instance(value Value) !&GoopsInstance {
	if value.goops_kind() != .goops_instance { return failure('expected a GOOPS instance') }
	instance := value.goops_instance_pointer()
	if voidptr(instance.class.owner) != voidptr(vm.owner) {
		return failure('instance belongs to another VM')
	}
	return instance
}

@[inline]
fn (mut vm VM) goops_instance_target(value Value) !Value {
	instance := vm.checked_goops_instance(value)!
	index := instance.class.call_slot
	if index < 0 { return failure('attempt to call a goops_instance') }
	slot := &instance.class.slots[index]
	target := if slot.virtual {
		vm.goops_slot_read(value, slot.name)!
	} else if slot.class_allocated {
		unsafe { *slot.shared }
	} else if slot.native_field != .none {
		vm.goops_native_slot_read(value, slot.native_field)!
	} else {
		unsafe { instance.fields[slot.instance_index] }
	}
	if vm.goops_unbound(target) {
		return failure('applicable instance has an unbound procedure slot')
	}
	return target
}

@[inline]
fn goops_call_redirects(value Value) bool {
	return value.goops_kind() == .goops_instance || (value.tag == .procedure
		&& value.procedure_pointer().mode in [.with_setter, .goops_generic_setter, .goops_accessor])
}

fn (mut vm VM) goops_call_redirect(value Value) !Value {
	if value.goops_kind() == .goops_instance { return vm.goops_instance_target(value) }
	vm.check_callable_owner(value)!
	return value.procedure_pointer().env.slots[0]
}

// Follow applicable instances and their procedure-with-setter wrappers without
// adding an interpreter frame or an argument copy. Floyd's walk rejects cycles
// through either kind of forwarding object.
fn (mut vm VM) goops_resolve_callable(value Value) !Value {
	mut slow := value
	mut fast := value
	for goops_call_redirects(slow) {
		slow = vm.goops_call_redirect(slow)!
		for _ in 0 .. 2 {
			if !goops_call_redirects(fast) { break }
			fast = vm.goops_call_redirect(fast)!
		}
		if goops_call_redirects(slow) && goops_call_redirects(fast)
			&& slow.tag == fast.tag && slow.pointer() == fast.pointer() {
			return failure('cyclic applicable instance')
		}
	}
	return slow
}

fn goops_make_native(mut vm VM, args []Value) !Value {
	check_arity('make', args.len, 1, -1)!
	class := vm.checked_goops_class(args[0])!
	if !vm.goops_retains_owner(v_arena_current(), class.allocation_owner) {
		return failure('instance class crosses an arena boundary')
	}
	if voidptr(class) == voidptr(vm.goops.generic_class) {
		return vm.goops_make_generic(args)
	}
	if voidptr(class) == voidptr(vm.goops.generic_setter_class) || voidptr(class) == voidptr(vm.goops.accessor_class) {
		return vm.goops_make_generic_with_setter(args, voidptr(class) == voidptr(vm.goops.accessor_class))
	}
	if voidptr(class) == voidptr(vm.goops.method_class) {
		return vm.goops_make_method(args)
	}
	if voidptr(class) == voidptr(vm.goops.slot_class) {
		return vm.goops_make_slot(args)
	}
	if voidptr(class) == voidptr(vm.goops.meta) {
		return goops_make_class_object(mut vm, args)
	}
	mut constructible := false
	for ancestor in class.cpl {
		if voidptr(ancestor) == voidptr(vm.goops.object) {
			constructible = true
			break
		}
	}
	if !constructible { return failure('cannot make an instance of builtin non-object class') }
	if (args.len - 1) % 2 != 0 { return failure('make initargs need keyword/value pairs') }
	if class.instance_fields > (max_int - goops_field_offset()) / int(sizeof(Value)) {
		return failure('class has too many instance slots')
	}
	for index := 1; index < args.len; index += 2 {
		if args[index].tag != .keyword { return failure('make initarg must be a keyword') }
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
	object := payload_value(.goops_instance, instance)
	if class.has_init_thunks {
		for slot_index in 0 .. class.slots.len {
			slot := &class.slots[slot_index]
			if slot.class_allocated {
				if slot.has_init_keyword {
					for index := 1; index < args.len; index += 2 {
						if args[index].text() == slot.init_keyword {
							unsafe { *slot.shared = args[index + 1] }
						}
					}
				}
				continue
			}
			mut supplied := false
			mut value := Value{ tag: .uninitialized }
			if slot.has_init_keyword {
				for index := 1; index < args.len; index += 2 {
					if args[index].text() == slot.init_keyword {
						value = args[index + 1]
						supplied = true
					}
				}
			}
			if !supplied {
				if slot.has_init_thunk {
					value = vm.call(slot.init_thunk, []Value{})!
				} else if slot.has_init_value {
					value = slot.init_value
				}
			}
			if value.tag == .multiple { return failure('slot initializer requires one value') }
			if slot.virtual {
				if value.tag != .uninitialized { vm.goops_slot_write(object, slot.name, value)! }
			} else {
				unsafe { fields[slot.instance_index] = value }
			}
		}
	} else {
		for slot_index in 0 .. class.slots.len {
			slot := &class.slots[slot_index]
			if slot.class_allocated || slot.virtual { continue }
			unsafe {
				fields[slot.instance_index] = if slot.has_init_value {
					slot.init_value
				} else {
					Value{ tag: .uninitialized }
				}
			}
		}
		for index := 1; index < args.len; index += 2 {
			key := args[index].text()
			for slot_index in 0 .. class.slots.len {
				slot := &class.slots[slot_index]
				if slot.has_init_keyword && slot.init_keyword == key {
					if slot.class_allocated {
						unsafe { *slot.shared = args[index + 1] }
					} else {
						unsafe { fields[slot.instance_index] = args[index + 1] }
					}
					break
				}
			}
		}
	}
	return vm.register_goops_finalizer(class, object)
}

fn goops_slot_request(mut vm VM, args []Value, operation string) !(&GoopsInstance, int) {
	if args[0].goops_kind() != .goops_instance {
		if args[0].is_callable() { vm.check_callable_owner(args[0])! }
		vm.goops_class_for(args[0])!
		if args[1].tag != .symbol { return failure('${operation} needs a symbol slot name') }
		return unsafe { &GoopsInstance(nil) }, -1
	}
	instance := vm.checked_goops_instance(args[0])!
	if args[1].tag != .symbol { return failure('${operation} needs a symbol slot name') }
	index := goops_slot_index(instance.class, args[1].text())
	return instance, index
}

fn (vm &VM) goops_slot_definition(object Value, name string) !&GoopsSlot {
	class := vm.goops_class_for(object)!
	index := goops_slot_index(class, name)
	if index < 0 { return goops_missing_slot_error }
	return &class.slots[index]
}

fn (vm &VM) goops_class_slot_definition(class_value Value, name_value Value, operation string) !&GoopsSlot {
	class := vm.checked_goops_class(class_value)!
	if name_value.tag != .symbol { return failure('${operation} needs a symbol slot name') }
	name := name_value.text()
	index := goops_slot_index(class, name)
	if index < 0 || !class.slots[index].class_allocated {
		return goops_missing_slot_error
	}
	return &class.slots[index]
}

fn goops_class_slot_ref_native(mut vm VM, args []Value) !Value {
	check_arity('class-slot-ref', args.len, 2, 2)!
	slot := vm.goops_class_slot_definition(args[0], args[1], 'class-slot-ref')!
	value := unsafe { *slot.shared }
	if vm.goops_unbound(value) { return goops_unbound_slot_error }
	return value
}

fn goops_class_slot_set_native(mut vm VM, args []Value) !Value {
	check_arity('class-slot-set!', args.len, 3, 3)!
	slot := vm.goops_class_slot_definition(args[0], args[1], 'class-slot-set!')!
	unsafe { *slot.shared = args[2] }
	return unspecified()
}

fn (mut vm VM) goops_slot_read(object Value, name string) !Value {
	slot := vm.goops_slot_definition(object, name)!
	return vm.goops_slot_read_resolved(object, slot)
}

fn (mut vm VM) goops_slot_read_resolved(object Value, slot &GoopsSlot) !Value {
	value := if slot.virtual {
		vm.call_small(slot.virtual_getter, object, Value{}, 1)!
	} else if slot.class_allocated {
		unsafe { *slot.shared }
	} else if slot.native_field != .none {
		vm.goops_native_slot_read(object, slot.native_field)!
	} else {
		unsafe { *vm.goops_field_pointer(object, slot.instance_index)! }
	}
	if vm.goops_unbound(value) { return goops_unbound_slot_error }
	return value
}

fn (mut vm VM) goops_slot_write(object Value, name string, value Value) !Value {
	slot := vm.goops_slot_definition(object, name)!
	return vm.goops_slot_write_resolved(object, slot, value)
}

fn (mut vm VM) goops_slot_write_resolved(object Value, slot &GoopsSlot, value Value) !Value {
	goops_check_slot_value(value)!
	return vm.goops_slot_write_validated(object, slot, value)
}

@[inline]
fn goops_check_slot_value(value Value) ! {
	if value.tag == .multiple { return failure('slot value requires one value') }
}

// Callers validate the value before invoking a virtual callback or changing a
// shared cell. Internal dispatch can then reuse this store without rechecking.
fn (mut vm VM) goops_slot_write_validated(object Value, slot &GoopsSlot, value Value) !Value {
	if slot.virtual {
		return vm.call_small(slot.virtual_setter, object, value, 2)
	} else if slot.class_allocated {
		unsafe { *slot.shared = value }
	} else if slot.native_field != .none {
		return vm.goops_native_slot_write(object, slot.native_field, value, true)
	} else {
		field := vm.goops_field_pointer(object, slot.instance_index)!
		unsafe { *field = value }
	}
	return value
}

fn goops_slot_bound_native(mut vm VM, args []Value) !Value {
	check_arity('slot-bound?', args.len, 2, 2)!
	instance, index := goops_slot_request(mut vm, args, 'slot-bound?')!
	if index < 0 { return failure('missing slot ${args[1].text()}') }
	slot := &instance.class.slots[index]
	if slot.virtual {
		return boolean(!vm.goops_unbound(vm.call_small(slot.virtual_getter, args[0], Value{}, 1)!))
	}
	return boolean(if slot.class_allocated {
		!vm.goops_unbound(unsafe { *slot.shared })
	} else {
		!vm.goops_unbound(unsafe { instance.fields[slot.instance_index] })
	})
}

fn goops_slot_exists_native(mut vm VM, args []Value) !Value {
	check_arity('slot-exists?', args.len, 2, 2)!
	class := vm.goops_class_for(args[0])!
	if args[1].tag != .symbol { return failure('slot-exists? needs a symbol slot name') }
	return boolean(goops_slot_index(class, args[1].text()) >= 0)
}
