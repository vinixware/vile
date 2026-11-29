module scheme

enum GoopsReferenceKind {
	class
	method
	extended_generic
}

@[heap]
struct GoopsReference {
mut:
	kind      GoopsReferenceKind
	reference GoopsWeakValue
	next      &GoopsReference = unsafe { nil }
}

@[heap]
struct GoopsMetaclassCache {
mut:
	parents  &GoopsWeakValue = unsafe { nil }
	count    int
	capacity int
	result   GoopsWeakValue
	next     &GoopsMetaclassCache = unsafe { nil }
}

struct GoopsClassHistory {
	version  u64
	snapshot &GoopsClass
}

fn (mut vm VM) goops_prune_references() {
	vm.goops_prune_extended_edges()
	mut current := vm.goops.references
	mut previous := unsafe { &GoopsReference(nil) }
	for !isnil(current) {
		next := current.next
		mut remove := true
		if value := current.reference.get() {
			remove = current.kind == .class && value.goops_class_pointer().retired
		}
		if remove {
			if isnil(previous) { vm.goops.references = next } else { previous.next = next }
			current.reference = GoopsWeakValue{}
			current.next = vm.goops.free_references
			vm.goops.free_references = current
		} else {
			previous = current
		}
		current = next
	}
	vm.goops.temporary_references = 0
}

fn (mut vm VM) goops_register_reference(value Value, kind GoopsReferenceKind) {
	reference := goops_weak(value)
	vm.goops_note_weak_reference(&reference)
	mut node := vm.goops.free_references
	if isnil(node) {
		node = unsafe { &GoopsReference(vm.goops.allocator.calloc(int(sizeof(GoopsReference)))) }
	} else {
		vm.goops.free_references = node.next
	}
	unsafe { *node = GoopsReference{ kind: kind, reference: reference, next: vm.goops.references } }
	vm.goops.references = node
}

fn (mut vm VM) goops_register_class(mut class GoopsClass) {
	if class.registered { return }
	class.registered = true
	for parent in class.supers {
		goops_public_add(parent.direct_subclasses, goops_class_value(class))
	}
	vm.goops_register_reference(goops_class_value(class), .class)
}

fn (mut vm VM) goops_register_method(mut method GoopsMethod) {
	if method.registered { return }
	method.registered = true
	vm.goops_register_reference(goops_method_value(method), .method)
}

fn (mut vm VM) goops_register_extended(value Value) ! {
	mut generic := vm.checked_goops_generic(value)!
	for parent in generic.extends {
		vm.goops_check_extended_relation(vm.checked_goops_generic(parent)!, generic)!
	}
	if !generic.registered_extended {
		generic.registered_extended = true
		vm.goops_register_reference(value, .extended_generic)
	}
	for parent in generic.extends {
		vm.goops_attach_extended_child(vm.checked_goops_generic(parent)!, generic, true)
	}
}

fn (mut vm VM) goops_direct_subclasses(class &GoopsClass) []&GoopsClass {
	vm.goops_prune_references()
	mut result := []&GoopsClass{}
	mut node := vm.goops.references
	for !isnil(node) {
		if node.kind == .class {
			if value := node.reference.get() {
				child := value.goops_class_pointer()
				if !child.retired {
					for parent in child.supers {
						if voidptr(parent) == voidptr(class) {
							result << child
							break
						}
					}
				}
			}
		}
		node = node.next
	}
	return result
}

fn (mut vm VM) goops_direct_methods(class &GoopsClass) []Value {
	vm.goops_prune_references()
	mut result := []Value{}
	mut node := vm.goops.references
	for !isnil(node) {
		if node.kind == .method {
			if value := node.reference.get() {
				method := value.goops_method_pointer()
				if method.installed && method.generic.tag != .unspecified && method.generic.is_true() {
					for specializer in method.specializers {
						if voidptr(specializer) == voidptr(class) {
							result << value
							break
						}
					}
				}
			}
		}
		node = node.next
	}
	return result
}

fn (mut vm VM) goops_extended_by(value Value) !Value {
	target := vm.checked_goops_generic(value)!
	if target.migration_has_children {
		return list(goops_public_reference_values(target.migration_children))
	}
	vm.goops_prune_references()
	mut result := ListBuilder{}
	mut node := target.reverse_children
	for !isnil(node) {
		if _ := node.parent.get() {
			if child := node.child.get() {
				result.push(child.goops_generic_data_pointer().public_value)
			}
		}
		node = node.next_parent
	}
	return result.finish(nil_value())
}

fn (mut vm VM) goops_cached_metaclass(parents []&GoopsClass) ?Value {
	mut node := vm.goops.metaclass_cache
	for !isnil(node) {
		if node.count == parents.len {
			if result := node.result.get() {
				mut same := true
				for i, parent in parents {
					weak := unsafe { node.parents[i] }
					value := weak.get() or {
						same = false
						break
					}
					if value.pointer() != voidptr(parent) {
						same = false
						break
					}
				}
				if same { return result }
			}
		}
		node = node.next
	}
	return none
}

fn (mut vm VM) goops_cache_metaclass(parents []&GoopsClass, result Value) {
	mut node := vm.goops.metaclass_cache
	for !isnil(node) {
		_ := node.result.get() or { break }
		node = node.next
	}
	if isnil(node) {
		node = unsafe { &GoopsMetaclassCache(vm.goops.allocator.calloc(int(sizeof(GoopsMetaclassCache)))) }
		unsafe { *node = GoopsMetaclassCache{ next: vm.goops.metaclass_cache } }
		vm.goops.metaclass_cache = node
	}
	// A cache entry reuses its parent storage when its arity is unchanged.
	if node.capacity < parents.len {
		node.parents = if parents.len == 0 {
			unsafe { nil }
		} else {
			unsafe { &GoopsWeakValue(vm.goops.allocator.calloc(parents.len * int(sizeof(GoopsWeakValue)))) }
		}
		node.capacity = parents.len
	}
	node.count = parents.len
	for i, parent in parents {
		unsafe { node.parents[i] = goops_weak(goops_class_value(parent)) }
	}
	node.result = goops_weak(result)
}
