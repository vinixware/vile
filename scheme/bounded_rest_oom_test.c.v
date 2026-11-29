module scheme

import arena

#flag -I @VMODROOT/scheme/testdata/bounded_oom
#include "deny_large.h"

fn C.vile_bounded_set_deny(int)

fn large_rest_packet(procedure Value, mut inputs arena.Arena) []Value {
	inputs.push()
	defer { inputs.pop() }
	mut stack := []Value{len: 1024 * 1024 + 1, init: integer(7)}
	container_store_validated(mut stack, 0, procedure)
	return stack
}

fn reject_large_rest(mut vm VM, source string, physical bool, packet []Value) !Value {
	procedure := vm.eval(source)!
	p := procedure.procedure_pointer()
	caller := &Function{ code: &Code{} }
	parent := &Environment{ slots: [integer(41)], escaped: true }
	mut scope := &Environment{ slots: value_storage(p.function.slot_count) }
	mut stack := unsafe { packet }
	container_store_validated(mut stack, 0, procedure)
	mut machine := Machine{
		function: caller
		env: parent
		stack: stack
		frames: []CallFrame{cap: 1}
		cached: 1
	}
	machine.spares[p.function.slot_count] = scope
	before, _ := v_arena_stats(v_arena_current())
	if physical { C.vile_bounded_set_deny(1) }
	defer { C.vile_bounded_set_deny(0) }
	mut rejected := ?IError(none)
	machine.apply(mut vm, stack.len - 1, false) or { rejected = err }
	C.vile_bounded_set_deny(0)
	after, _ := v_arena_stats(v_arena_current())
	err := rejected or { return error('oversized rest list unexpectedly succeeded') }
	assert err is ResourceLimitRequest
	if err is ResourceLimitRequest {
		assert err.kind == if physical { ResourceLimitKind.vm_allocation } else { ResourceLimitKind.vm_chunk_bytes }
	}
	assert before == after
	assert voidptr(machine.function) == voidptr(caller)
	assert voidptr(machine.env) == voidptr(parent)
	assert machine.frames.len == 0
	assert machine.stack.len == stack.len
	assert parent.slots[0].as_integer()! == 41
	assert vm.owner.bounded_files.interrupted == none
	return vm.call(vm.lookup('saved')!, [])
}

fn check_large_rest_denial(physical bool) ! {
	for source in ['(lambda (head . rest) rest)', '(lambda* (head #:optional extra #:rest rest) rest)'] {
		// Prepare the host's retained input before entering the bounded VM.
		// Nested arenas inside its callback would inherit the VM's limit.
		mut inputs := arena.new()
		defer { inputs.free() }
		packet := large_rest_packet(unspecified(), mut inputs)
		mut instance := new_bounded(Options{}, arena.ChunkLimits{
			max_live_bytes: if physical { 128 * 1024 * 1024 } else { 8 * 1024 * 1024 }
		})!
		defer { instance.close() or { panic(err) } }
		instance.eval('(define (saved) 42)')!
		assert instance.run(fn [source, physical, packet] (mut vm VM) !Value {
			return reject_large_rest(mut vm, source, physical, packet)
		})!.as_integer()! == 42
		assert instance.eval('(saved)')!.as_integer()! == 42
		assert instance.eval_alt('saved()')!.as_integer()! == 42
	}
}

fn test_large_rest_quota_denial_keeps_the_budget_for_the_next_evaluation() {
	check_large_rest_denial(false)!
}

fn test_large_rest_physical_denial_keeps_the_budget_for_the_native_caller() {
	$if gcboehm ? { return }
	check_large_rest_denial(true)!
}
