module scheme

// Nodes live in the VM root allocator. The weak endpoints are checked before
// dereferencing arena metadata, including when a whole temporary VM graph dies.
@[heap]
struct GoopsExtendedEdge {
mut:
	parent          GoopsWeakValue
	child           GoopsWeakValue
	next_parent     &GoopsExtendedEdge = unsafe { nil }
	next_global     &GoopsExtendedEdge = unsafe { nil }
	previous_global &GoopsExtendedEdge = unsafe { nil }
}

fn (vm &VM) goops_retains_owner(target voidptr, source voidptr) bool {
	return source == unsafe { nil } || source == target || source == vm.allocation_owner
}

fn (vm &VM) goops_check_extended_relation(parent &GoopsGeneric, child &GoopsGeneric) ! {
	if voidptr(parent) == voidptr(child) { return failure('generic cannot extend itself') }
	if !vm.goops_retains_owner(parent.allocation_owner, child.allocation_owner)
		|| !vm.goops_retains_owner(child.allocation_owner, parent.allocation_owner) {
		return failure('extended generic relation crosses an arena boundary')
	}
}

fn (mut vm VM) goops_release_extended_edge(edge &GoopsExtendedEdge, detach bool) {
	mut node := unsafe { edge }
	if detach {
		if value := node.parent.get() {
			mut parent := value.goops_generic_data_pointer()
			mut current := parent.reverse_children
			mut previous := unsafe { &GoopsExtendedEdge(nil) }
			for !isnil(current) {
				if voidptr(current) == voidptr(node) {
					if isnil(previous) {
						parent.reverse_children = current.next_parent
					} else {
						previous.next_parent = current.next_parent
					}
					parent.generation++
					break
				}
				previous = current
				current = current.next_parent
			}
		}
	}
	if isnil(node.previous_global) {
		vm.goops.extended_edges = node.next_global
	} else {
		node.previous_global.next_global = node.next_global
	}
	if !isnil(node.next_global) { node.next_global.previous_global = node.previous_global }
	unsafe { *node = GoopsExtendedEdge{ next_global: vm.goops.free_extended_edges } }
	vm.goops.free_extended_edges = node
}

fn (mut vm VM) goops_prune_extended_edges() {
	mut node := vm.goops.extended_edges
	for !isnil(node) {
		next := node.next_global
		_ := node.parent.get() or {
			vm.goops_release_extended_edge(node, true)
			node = next
			continue
		}
		_ := node.child.get() or {
			vm.goops_release_extended_edge(node, true)
			node = next
			continue
		}
		node = next
	}
}

fn (mut vm VM) goops_attach_extended_child(parent &GoopsGeneric, child &GoopsGeneric, unique bool) {
	mut target := unsafe { parent }
	if unique {
		mut edge := target.reverse_children
		for !isnil(edge) {
			if value := edge.child.get() {
				if value.pointer() == voidptr(child) { return }
			}
			edge = edge.next_parent
		}
	}
	parent_reference := goops_weak(payload_value(.goops_generic_data, parent))
	child_reference := goops_weak(payload_value(.goops_generic_data, child))
	vm.goops_note_weak_reference(&child_reference)
	mut node := vm.goops.free_extended_edges
	if isnil(node) {
		node = unsafe { &GoopsExtendedEdge(vm.goops.allocator.calloc(int(sizeof(GoopsExtendedEdge)))) }
	} else {
		vm.goops.free_extended_edges = node.next_global
	}
	unsafe {
		*node = GoopsExtendedEdge{
			parent:      parent_reference
			child:       child_reference
			next_parent: target.reverse_children
			next_global: vm.goops.extended_edges
		}
	}
	if !isnil(vm.goops.extended_edges) { vm.goops.extended_edges.previous_global = node }
	vm.goops.extended_edges = node
	target.reverse_children = node
	target.generation++
}

fn (mut vm VM) goops_remove_extended_child(parent &GoopsGeneric, child &GoopsGeneric) {
	mut target := unsafe { parent }
	mut node := target.reverse_children
	mut previous := unsafe { &GoopsExtendedEdge(nil) }
	mut removed := false
	for !isnil(node) {
		next := node.next_parent
		mut matches := false
		if value := node.child.get() { matches = value.pointer() == voidptr(child) }
		if matches {
			if isnil(previous) {
				target.reverse_children = next
			} else {
				previous.next_parent = next
			}
			vm.goops_release_extended_edge(node, false)
			removed = true
		} else {
			previous = node
		}
		node = next
	}
	if removed { target.generation++ }
}

fn (mut vm VM) goops_set_extended_children(parent &GoopsGeneric, children []Value) ! {
	for value in children {
		child := vm.checked_goops_generic(value)!
		vm.goops_check_extended_relation(parent, child)!
		if voidptr(child) == voidptr(parent) { return failure('generic cannot extend itself') }
	}
	mut target := unsafe { parent }
	mut node := target.reverse_children
	if !isnil(node) { target.generation++ }
	target.reverse_children = unsafe { nil }
	for !isnil(node) {
		next := node.next_parent
		vm.goops_release_extended_edge(node, false)
		node = next
	}
	for i := children.len - 1; i >= 0; i-- {
		vm.goops_attach_extended_child(target, vm.checked_goops_generic(children[i])!, false)
	}
}

fn (mut vm VM) goops_copy_extended_children(source &GoopsGeneric, target &GoopsGeneric) ! {
	mut children := []Value{}
	mut node := source.reverse_children
	for !isnil(node) {
		if _ := node.parent.get() {
			if child := node.child.get() {
				children << child.goops_generic_data_pointer().public_value
			}
		}
		node = node.next_parent
	}
	defer { unsafe { children.free() } }
	vm.goops_set_extended_children(target, children)!
}
