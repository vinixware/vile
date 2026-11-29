module scheme

import arena

fn check_bounded_cached_activation(mut vm VM, variant int) ! {
	count := if variant == 0 { 0 } else if variant in [3, 6] { 12 } else { 2 }
	mut slots := value_storage(if variant == 6 { 16 } else { count })
	for i in 0 .. slots.len { container_store_validated(mut slots, i, integer(42)) }
	if variant == 6 { unsafe { slots.len = 2 } }
	original := &Environment{ slots: slots, escaped: variant == 4 }
	spare := &Environment{ slots: value_storage(count) }
	mut machine := Machine{}
	mut parent := unsafe { &Environment(nil) }
	mut expected := original
	mut tail := true
	match variant {
		0 { expected = unsafe { nil } }
		1, 6 { machine.env = original }
		2 {
			machine.spares[count] = original
			machine.cached = 1
			tail = false
		}
		3 {
			machine.wide_spares = original
			machine.cached = 1
			tail = false
		}
		4, 5 {
			machine.env = original
			machine.spares[count] = spare
			machine.cached = 1
			parent = original
			expected = spare
		}
		else { panic('invalid activation cache case') }
	}
	function := &Function{ code: &Code{}, slot_count: count, capture_depth: if isnil(parent) { 0 } else { 1 } }
	procedure := &Procedure{ owner: vm.owner, mode: .closure, function: function, env: parent }
	mut denied := arena.new(limits: arena.ChunkLimits{ max_live_bytes: 0 })
	denied.push()
	scope := machine.checked_activation(vm, procedure, tail) or {
		denied.pop()
		denied.free()
		return err
	}
	restored := denied.is_current()
	denied.pop()
	denied.free()
	assert restored
	assert voidptr(scope) == voidptr(expected)
	if variant > 0 {
		assert scope.slots.len == count
		assert voidptr(scope.parent) == voidptr(parent)
		for value in scope.slots { assert value.tag == .uninitialized }
	}
	if variant in [4, 5] {
		for value in original.slots { assert value.as_integer()! == 42 }
		assert isnil(original.parent)
	}
}

fn test_bounded_activation_reuses_storage_under_zero_allocation_budget_and_keeps_parents() {
	mut instance := new_bounded(Options{}, arena.ChunkLimits{ max_live_bytes: 8 * 1024 * 1024 })!
	defer { instance.close() or { panic(err) } }
	instance.run(fn (mut vm VM) !Value {
		for variant in 0 .. 7 { check_bounded_cached_activation(mut vm, variant)! }
		return integer(42)
	})!
}
