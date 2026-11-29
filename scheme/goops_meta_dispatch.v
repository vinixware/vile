module scheme

fn (mut vm VM) goops_accessor_method(class &GoopsClass, definition Value, setter bool) !Value {
	owner := v_arena_current()
	vm.goops_require_retention(owner, class.allocation_owner)!
	descriptor := vm.goops_retained_slot(owner, definition)!
	name := descriptor.slot.metadata.name
	mut specializers := [class]
	if setter { specializers << vm.goops.top }
	raw := procedure_value(&Procedure{
		owner: vm.owner
		mode:  if setter {
			.goops_slot_set
		} else {
			.goops_slot_get
		}
		name:  if name.tag == .symbol { name.text() } else { 'slot accessor' }
		env:   &Environment{ slots: [name], escaped: true }
	})
	return goops_method_value(&GoopsMethod{ owner: vm.owner, allocation_owner: owner, type_class: vm.goops_protocol_class('<accessor-method>'), specializers: specializers, procedure: raw, public_procedure: raw, slot_definition: definition, formals: nil_value(), body: nil_value(), source: boolean(false) })
}

fn goops_getter_method_native(mut vm VM, args []Value) !Value {
	check_arity('compute-getter-method', args.len, 2, 2)!
	return vm.goops_accessor_method(vm.checked_goops_class(args[0])!, args[1], false)
}

fn goops_setter_method_native(mut vm VM, args []Value) !Value {
	check_arity('compute-setter-method', args.len, 2, 2)!
	return vm.goops_accessor_method(vm.checked_goops_class(args[0])!, args[1], true)
}

@[inline]
fn (generic &GoopsGeneric) has_only_local_methods() bool {
	return generic.extends.len == 0 && isnil(generic.reverse_children)
		&& (!generic.migration_has_children || isnil(generic.migration_children) || generic.migration_children.len == 0)
}

// Unrelated generics borrow their own array without allocating. An extension
// view includes ancestors and descendants, while excluding siblings.
@[inline]
fn (vm &VM) goops_all_methods(generic &GoopsGeneric) !GoopsMethodsView {
	if generic.has_only_local_methods() {
		return GoopsMethodsView{ values: generic.methods }
	}
	return vm.goops_cached_method_view(generic)
}

struct GoopsMethodWalk {
	generic &GoopsGeneric
mut:
	next        int
	child_index int
	reverse     &GoopsExtendedEdge = unsafe { nil }
	entered     bool
}

fn (vm &VM) goops_walk_next(mut walk GoopsMethodWalk, descendants bool) !&GoopsGeneric {
	if descendants {
		if walk.generic.migration_has_children {
			references := walk.generic.migration_children
			if !isnil(references) {
				for walk.child_index < references.len {
					index := walk.child_index
					walk.child_index++
					reference := unsafe { &references.values[index] }
					if child := reference.get() { return vm.checked_goops_generic(child)! }
				}
			}
			return unsafe { nil }
		}
		for !isnil(walk.reverse) {
			node := walk.reverse
			walk.reverse = node.next_parent
			if _ := node.parent.get() {
				if child := node.child.get() { return child.goops_generic_data_pointer() }
			}
		}
	} else if walk.next < walk.generic.extends.len {
		value := walk.generic.extends[walk.next]
		walk.next++
		return vm.checked_goops_generic(value)!
	}
	return unsafe { nil }
}

// Ancestors use postorder; descendants use preorder and never visit their
// other parents. Separate states keep a valid reverse edge from appearing to
// be a cycle, and keep a parent's other children out of a child's view.
// Method identity deduplication is shared across both traversal contexts.
fn (vm &VM) goops_collect_methods(generic &GoopsGeneric) !GoopsCollectedMethods {
	mut pending := []GoopsMethodWalk{}
	mut states := map[voidptr]u8{}
	mut seen := map[voidptr]bool{}
	mut dependencies_seen := map[voidptr]bool{}
	mut result := []&GoopsMethod{}
	mut dependencies := []&GoopsGeneric{}
	mut generations := []u64{}
	mut completed := false
	defer {
		unsafe {
			pending.free()
			states.free()
			seen.free()
			dependencies_seen.free()
			if !completed {
				result.free()
				dependencies.free()
				generations.free()
			}
		}
	}
	for direction in 0 .. 2 {
		descendants := direction == 1
		states.clear()
		states[voidptr(generic)] = 1
		pending << GoopsMethodWalk{ generic: generic, reverse: generic.reverse_children }
		for pending.len > 0 {
			last := pending.len - 1
			current := pending[last].generic
			if !pending[last].entered {
				pending[last].entered = true
				if !dependencies_seen[voidptr(current)] {
					if !vm.goops_retains_owner(generic.allocation_owner, current.allocation_owner) {
						return failure('extended generic dependency crosses an arena boundary')
					}
					dependencies_seen[voidptr(current)] = true
					dependencies << current
					generations << current.generation
				}
				if descendants {
					for method in current.methods {
						if !seen[voidptr(method)] {
							seen[voidptr(method)] = true
							result << method
						}
					}
				}
			}
			next := vm.goops_walk_next(mut pending[last], descendants)!
			if !isnil(next) {
				state := states[voidptr(next)]
				if state == 1 { return failure('cyclic extended generic') }
				if state == 2 { continue }
				states[voidptr(next)] = 1
				pending << GoopsMethodWalk{ generic: next, reverse: next.reverse_children }
				continue
			}
			if !descendants {
				for method in current.methods {
					if !seen[voidptr(method)] {
						seen[voidptr(method)] = true
						result << method
					}
				}
			}
			states[voidptr(current)] = 2
			pending.pop()
		}
	}
	completed = true
	return GoopsCollectedMethods{ values: result, dependencies: dependencies, generations: generations }
}

fn goops_compute_methods_native(mut vm VM, args []Value) !Value {
	check_arity('compute-applicable-methods', args.len, 2, 2)!
	generic := vm.checked_goops_generic(args[0])!
	mut values := proper_list_values(args[1])!
	mut methods := []&GoopsMethod{}
	defer {
		unsafe {
			values.free()
			methods.free()
		}
	}
	all := vm.goops_all_methods(generic)!
	defer { all.release() }
	// The latest/local method wins equal-specializer ties in ordinary calls.
	// Preserve that order when the public sorting protocol sees a tie too.
	for index := all.values.len - 1; index >= 0; index-- {
		method := all.values[index]
		if vm.goops_method_applicable(method, values)! { methods << method }
	}
	vm.goops_sort_method_values(mut methods, values)!
	return if methods.len == 0 { boolean(false) } else { goops_method_list(methods) }
}

fn (vm &VM) goops_more_specific_types(a &GoopsMethod, b &GoopsMethod, types []&GoopsClass) bool {
	for i, actual in types {
		a_class := if i < a.specializers.len { a.specializers[i] } else { a.rest_class }
		b_class := if i < b.specializers.len { b.specializers[i] } else { b.rest_class }
		a_rank := if isnil(a_class) { max_int } else { goops_cpl_rank(actual, a_class) }
		b_rank := if isnil(b_class) { max_int } else { goops_cpl_rank(actual, b_class) }
		if a_rank != b_rank { return a_rank < b_rank }
	}
	return !a.rest && b.rest
}

fn goops_more_specific_native(mut vm VM, args []Value) !Value {
	check_arity('method-more-specific?', args.len, 3, 3)!
	return boolean(vm.goops_more_specific_types(vm.checked_goops_method(args[0])!, vm.checked_goops_method(args[1])!, vm.goops_class_array(args[2])!))
}

fn goops_sort_methods_native(mut vm VM, args []Value) !Value {
	check_arity('sort-applicable-methods', args.len, 3, 3)!
	vm.checked_goops_generic(args[0])!
	mut methods := vm.goops_method_array(args[1])!
	mut values := proper_list_values(args[2])!
	defer {
		unsafe {
			values.free()
			methods.free()
		}
	}
	vm.goops_sort_method_values(mut methods, values)!
	return goops_method_list(methods)
}

fn (vm &VM) goops_sort_method_values(mut methods []&GoopsMethod, values []Value) ! {
	mut classes := []&GoopsClass{cap: values.len}
	defer { unsafe { classes.free() } }
	for value in values { classes << vm.goops_class_for(value)! }
	// Insertion sort preserves equal-method order, including extension order.
	for i in 1 .. methods.len {
		selected := methods[i]
		mut j := i
		for j > 0 && vm.goops_more_specific_types(selected, methods[j - 1], classes) {
			container_store_validated(mut methods, j, methods[j - 1])
			j--
		}
		container_store_validated(mut methods, j, selected)
	}
}

fn goops_find_method_native(mut vm VM, args []Value) !Value {
	check_arity('find-method', args.len, 2, 2)!
	generic := vm.checked_goops_generic(args[0])!
	values := proper_list_values(args[1])!
	mut best := unsafe { &GoopsMethod(nil) }
	view := vm.goops_all_methods(generic)!
	defer { view.release() }
	for i := view.values.len - 1; i >= 0; i-- {
		m := view.values[i]
		if vm.goops_method_applicable(m, values)! && (isnil(best) || vm.goops_method_more_specific(m, best, values)!) {
			best = m
		}
	}
	return if isnil(best) { boolean(false) } else { goops_method_value(best) }
}

fn goops_generic_predicate_native(mut vm VM, args []Value) !Value {
	check_arity('generic?', args.len, 1, 1)!
	if args[0].tag != .procedure { return boolean(false) }
	if args[0].procedure_pointer().mode !in [.goops_generic, .goops_make, .goops_accessor,
		.goops_generic_setter] {
		return boolean(false)
	}
	vm.checked_goops_generic(args[0])!
	return boolean(true)
}

fn goops_ensure_generic_native(mut vm VM, args []Value) !Value {
	check_arity('ensure-generic', args.len, 1, 2)!
	if args[0].tag == .procedure && args[0].procedure_pointer().goops_primitive_capable() {
		vm.check_callable_owner(args[0])!
		return args[0]
	}
	if args[0].tag == .procedure && args[0].procedure_pointer().mode in [
		.goops_generic,
		.goops_make,
		.goops_accessor,
		.goops_generic_setter,
	] {
		vm.checked_goops_generic(args[0])!
		return args[0]
	}
	name := if args.len == 2 && args[1].is_true() {
		args[1]
	} else {
		text_value(.symbol, 'cache-miss')
	}
	if args[0].tag == .procedure && args[0].procedure_pointer().mode == .with_setter {
		vm.check_callable_owner(args[0])!
		p := args[0].procedure_pointer()
		getter := vm.goops_default_generic(name, p.env.slots[0])!
		return goops_wrap_generic(vm, getter, p.env.slots[1], false)
	}
	return vm.goops_default_generic(name, args[0])
}

fn (mut vm VM) goops_default_generic(name Value, previous Value) !Value {
	generic := goops_new_generic(mut vm, name)
	if previous.is_callable() {
		vm.check_callable_owner(previous)!
		method := goops_method_value(&GoopsMethod{ owner: vm.owner, allocation_owner: v_arena_current(), type_class: vm.goops.method_class, rest: true, rest_class: vm.goops.top, procedure: previous, public_procedure: previous, generic: generic })
		vm.goops_add_method(generic, method)!
	}
	return generic
}

fn goops_ensure_accessor_native(mut vm VM, args []Value) !Value {
	check_arity('ensure-accessor', args.len, 1, 2)!
	name := if args.len == 2 && args[1].is_true() {
		args[1]
	} else {
		text_value(.symbol, 'cache-miss')
	}
	previous := args[0]
	if previous.tag == .procedure {
		vm.check_callable_owner(previous)!
		p := previous.procedure_pointer()
		if p.mode in [.goops_generic, .goops_make, .goops_generic_setter, .goops_accessor] {
			old := vm.checked_goops_generic(previous)!
			setter := if p.mode in [.goops_generic_setter, .goops_accessor] {
				p.env.slots[1]
			} else {
				goops_new_generic(mut vm, name)
			}
			if goops_cpl_rank(old.type_class, vm.goops.accessor_class) >= 0
				&& setter.tag == .procedure && setter.procedure_pointer().mode in [
				.goops_generic,
				.goops_make,
				.goops_generic_setter,
				.goops_accessor,
			] {
				vm.checked_goops_generic(setter)!
				return previous
			}
			vm.goops_require_mutation(old.allocation_owner)!
			for method in old.methods { vm.goops_require_mutation(method.allocation_owner)! }
			getter := goops_new_generic(mut vm, old.name)
			mut data := vm.checked_goops_generic(getter)!
			data.methods = old.methods.clone()
			data.extends = old.extends.clone()
			data.procedure_override = old.procedure_override
			vm.goops_copy_extended_children(old, data)!
			accessor := goops_wrap_generic(vm, getter, setter, true)
			if old.extends.len > 0 || goops_cpl_rank(old.type_class, vm.goops_protocol_class('<extended-generic>')) >= 0 {
				data.type_class = vm.goops_protocol_class('<extended-generic-with-setter>')
				for parent in old.extends {
					vm.goops_remove_extended_child(vm.checked_goops_generic(parent)!, old)
				}
				vm.goops_register_extended(accessor)!
			}
			return accessor
		}
		if p.mode == .with_setter {
			getter := vm.goops_default_generic(name, p.env.slots[0])!
			setter := goops_ensure_generic_native(mut vm, [p.env.slots[1], name])!
			return goops_wrap_generic(vm, getter, setter, true)
		}
	}
	getter := vm.goops_default_generic(name, previous)!
	return goops_wrap_generic(vm, getter, goops_new_generic(mut vm, name), true)
}

fn goops_primitive_generic_native(mut vm VM, args []Value) !Value {
	check_arity('primitive-generic-generic', args.len, 1, 1)!
	return vm.goops_primitive_generic(args[0], false)
}
