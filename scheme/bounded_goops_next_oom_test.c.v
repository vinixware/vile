module scheme

import arena

#flag -I @VMODROOT/scheme/testdata/bounded_oom
#include "deny_large.h"

fn C.vile_bounded_set_deny(int)

fn next_keyword_packet(mut inputs arena.Arena) []Value {
	inputs.push()
	defer { inputs.pop() }
	return []Value{len: 1024 * 1024 + 2, init: integer(7)}
}

fn check_large_next_packet(physical bool) ! {
	mut inputs := arena.new()
	defer { inputs.free() }
	packet := next_keyword_packet(mut inputs)
	mut instance := new_bounded(Options{}, arena.ChunkLimits{
		max_live_bytes: if physical { 128 * 1024 * 1024 } else { 8 * 1024 * 1024 }
	})!
	defer { instance.close() or { panic(err) } }
	instance.eval('(define (saved) 42)')!
	assert instance.run(fn [packet, physical] (mut vm VM) !Value {
		method := vm.eval('(method* ((x <number>) #:key k) (next-method))')!.goops_method_pointer()
		function := method.procedure.procedure_pointer().function
		next := vm.eval('(lambda args args)')!
		key := vm.eval('#:k')!
		mut stack := unsafe { packet }
		container_store_validated(mut stack, 0, method.procedure)
		for index := 2; index < stack.len; index += 2 {
			container_store_validated(mut stack, index, key)
		}
		parent := &Environment{ slots: [integer(41)] }
		mut scope := &Environment{ parent: parent, slots: value_storage(function.slot_count) }
		mut machine := Machine{ stack: stack, goops_pending_next: next }
		before, _ := v_arena_stats(v_arena_current())
		if physical { C.vile_bounded_set_deny(1) }
		defer { C.vile_bounded_set_deny(0) }
		mut rejected := ?IError(none)
		machine.bind_goops_next(vm, mut scope, function, 0, stack.len - 1, 1) or { rejected = err }
		C.vile_bounded_set_deny(0)
		after, _ := v_arena_stats(v_arena_current())
		err := rejected or { return error('oversized next-method packet unexpectedly succeeded') }
		assert err is ResourceLimitRequest
		if err is ResourceLimitRequest {
			assert err.kind == if physical { ResourceLimitKind.vm_allocation } else { ResourceLimitKind.vm_chunk_bytes }
		}
		assert before == after
		assert !scope.escaped && !parent.escaped
		assert scope.slots[function.goops_next_slot].tag == .unspecified
		assert eqv(machine.goops_pending_next, next)
		assert vm.owner.bounded_files.interrupted == none
		return vm.call(vm.lookup('saved')!, [])
	})!.as_integer()! == 42
	assert instance.eval('(saved)')!.as_integer()! == 42
	assert instance.eval_alt('saved()')!.as_integer()! == 42
}

fn test_denied_large_next_keyword_packet_keeps_the_remaining_arena_budget() {
	check_large_next_packet(false)!
}

fn test_denied_next_keyword_backing_allocation_keeps_the_vm_reusable() {
	$if gcboehm ? { return }
	check_large_next_packet(true)!
}
