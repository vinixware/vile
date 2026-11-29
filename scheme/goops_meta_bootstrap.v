module scheme

struct GoopsFieldSpec {
	name        string
	field       GoopsNativeField
	key         string
	initial     Value
	has_initial bool
}

fn (mut vm VM) goops_add_meta_field(mut class GoopsClass, spec GoopsFieldSpec) {
	name := text_value(.symbol, spec.name)
	mut options := cons(keyword('name') or { panic(err) }, cons(name,
		cons(keyword('%native-field') or { panic(err) }, cons(integer(int(spec.field)), nil_value()))))
	if spec.key != '' {
		options = cons(keyword('init-keyword') or { panic(err) }, cons(keyword(spec.key) or { panic(err) }, options))
	}
	thunk := if spec.has_initial {
		goops_constant_initializer(vm, spec.initial)
	} else {
		boolean(false)
	}
	if spec.has_initial {
		options = cons(keyword('init-value') or { panic(err) }, cons(spec.initial, options))
		options = cons(keyword('init-thunk') or { panic(err) }, cons(thunk, options))
	}
	slot := GoopsSlot{
		name:           spec.name
		native_field:   spec.field
		metadata:       &GoopsSlotMetadata{
			name:         name
			allocation:   keyword('instance') or { panic(err) }
			init_keyword: if spec.key == '' {
				boolean(false)
			} else {
				keyword(spec.key) or { panic(err) }
			}
			options:      options
			init_form:    vm.goops.unbound
			init_thunk:   thunk
		}
		init_value:     if spec.has_initial { spec.initial } else { vm.goops.unbound }
		has_init_value: spec.has_initial
		getter:         boolean(false)
		setter:         boolean(false)
		accessor:       boolean(false)
		raw_getter:     boolean(false)
		checked_getter: boolean(false)
		raw_setter:     boolean(false)
	}
	class.direct_slots << slot
}

fn (mut vm VM) goops_add_protocol_class(name string, supers []&GoopsClass) &GoopsClass {
	c := vm.goops.add_class(vm.owner, name, supers) or { panic(err) }
	vm.goops.protocol_classes[name] = c
	vm.bind_global(name, goops_class_value(c))
	return c
}

fn (mut vm VM) install_goops_metaobjects() {
	for c in vm.goops.classes { vm.goops.protocol_classes[c.name] = c }
	procedure_meta := vm.goops_add_protocol_class('<procedure-class>', [vm.goops.meta])
	applicable_meta := vm.goops_add_protocol_class('<applicable-struct-class>', [procedure_meta])
	setter_meta := vm.goops_add_protocol_class('<applicable-struct-with-setter-class>', [applicable_meta])
	vm.goops_add_protocol_class('<redefinable-class>', [vm.goops.meta])
	vm.goops_add_protocol_class('<accessor-method>', [vm.goops.method_class])
	foreign := vm.goops_add_protocol_class('<foreign-slot>', [vm.goops.slot_class])
	protected := vm.goops_add_protocol_class('<protected-slot>', [foreign])
	hidden := vm.goops_add_protocol_class('<hidden-slot>', [foreign])
	opaque := vm.goops_add_protocol_class('<opaque-slot>', [foreign])
	readonly := vm.goops_add_protocol_class('<read-only-slot>', [foreign])
	vm.goops_add_protocol_class('<protected-opaque-slot>', [protected, opaque])
	vm.goops_add_protocol_class('<protected-hidden-slot>', [protected, hidden])
	vm.goops_add_protocol_class('<protected-read-only-slot>', [protected, readonly])
	vm.goops_add_protocol_class('<scm-slot>', [protected])
	extended := vm.goops_add_protocol_class('<extended-generic>', [vm.goops.generic_class])
	extended_setter := vm.goops_add_protocol_class('<extended-generic-with-setter>', [
		extended,
		vm.goops.generic_setter_class,
	])
	vm.goops_add_protocol_class('<extended-accessor>', [extended_setter, vm.goops.accessor_class])
	vm.goops_add_protocol_class('<primitive-generic>', [vm.goops.by_kind[int(Kind.procedure)]])
	for mut c in vm.goops.classes {
		if c.name == '<procedure>' {
			c.meta = procedure_meta
		} else if goops_cpl_rank(c, vm.goops.generic_setter_class) >= 0 {
			c.meta = setter_meta
		} else if goops_cpl_rank(c, vm.goops.applicable_struct) >= 0 {
			c.meta = applicable_meta
		}
	}
	// These fixed bootstrap descriptors are temporary. Keep them on the stack
	// and reserve each final slot array before publishing pointers into it.
	mut meta := vm.goops.meta
	meta_fields := [
		GoopsFieldSpec{'name', .class_name, '', vm.goops.unbound, false},
		GoopsFieldSpec{'direct-supers', .class_supers, '', nil_value(), true},
		GoopsFieldSpec{'direct-slots', .class_direct_slots, '', nil_value(), true},
		GoopsFieldSpec{'direct-subclasses', .class_subclasses, '', nil_value(), true},
		GoopsFieldSpec{'direct-methods', .class_methods, '', nil_value(), true},
		GoopsFieldSpec{'cpl', .class_cpl, '', nil_value(), false},
		GoopsFieldSpec{'slots', .class_slots, '', nil_value(), true},
		GoopsFieldSpec{'nfields', .class_nfields, '', integer(0), true},
		GoopsFieldSpec{'layout', .class_layout, '', vm.goops.unbound, false},
		GoopsFieldSpec{'flags', .class_flags, '', integer(0), true},
		GoopsFieldSpec{'instance-finalizer', .class_finalizer, '', boolean(false), true},
		GoopsFieldSpec{'print', .class_printer, '', boolean(false), true},
		GoopsFieldSpec{'redefined', .class_redefined, '', boolean(false), true},
	]!
	meta.direct_slots.ensure_cap(meta.direct_slots.len + meta_fields.len)
	for index in 0 .. meta_fields.len {
		vm.goops_add_meta_field(mut meta, meta_fields[index])
	}
	mut slot_class := vm.goops.slot_class
	slot_fields := [
		GoopsFieldSpec{'name', .slot_name, 'name', vm.goops.unbound, false},
		GoopsFieldSpec{'allocation', .slot_allocation, 'allocation', keyword('instance') or { panic(err) }, true},
		GoopsFieldSpec{'init-keyword', .slot_init_keyword, 'init-keyword', boolean(false), true},
		GoopsFieldSpec{'init-form', .slot_init_form, 'init-form', vm.goops.unbound, false},
		GoopsFieldSpec{'init-value', .slot_init_value, 'init-value', vm.goops.unbound, false},
		GoopsFieldSpec{'init-thunk', .slot_init_thunk, 'init-thunk', boolean(false), true},
		GoopsFieldSpec{'options', .slot_options, '', vm.goops.unbound, false},
		GoopsFieldSpec{'getter', .slot_getter, 'getter', boolean(false), true},
		GoopsFieldSpec{'setter', .slot_setter, 'setter', boolean(false), true},
		GoopsFieldSpec{'accessor', .slot_accessor, 'accessor', boolean(false), true},
		GoopsFieldSpec{'slot-ref/raw', .slot_raw_getter, '', boolean(false), true},
		GoopsFieldSpec{'slot-ref', .slot_bound_getter, '', boolean(false), true},
		GoopsFieldSpec{'slot-set!', .slot_raw_setter, '', boolean(false), true},
		GoopsFieldSpec{'index', .slot_index, '', boolean(false), true},
		GoopsFieldSpec{'size', .slot_size, '', boolean(false), true},
	]!
	slot_class.direct_slots.ensure_cap(slot_class.direct_slots.len + slot_fields.len)
	for index in 0 .. slot_fields.len {
		vm.goops_add_meta_field(mut slot_class, slot_fields[index])
	}
	mut generic := vm.goops.generic_class
	generic_fields := [
		GoopsFieldSpec{'name', .generic_name, 'name', boolean(false), true},
		GoopsFieldSpec{'methods', .generic_methods, '', nil_value(), true},
		GoopsFieldSpec{'extended-by', .generic_extended_by, '', nil_value(), true},
		GoopsFieldSpec{'procedure', .generic_procedure, '', boolean(false), false},
	]!
	generic.direct_slots.ensure_cap(generic.direct_slots.len + generic_fields.len)
	for index in 0 .. generic_fields.len {
		vm.goops_add_meta_field(mut generic, generic_fields[index])
	}
	mut generic_setter := vm.goops.generic_setter_class
	vm.goops_add_meta_field(mut generic_setter, GoopsFieldSpec{'setter', .generic_setter, 'setter', boolean(false), true})
	mut ext := extended
	vm.goops_add_meta_field(mut ext, GoopsFieldSpec{'extends', .generic_extends, 'extends', nil_value(), true})
	mut method := vm.goops.method_class
	method_fields := [
		GoopsFieldSpec{'specializers', .method_specializers, 'specializers', nil_value(), true},
		GoopsFieldSpec{'procedure', .method_procedure, 'procedure', boolean(false), true},
		GoopsFieldSpec{'generic-function', .method_generic, 'generic-function', boolean(false), true},
		GoopsFieldSpec{'formals', .method_formals, 'formals', nil_value(), true},
		GoopsFieldSpec{'body', .method_body, 'body', nil_value(), true},
		GoopsFieldSpec{'make-procedure', .method_make_procedure, 'make-procedure', boolean(false), true},
		GoopsFieldSpec{'source', .method_source, 'source', boolean(false), true},
	]!
	method.direct_slots.ensure_cap(method.direct_slots.len + method_fields.len)
	for index in 0 .. method_fields.len {
		vm.goops_add_meta_field(mut method, method_fields[index])
	}
	mut accessor_method := vm.goops_protocol_class('<accessor-method>')
	vm.goops_add_meta_field(mut accessor_method, GoopsFieldSpec{'slot-definition', .method_slot_definition, 'slot-definition', boolean(false), true})
	// Rebuild builtin layouts once, before any class is exposed to user code.
	for class_index in 0 .. vm.goops.classes.len {
		mut c := vm.goops.classes[class_index]
		c.direct_definitions = []Value{}
		mut count := 0
		for ancestor in c.cpl { count += ancestor.direct_slots.len }
		mut slots := []GoopsSlot{cap: count}
		for ancestor_index := c.cpl.len - 1; ancestor_index >= 0; ancestor_index-- {
			for original in c.cpl[ancestor_index].direct_slots {
				mut slot := original
				slot.metadata = &GoopsSlotMetadata{ ...*original.metadata }
				mut found := -1
				for i, prior in slots {
					if prior.name == slot.name {
						found = i
						break
					}
				}
				if found < 0 { slots << slot } else { slots[found] = slot }
			}
		}
		c.instance_fields = 0
		for i in 0 .. slots.len {
			if slots[i].native_field == .none {
				slots[i].instance_index = c.instance_fields
				c.instance_fields++
			}
		}
		c.slots = slots
		c.representation = vm.goops_representation(c)
		vm.install_goops_slot_definitions(mut c)
		c.call_slot = if goops_cpl_rank(c, vm.goops.applicable_struct) < 0 {
			-1
		} else {
			goops_slot_index(c, 'procedure')
		}
	}
	for class_index in 0 .. vm.goops.classes.len {
		mut c := vm.goops.classes[class_index]
		for i in 0 .. c.slots.len {
			vm.install_goops_low_accessors(c.definitions[i], false) or { panic(err) }
		}
	}
}
