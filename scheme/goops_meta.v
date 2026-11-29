module scheme

import arena

enum GoopsRepresentation {
	object
	class
	slot
	generic
	generic_setter
	accessor
	method
}

enum GoopsNativeField {
	none
	class_name
	class_supers
	class_direct_slots
	class_subclasses
	class_methods
	class_cpl
	class_slots
	class_nfields
	class_layout
	class_flags
	class_finalizer
	class_printer
	class_redefined
	slot_name
	slot_allocation
	slot_init_keyword
	slot_init_form
	slot_init_value
	slot_init_thunk
	slot_options
	slot_getter
	slot_setter
	slot_accessor
	slot_raw_getter
	slot_bound_getter
	slot_raw_setter
	slot_index
	slot_size
	generic_name
	generic_methods
	generic_extends
	generic_extended_by
	generic_procedure
	generic_setter
	method_specializers
	method_procedure
	method_generic
	method_formals
	method_body
	method_make_procedure
	method_slot_definition
	method_source
}

fn (vm &VM) goops_protocol_class(name string) &GoopsClass {
	return vm.goops.protocol_classes[name] or { panic('missing GOOPS class ${name}') }
}

fn (vm &VM) goops_require_mutation(owner voidptr) ! {
	if owner != v_arena_current() {
		return failure('metaobject mutation crosses an arena boundary')
	}
}

fn (vm &VM) goops_require_retention(owner voidptr, source voidptr) ! {
	if !vm.goops_retains_owner(owner, source) {
		return failure('metaobject reference crosses an arena boundary')
	}
}

fn (vm &VM) goops_retained_class(owner voidptr, value Value) !&GoopsClass {
	class := vm.checked_goops_class(value)!
	vm.goops_require_retention(owner, class.allocation_owner)!
	return class
}

// The caller has counted the pair prefix. A method may have a separate dotted
// rest specializer; class metadata always supplies a proper list.
fn (vm &VM) goops_retained_class_prefix(owner voidptr, value Value, count int) ![]&GoopsClass {
	mut classes := []&GoopsClass{cap: count}
	mut cursor := value
	for _ in 0 .. count {
		pair := cursor.pair_pointer()
		classes << vm.goops_retained_class(owner, pair.car)!
		cursor = pair.cdr
	}
	return classes
}

fn (vm &VM) goops_class_array(value Value) ![]&GoopsClass {
	count := value.list_length()!
	mut result := []&GoopsClass{cap: count}
	mut cursor := value
	for _ in 0 .. count {
		pair := cursor.pair_pointer()
		result << vm.checked_goops_class(pair.car)!
		cursor = pair.cdr
	}
	return result
}

fn (vm &VM) goops_method_array(value Value) ![]&GoopsMethod {
	count := value.list_length()!
	mut result := []&GoopsMethod{cap: count}
	mut cursor := value
	for _ in 0 .. count {
		pair := cursor.pair_pointer()
		result << vm.checked_goops_method(pair.car)!
		cursor = pair.cdr
	}
	return result
}

fn goops_method_list(methods []&GoopsMethod) Value {
	mut result := nil_value()
	for i := methods.len - 1; i >= 0; i-- { result = cons(goops_method_value(methods[i]), result) }
	return result
}

fn (mut vm VM) goops_native_slot_read(object Value, field GoopsNativeField) !Value {
	match field {
		.class_name, .class_supers, .class_direct_slots, .class_subclasses, .class_methods,
		.class_cpl, .class_slots, .class_nfields, .class_layout, .class_flags,
		.class_finalizer, .class_printer, .class_redefined {
			c := vm.checked_goops_class(object)!
			return match field {
				.class_name { c.name_value }
				.class_supers { goops_class_list(c.supers) }
				.class_direct_slots { goops_definition_list(c.direct_definitions) }
				.class_subclasses {
					if isnil(c.direct_subclasses) {
						goops_class_list(vm.goops_direct_subclasses(c))
					} else {
						list(goops_public_reference_values(c.direct_subclasses))
					}
				}
				.class_methods {
					if isnil(c.direct_methods) {
						list(vm.goops_direct_methods(c))
					} else {
						list(goops_public_reference_values(c.direct_methods))
					}
				}
				.class_cpl { goops_class_list(c.cpl) }
				.class_slots { goops_definition_list(c.definitions) }
				.class_nfields { integer(c.instance_fields) }
				.class_layout { c.layout }
				.class_flags { integer(c.flags) }
				.class_finalizer { c.finalizer }
				.class_printer { c.printer }
				.class_redefined {
					if isnil(c.redefined) { boolean(false) } else { goops_class_value(c.redefined) }
				}
				else { vm.goops.unbound }
			}
		}
		.slot_name, .slot_allocation, .slot_init_keyword, .slot_init_form, .slot_init_value,
		.slot_init_thunk, .slot_options, .slot_getter, .slot_setter, .slot_accessor,
		.slot_raw_getter, .slot_bound_getter, .slot_raw_setter, .slot_index, .slot_size {
			d := vm.checked_goops_slot_definition(object)!
			s := d.slot
			return match field {
				.slot_name { s.metadata.name }
				.slot_allocation { s.metadata.allocation }
				.slot_init_keyword { s.metadata.init_keyword }
				.slot_init_form {
					if s.metadata.has_init_form { s.metadata.init_form } else { vm.goops.unbound }
				}
				.slot_init_value { s.init_value }
				.slot_init_thunk { s.metadata.init_thunk }
				.slot_options { d.options }
				.slot_getter { s.getter }
				.slot_setter { s.setter }
				.slot_accessor { s.accessor }
				.slot_raw_getter { s.raw_getter }
				.slot_bound_getter { s.checked_getter }
				.slot_raw_setter { s.raw_setter }
				.slot_index {
					if s.instance_index < 0 { boolean(false) } else { integer(s.instance_index) }
				}
				.slot_size {
					integer(if s.class_allocated || s.virtual || s.native_field != .none {
						0
					} else {
						1
					})
				}
				else { vm.goops.unbound }
			}
		}
		.generic_name, .generic_methods, .generic_extends, .generic_extended_by,
		.generic_procedure, .generic_setter {
			g := vm.checked_goops_generic(object)!
			return match field {
				.generic_name { g.name }
				.generic_methods { goops_method_list(g.methods) }
				.generic_extends { list(g.extends) }
				.generic_extended_by { vm.goops_extended_by(object)! }
				.generic_procedure {
					if g.procedure_override.tag != .unspecified && g.procedure_override.is_true() {
						g.procedure_override
					} else {
						object
					}
				}
				.generic_setter {
					if object.procedure_pointer().mode in [.goops_accessor, .goops_generic_setter] {
						object.procedure_pointer().env.slots[1]
					} else {
						boolean(false)
					}
				}
				else { vm.goops.unbound }
			}
		}
		.method_specializers, .method_procedure, .method_generic, .method_formals, .method_body,
		.method_make_procedure, .method_slot_definition, .method_source {
			m := vm.checked_goops_method(object)!
			return match field {
				.method_specializers { goops_method_specializer_values(m) }
				.method_procedure { m.goops_public_procedure() }
				.method_generic {
					if m.generic.tag == .unspecified { boolean(false) } else { m.generic }
				}
				.method_formals { m.formals }
				.method_body { m.body }
				.method_make_procedure { m.make_procedure }
				.method_slot_definition { m.slot_definition }
				.method_source { m.source }
				else { vm.goops.unbound }
			}
		}
		else { return failure('not a native metaobject slot') }
	}
}

fn (mut vm VM) goops_native_slot_write(object Value, field GoopsNativeField, value Value, publish_method_change bool) !Value {
	match field {
		.class_name, .class_supers, .class_direct_slots, .class_subclasses, .class_methods,
		.class_cpl, .class_slots, .class_nfields, .class_layout, .class_flags,
		.class_finalizer, .class_printer, .class_redefined {
			mut c := vm.checked_goops_class(object)!
			vm.goops_require_mutation(c.allocation_owner)!
			match field {
				.class_name {
					c.name_value = value
					c.name = if value.tag == .symbol { value.text() } else { write(value)! }
				}
				.class_supers {
					c.supers = vm.goops_retained_class_prefix(c.allocation_owner, value, value.list_length()!)!
					c.dispatch_generation++
				}
				.class_direct_slots { vm.goops_set_direct_definitions(mut c, value)! }
				.class_subclasses {
					classes := vm.goops_class_array(value)!
					mut values := []Value{cap: classes.len}
					for class in classes { values << goops_class_value(class) }
					c.direct_subclasses = goops_public_references(values)
				}
				.class_methods {
					c.direct_methods = goops_public_references(vm.goops_checked_method_values(value)!)
				}
				.class_cpl {
					classes := vm.goops_retained_class_prefix(c.allocation_owner, value, value.list_length()!)!
					if classes.len == 0 || voidptr(classes[0]) != voidptr(c) {
						return failure('class precedence list must start with its class')
					}
					for i, a in classes {
						for j in 0 .. i {
							if voidptr(a) == voidptr(classes[j]) {
								return failure('duplicate class in precedence list')
							}
						}
					}
					c.cpl = classes
					c.dispatch_generation++
				}
				.class_slots {
					vm.goops_set_effective_definitions(mut c, value)!
					c.dispatch_generation++
				}
				.class_nfields {
					n := value.as_integer()!
					if n < 0 || n > max_int / int(sizeof(Value)) {
						return failure('invalid class field count')
					}
					c.instance_fields = int(n)
				}
				.class_layout { c.layout = value }
				.class_flags { c.flags = value.as_integer()! }
				.class_finalizer {
					vm.goops_check_class_callback(c, value)!
					c.finalizer = value
				}
				.class_printer {
					vm.goops_check_class_callback(c, value)!
					c.printer = value
					if value.is_true() { vm.goops.has_class_printers = true }
				}
				.class_redefined {
					c.redefined = if value.is_true() {
						vm.goops_retained_class(c.allocation_owner, value)!
					} else {
						unsafe { nil }
					}
				}
				else {}
			}
		}
		.slot_name, .slot_allocation, .slot_init_keyword, .slot_init_form, .slot_init_value,
		.slot_init_thunk, .slot_options, .slot_getter, .slot_setter, .slot_accessor,
		.slot_raw_getter, .slot_bound_getter, .slot_raw_setter, .slot_index, .slot_size {
			mut d := vm.checked_goops_slot_definition(object)!
			vm.goops_require_mutation(d.allocation_owner)!
			mut s := d.slot
			mut meta := s.metadata
			match field {
				.slot_name {
					meta.name = value
					s.name = if value.tag == .symbol { value.text() } else { '<anonymous>' }
					d.accessor_generation++
					d.class.dispatch_generation++
				}
				.slot_allocation { meta.allocation = value }
				.slot_init_keyword {
					meta.init_keyword = value
					s.has_init_keyword = value.tag == .keyword
					s.init_keyword = if s.has_init_keyword { value.text() } else { '' }
				}
				.slot_init_form {
					meta.init_form = value
					meta.has_init_form = !vm.goops_unbound(value)
				}
				.slot_init_value {
					s.init_value = value
					s.has_init_value = !vm.goops_unbound(value)
				}
				.slot_init_thunk {
					vm.goops_check_init_thunk(value)!
					meta.init_thunk = value
					s.init_thunk = value
					s.has_init_thunk = value.is_true()
				}
				.slot_options {
					_ = goops_option_list_length(value)!
					d.options = value
					meta.options = value
				}
				.slot_getter { s.getter = value }
				.slot_setter { s.setter = value }
				.slot_accessor { s.accessor = value }
				.slot_raw_getter {
					if value.is_true() { vm.check_callable_owner(value)! }
					s.raw_getter = value
				}
				.slot_bound_getter {
					if value.is_true() { vm.check_callable_owner(value)! }
					s.checked_getter = value
					d.accessor_generation++
				}
				.slot_raw_setter {
					if value.is_true() { vm.check_callable_owner(value)! }
					s.raw_setter = value
					d.accessor_generation++
				}
				.slot_index {
					s.instance_index = if value.is_true() { int(value.as_integer()!) } else { -1 }
				}
				.slot_size {}
				else {}
			}
		}
		.generic_name, .generic_methods, .generic_extends, .generic_extended_by,
		.generic_procedure, .generic_setter {
			mut g := vm.checked_goops_generic(object)!
			vm.goops_require_mutation(g.allocation_owner)!
			match field {
				.generic_name { g.name = value }
				.generic_methods {
					methods := vm.goops_method_array(value)!
					for method in methods {
						if method.allocation_owner != g.allocation_owner {
							return failure('method publication crosses an arena boundary')
						}
					}
					for mut method in g.methods { method.installed = false }
					g.methods = methods
					for mut method in g.methods {
						method.generic = object
						method.installed = true
						vm.goops_register_method(mut method)
					}
				}
				.generic_extends {
					values := proper_list_values(value)!
					for parent in values {
						vm.goops_check_extended_relation(vm.checked_goops_generic(parent)!, g)!
						if eqv(parent, object) { return failure('generic cannot extend itself') }
					}
					for parent in g.extends {
						vm.goops_remove_extended_child(vm.checked_goops_generic(parent)!, g)
					}
					g.extends = values
					vm.goops_register_extended(object)!
				}
				.generic_setter {
					if object.procedure_pointer().mode !in [.goops_accessor, .goops_generic_setter] {
						return failure('generic has no setter slot')
					}
					if value.is_true() { vm.check_callable_owner(value)! }
					container_store(mut object.procedure_pointer().env.slots, 1, value)
				}
				.generic_procedure {
					if !eqv(value, object) {
						vm.check_callable_owner(value)!
						g.procedure_override = value
					} else {
						g.procedure_override = boolean(false)
					}
				}
				.generic_extended_by {
					values := proper_list_values(value)!
					if g.migration_copy {
						for child in values {
							vm.goops_check_extended_relation(g, vm.checked_goops_generic(child)!)!
						}
						g.migration_children = goops_public_references(values)
						g.migration_has_children = true
						vm.goops_set_extended_children(g, values)!
					} else {
						vm.goops_set_extended_children(g, values)!
						g.migration_has_children = false
						g.migration_children = unsafe { nil }
					}
				}
				else {}
			}
			g.generation++
		}
		.method_specializers, .method_procedure, .method_generic, .method_formals, .method_body,
		.method_make_procedure, .method_slot_definition, .method_source {
			mut m := vm.checked_goops_method(object)!
			vm.goops_require_mutation(m.allocation_owner)!
			previous_generic := m.generic
			match field {
				.method_specializers {
					specializers, rest_class := vm.goops_method_specializers(m.allocation_owner, value, false)!
					m.specializers = specializers
					m.rest = !isnil(rest_class)
					m.rest_class = rest_class
				}
				.method_procedure {
					if value.is_true() { vm.check_callable_owner(value)! }
					m.procedure = value
					m.public_procedure = value
					m.needs_next = value.tag == .procedure && !isnil(value.procedure_pointer().function) && value.procedure_pointer().function.goops_needs_next
				}
				.method_generic {
					if value.is_true() { vm.checked_goops_generic(value)! }
					m.generic = value
				}
				.method_formals { m.formals = value }
				.method_body { m.body = value }
				.method_make_procedure {
					if value.is_true() { vm.check_callable_owner(value)! }
					m.make_procedure = value
				}
				.method_slot_definition {
					if value.is_true() { vm.goops_retained_slot(m.allocation_owner, value)! }
					m.slot_definition = value
				}
				.method_source { m.source = value }
				else {}
			}
			// The compiler factory exposes #f as the public procedure while its
			// closure is retained privately for direct method dispatch.
			if !m.goops_public_procedure().is_true() && m.make_procedure.tag == .procedure
				&& m.make_procedure.procedure_pointer().mode == .goops_method_factory {
				m.procedure = m.make_procedure.procedure_pointer().env.slots[0]
				m.needs_next = !isnil(m.procedure.procedure_pointer().function)
					&& m.procedure.procedure_pointer().function.goops_needs_next
			}
			if publish_method_change {
				m.generation++
				vm.goops_method_changed(m, previous_generic)
			}
		}
		else { return failure('not a native metaobject slot') }
	}
	return value
}

fn goops_option_list_length(options Value) !int {
	n := options.list_length()!
	if n % 2 != 0 { return failure('initargs need keyword/value pairs') }
	mut cursor := options
	for _ in 0 .. n / 2 {
		pair := cursor.pair_pointer()
		if pair.car.tag != .keyword { return failure('initarg must be a keyword') }
		cursor = pair.cdr.pair_pointer().cdr
	}
	return n
}

fn goops_option_value(options Value, key string, fallback Value) Value {
	mut cursor := options
	for cursor.tag == .pair {
		pair := cursor.pair_pointer()
		argument := pair.cdr.pair_pointer()
		if pair.car.text() == key { return argument.car }
		cursor = argument.cdr
	}
	return fallback
}

fn (vm &VM) goops_checked_method_values(value Value) ![]Value {
	values := proper_list_values(value)!
	for v in values { vm.checked_goops_method(v)! }
	return values
}

fn proper_list_values(value Value) ![]Value {
	count := value.list_length()!
	mut result := value_storage(count)
	mut cursor := value
	for i in 0 .. count {
		pair := cursor.pair_pointer()
		container_store_validated(mut result, i, pair.car)
		cursor = pair.cdr
	}
	return result
}

fn goops_method_specializer_values(method &GoopsMethod) Value {
	mut result := if method.rest { goops_class_value(method.rest_class) } else { nil_value() }
	for i := method.specializers.len - 1; i >= 0; i-- {
		result = cons(goops_class_value(method.specializers[i]), result)
	}
	return result
}

// The procedure owner identifies its VM. Its allocation may still belong to
// a shorter-lived borrowed region, just like an instance or a slot definition.
fn (vm &VM) goops_check_class_callback(target &GoopsClass, value Value) ! {
	if !value.is_true() { return }
	vm.check_callable_owner(value)!
	if lifetime := arena.lifetime_token(value.pointer()) {
		if !lifetime.matches(target) && !lifetime.matches(vm) {
			return failure('class callback crosses an arena boundary')
		}
	}
}
