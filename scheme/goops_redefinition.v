module scheme

fn goops_redefinition_preflight_native(mut vm VM, args []Value) !Value {
	check_arity('class-redefinition preflight', args.len, 2, 2)!
	old := vm.checked_goops_class(args[0])!
	fresh := vm.checked_goops_class(args[1])!
	vm.goops_require_mutation(fresh.allocation_owner)!
	mut pending := [old]
	mut seen := map[voidptr]bool{}
	defer {
		unsafe {
			pending.free()
			seen.free()
		}
	}
	for pending.len > 0 {
		class := pending.pop()
		if seen[voidptr(class)] { continue }
		seen[voidptr(class)] = true
		vm.goops_require_mutation(class.allocation_owner)!
		for child in vm.goops_direct_subclasses(class) { pending << child }
		// Public MOP links may add traversal targets, while the private
		// registry also covers dependencies omitted by a public overwrite.
		for child in goops_public_reference_values(class.direct_subclasses) {
			pending << child.goops_class_pointer()
		}
	}
	vm.goops_prune_references()
	mut node := vm.goops.references
	for !isnil(node) {
		if node.kind == .method {
			if value := node.reference.get() {
				method := value.goops_method_pointer()
				if method.installed {
					mut affected := seen[voidptr(method.rest_class)] || voidptr(method.rest_class) == voidptr(fresh)
					for class in method.specializers {
						if seen[voidptr(class)] || voidptr(class) == voidptr(fresh) {
							affected = true
							break
						}
					}
					if affected {
						vm.goops_require_mutation(method.allocation_owner)!
						generic := vm.checked_goops_generic(method.generic)!
						vm.goops_require_mutation(generic.allocation_owner)!
					}
				}
			}
		}
		node = node.next
	}
	return args[0]
}

fn (vm &VM) goops_is_accessor_method(method &GoopsMethod) bool {
	return !isnil(method.type_class)
		&& goops_cpl_rank(method.type_class, vm.goops_protocol_class('<accessor-method>')) >= 0
}

fn (mut vm VM) goops_redefine_class(old_value Value, fresh_value Value) !Value {
	mut old := vm.checked_goops_class(old_value)!
	mut fresh := vm.checked_goops_class(fresh_value)!
	vm.goops_require_mutation(old.allocation_owner)!
	vm.goops_require_mutation(fresh.allocation_owner)!
	if voidptr(old) == voidptr(fresh) { return old_value }
	if !goops_same_representation_family(old.representation, fresh.representation) {
		return failure('class redefinition across native representation families is not implemented')
	}
	if old.version == ~u64(0) { return failure('class layout version exhausted') }
	if goops_cpl_rank(fresh, old) >= 0 { return failure('circular class redefinition') }
	// Validate every affected publication before changing a header. User class
	// construction and descendant hooks still run on the Scheme machine.
	_ = goops_redefinition_preflight_native(mut vm, [old_value, fresh_value])!
	mut methods := []&GoopsMethod{}
	mut retired_accessors := []&GoopsMethod{}
	defer {
		unsafe {
			methods.free()
			retired_accessors.free()
		}
	}
	mut node := vm.goops.references
	for !isnil(node) {
		if node.kind == .method {
			if value := node.reference.get() {
				method := value.goops_method_pointer()
				if method.installed {
					mut belongs_old := false
					mut belongs_fresh := voidptr(method.rest_class) == voidptr(fresh)
					for class in method.specializers {
						if voidptr(class) == voidptr(old) { belongs_old = true }
						if voidptr(class) == voidptr(fresh) { belongs_fresh = true }
					}
					if belongs_old && vm.goops_is_accessor_method(method) {
						retired_accessors << method
					}
					if belongs_fresh { methods << method }
				}
			}
		}
		node = node.next
	}
	// Detach the CPLs before retargeting self pointers: historical layouts and
	// escaped slot definitions must retain their exact previous storage.
	mut previous_cpl := old.cpl.clone()
	mut next_cpl := fresh.cpl.clone()
	mut history := old.history.clone()
	mut direct_methods := if isnil(old.direct_methods) {
		vm.goops_direct_methods(old)
	} else {
		goops_public_reference_values(old.direct_methods)
	}
	fresh_methods := if isnil(fresh.direct_methods) {
		vm.goops_direct_methods(fresh)
	} else {
		goops_public_reference_values(fresh.direct_methods)
	}
	for value in fresh_methods {
		mut found := false
		for previous in direct_methods {
			if eqv(previous, value) {
				found = true
				break
			}
		}
		if !found { direct_methods << value }
	}
	previous_supers := old.supers
	next_supers := fresh.supers

	history << GoopsClassHistory{ version: old.version, snapshot: fresh }
	for mut class in previous_cpl { if voidptr(class) == voidptr(old) { class = fresh } }
	for mut class in next_cpl { if voidptr(class) == voidptr(fresh) { class = old } }
	old_header := *old
	unsafe {
		*old = *fresh
		*fresh = old_header
	}
	old.meta_migrating = old_header.meta_migrating
	old.cpl = next_cpl
	old.version = old_header.version + 1
	old.history = history
	old.registered = true
	old.retired = false
	old.live_class = unsafe { nil }
	old.direct_subclasses = old_header.direct_subclasses
	old.direct_methods = goops_public_references(direct_methods)
	fresh.direct_subclasses = goops_copy_public_references(old_header.direct_subclasses)
	fresh.direct_methods = goops_copy_public_references(old_header.direct_methods)
	for parent in previous_supers { goops_public_remove(parent.direct_subclasses, old_value) }
	for parent in next_supers {
		goops_public_remove(parent.direct_subclasses, fresh_value)
		goops_public_add(parent.direct_subclasses, old_value)
	}
	fresh.cpl = previous_cpl
	fresh.retired = true
	fresh.live_class = old
	fresh.redefined = old
	for definition in old.definitions {
		mut data := definition.goops_slot_pointer()
		data.class = old
	}
	for definition in fresh.definitions {
		mut data := definition.goops_slot_pointer()
		data.class = fresh
	}
	for mut method in retired_accessors {
		mut generic := vm.checked_goops_generic(method.generic)!
		for index, candidate in generic.methods {
			if voidptr(candidate) == voidptr(method) {
				generic.methods.delete(index)
				break
			}
		}
		goops_unpublish_method_fields(method)
		method.installed = false
		method.generation++
		vm.goops_method_changed(method, method.generic)
		generic.generation++
	}

	for mut method in methods {
		goops_unpublish_method_fields(method)
		method.specializers = method.specializers.clone()
		for mut class in method.specializers { if voidptr(class) == voidptr(fresh) { class = old } }
		if voidptr(method.rest_class) == voidptr(fresh) { method.rest_class = old }
		goops_publish_method_fields(method)
		method.generation++
		vm.goops_method_changed(method, method.generic)
		mut generic := vm.checked_goops_generic(method.generic)!
		generic.generation++
	}
	// A native callback can redefine this class while an outer instance update
	// hook is active. Pin that instance to its actual stored layout until the
	// migration scope exits; nested reads must never use new field indices.
	for machine in vm.active {
		mut scope := machine.goops_migrations
		for !isnil(scope) {
			object := scope.state.object.goops_layout()
			if voidptr(object.class) == voidptr(old) && object.version != old.version {
				for entry in old.history {
					if entry.version == object.version {
						scope.state.object.goops_pin_layout(entry.snapshot, object.migrating)
						break
					}
				}
			}
			scope = scope.previous
		}
	}
	vm.goops.has_redefinitions = true
	return old_value
}
