module scheme

fn (vm &VM) goops_invalidate_method_container(value Value, method &GoopsMethod) {
	if value.tag != .procedure || value.procedure_pointer().mode !in [.goops_generic, .goops_make,
		.goops_accessor, .goops_generic_setter] {
		return
	}
	mut generic := vm.checked_goops_generic(value) or { return }
	for candidate in generic.methods {
		if voidptr(candidate) == voidptr(method) {
			generic.generation++
			return
		}
	}
}

// A shared method can acquire a new generic-function backlink when an accessor
// is made. The standard constructor guards must also observe edits through such
// an alias, even though that backlink no longer names the original container.
fn (vm &VM) goops_method_changed(method &GoopsMethod, previous_generic Value) {
	vm.goops_invalidate_method_container(previous_generic, method)
	vm.goops_invalidate_method_container(method.generic, method)
	if vm.goops.protocols_ready {
		vm.goops_invalidate_method_container(vm.goops.make_instance, method)
		vm.goops_invalidate_method_container(vm.goops.initialize, method)
		vm.goops_invalidate_method_container(vm.goops.allocate_instance, method)
	}
}
