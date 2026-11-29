module scheme

struct GoopsMethodsView {
	values    []&GoopsMethod
	temporary bool
}

fn (view GoopsMethodsView) release() {
	if view.temporary {
		mut values := unsafe { view.values }
		unsafe { values.free() }
	}
}

struct GoopsCollectedMethods {
	values       []&GoopsMethod
	dependencies []&GoopsGeneric
	generations  []u64
}

fn (collected GoopsCollectedMethods) release() {
	mut values := unsafe { collected.values }
	mut dependencies := unsafe { collected.dependencies }
	mut generations := unsafe { collected.generations }
	unsafe {
		values.free()
		dependencies.free()
		generations.free()
	}
}

struct GoopsBorrowedMethods {
	generic   &GoopsGeneric
	collected GoopsCollectedMethods
}

fn goops_method_dependencies_valid(dependencies []&GoopsGeneric, generations []u64) bool {
	if dependencies.len == 0 || dependencies.len != generations.len { return false }
	for i, dependency in dependencies {
		if dependency.generation != generations[i] { return false }
	}
	return true
}

fn (vm &VM) goops_cached_method_view(generic &GoopsGeneric) !GoopsMethodsView {
	if goops_method_dependencies_valid(generic.extends_dependencies, generic.extends_generations) {
		return GoopsMethodsView{ values: generic.effective_methods }
	}
	if v_arena_current() != generic.allocation_owner && vm.active.len > 0 {
		mut machine := vm.active[vm.active.len - 1]
		if machine.goops_cache_owner == v_arena_current() {
			return machine.goops_borrowed_methods(vm, generic)
		}
	}
	collected := vm.goops_collect_methods(generic)!
	if v_arena_current() != generic.allocation_owner {
		mut dependencies := unsafe { collected.dependencies }
		mut generations := unsafe { collected.generations }
		unsafe {
			dependencies.free()
			generations.free()
		}
		return GoopsMethodsView{ values: collected.values, temporary: true }
	}
	// Only the allocation owner can replace these retained headers. Borrowed
	// entries keep their scratch in the Machine and never publish child storage.
	mut target := unsafe { generic }
	unsafe {
		target.effective_methods.free()
		target.extends_dependencies.free()
		target.extends_generations.free()
	}
	target.effective_methods = collected.values
	target.extends_dependencies = collected.dependencies
	target.extends_generations = collected.generations
	return GoopsMethodsView{ values: target.effective_methods }
}

fn (mut m Machine) goops_borrowed_methods(vm &VM, generic &GoopsGeneric) !GoopsMethodsView {
	for index, entry in m.goops_borrowed_cache {
		if voidptr(entry.generic) != voidptr(generic) { continue }
		if goops_method_dependencies_valid(entry.collected.dependencies, entry.collected.generations) {
			return GoopsMethodsView{ values: entry.collected.values }
		}
		collected := vm.goops_collect_methods(generic)!
		entry.collected.release()
		container_store_validated(mut m.goops_borrowed_cache, index,
			GoopsBorrowedMethods{ generic: generic, collected: collected })
		return GoopsMethodsView{ values: collected.values }
	}
	collected := vm.goops_collect_methods(generic)!
	m.goops_borrowed_cache << GoopsBorrowedMethods{ generic: generic, collected: collected }
	return GoopsMethodsView{ values: collected.values }
}

fn (mut m Machine) cleanup_goops_method_cache() {
	for entry in m.goops_borrowed_cache { entry.collected.release() }
	unsafe { m.goops_borrowed_cache.free() }
	m.goops_borrowed_cache = []GoopsBorrowedMethods{}
}
