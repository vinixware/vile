module scheme

import reader

// A macro-introduced identifier may be a free definition-site reference or a
// binding defined by a later staged form. Cache a free reference by namespace
// epoch until that private binding exists. Same-namespace private references
// become ordinary global instructions. Foreign references keep their namespace
// and cache the slot; they never fall through to the caller's global names.
@[heap]
struct GlobalReference {
	fallback           string
	private_namespace  &Namespace = unsafe { nil }
	fallback_namespace &Namespace = unsafe { nil }
	private_key        string
	minimum_globals    int = -1
	minimum_generation u64
mut:
	index             int = -1
	epoch             u64
	declaration_epoch u64
	selected_name     string
	selected_private  bool
	fallback_bound    bool
	fallback_mutable  bool
	private_mutable   bool
	has_assignments   bool
}

fn (mut b Builder) global_reference(binding SyntaxBinding, origin reader.NodeId) {
	b.emit(.global_reference, b.global_reference_index(binding), 0, origin)
}

fn (mut b Builder) assign_global_reference(binding SyntaxBinding, origin reader.NodeId) {
	index := b.global_reference_index(binding)
	slot := b.function.global_slots[index]
	if slot >= 0 {
		b.emit(.assign_resolved_global, index, 0, origin)
		return
	}
	mut reference := unsafe { &GlobalReference(b.function.constants[-slot - 2].pointer()) }
	reference.has_assignments = true
	b.emit(.assign_global_reference, index, 0, origin)
}

fn (mut b Builder) global_reference_index(binding SyntaxBinding) int {
	index := b.name_index(binding.introduced)
	if b.function.global_slots[index] == -1 {
		constant := b.function.constants.len
		b.function.constants << payload_value(.global_reference, &GlobalReference{
			fallback:           binding.name
			private_namespace:  binding.introduced_namespace
			fallback_namespace: binding.namespace
			private_key:        binding.introduced_key
			minimum_globals:    binding.introduced_globals
			minimum_generation: binding.introduced_generation
			index:              binding.global_slot
			fallback_bound:     binding.global_slot >= 0 || report_slot(binding.namespace, binding.global_slot)
			fallback_mutable:   binding.assignable
		})
		// Values below -1 identify this compile-time constant, not a runtime slot.
		b.function.global_slots[index] = -2 - constant
	}
	return index
}

fn (vm &VM) find_global_slot(space &Namespace, name string) ?int {
	if isnil(space) {
		if index := (*vm.bindings)[name] { return index }
	} else {
		if index := space.bindings[name] { return index }
	}
	return none
}

@[direct_array_access]
fn (mut m Machine) load_global_reference(mut vm VM, name_index int, instruction Instruction) ! {
	slot, private_binding := m.global_reference_slot(mut vm, name_index)!
	if slot < 0 {
		// Only an immutable report fallback can encode a nonabsolute slot. Its
		// original value is stable even when the root standard name is reassigned.
		m.push(vm.pristine_standard(-slot - 2))
		return
	}
	if private_binding {
		container_store_validated(mut m.function.instructions, m.ip - 1, Instruction{ ...instruction, op: .global })
	}
	m.push(vm.read_global(slot))
}

@[direct_array_access]
fn (mut m Machine) assign_global_reference(mut vm VM, name_index int, instruction Instruction) ! {
	slot, private_binding := m.global_reference_slot(mut vm, name_index)!
	if private_binding {
		// A same-namespace reference with assignments is patched only after
		// resolution established that this original binding was mutable.
		container_store_validated(mut m.function.instructions, m.ip - 1, Instruction{ ...instruction, op: .assign_resolved_global })
	} else {
		constant := -m.function.global_slots[name_index] - 2
		reference := unsafe { &GlobalReference(m.function.constants[constant].pointer()) }
		space := if reference.selected_private {
			reference.private_namespace
		} else {
			reference.fallback_namespace
		}
		name := if reference.selected_private {
			if reference.selected_name != '' {
				reference.selected_name
			} else {
				m.function.names[name_index]
			}
		} else {
			reference.fallback
		}
		writable := if reference.selected_private {
			reference.private_mutable
		} else {
			reference.fallback_mutable
		}
		if !writable { vm.check_assignment_in(space, name)! }
	}
	vm.replace_global(slot, m.pop_value())
	m.push(unspecified())
}

@[direct_array_access]
fn (mut m Machine) global_reference_slot(mut vm VM, name_index int) !(int, bool) {
	mut slot := m.function.global_slots[name_index]
	if slot < 0 {
		constant := -slot - 2
		mut reference := unsafe { &GlobalReference(m.function.constants[constant].pointer()) }
		if reference.index >= 0 && (reference.selected_private || (reference.epoch == vm.binding_epoch && reference.declaration_epoch == vm.owner.syntax_generation)) {
			return reference.index, false
		}
		private_slot, private_name := vm.eligible_private_reference(reference, m.function.names[name_index])
		if private_slot >= 0 {
			slot = private_slot
			writable := vm.assignment_permitted_in(reference.private_namespace, private_name)
			if voidptr(reference.private_namespace) != voidptr(m.function.code.namespace) || (!writable && reference.has_assignments) {
				reference.index = slot
				reference.epoch = vm.binding_epoch
				reference.selected_private = true
				reference.selected_name = private_name
				reference.private_mutable = writable
				return slot, false
			}
			m.function.global_slots[name_index] = slot
			// Other instructions for this name now see a positive stable slot;
			// none needs the deferred-reference payload or its fallback name.
			container_store_validated(mut m.function.constants, constant, unspecified())
		} else {
			if !reference.fallback_bound {
				reference.index = vm.global_index_in(reference.fallback_namespace, reference.fallback)!
				reference.fallback_bound = true
				reference.fallback_mutable = vm.assignment_permitted_in(reference.fallback_namespace, reference.fallback)
			}
			reference.epoch = vm.binding_epoch
			reference.declaration_epoch = vm.owner.syntax_generation
			reference.selected_private = false
			return reference.index, false
		}
	}
	return slot, true
}

fn (vm &VM) eligible_private_reference(reference &GlobalReference, exact string) (int, string) {
	if slot := vm.find_global_slot(reference.private_namespace, exact) {
		if syntax_declaration_is_new(vm.owner, reference.private_namespace, exact, slot, reference.minimum_globals, reference.minimum_generation)
			|| (reference.fallback_bound && reference.index == slot) {
			return slot, exact
		}
	}
	if reference.private_key != '' && reference.private_key != exact {
		if slot := vm.find_global_slot(reference.private_namespace, reference.private_key) {
			if syntax_declaration_is_new(vm.owner, reference.private_namespace, reference.private_key, slot, reference.minimum_globals, reference.minimum_generation)
				|| (reference.fallback_bound && reference.index == slot) {
				return slot, reference.private_key
			}
		}
	}
	return -1, ''
}
