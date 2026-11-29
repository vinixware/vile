module scheme

import arena

fn test_warm_owned_arena_callbacks_reuse_storage_without_arena_growth() {
	mut owner := arena.new()
	owner.push()
	mut vm := new()
	callback := vm.eval('(let ((n 0)) (lambda (delta extra)
		(set! n (+ n delta extra)) n))') or { panic(err) }
	args := [integer(1), integer(0)]
	for n in 1 .. 9 {
		assert vm.call(callback, args) or { panic(err) }.whole() == n
	}
	before := owner.used()
	for n in 1 .. 513 {
		assert vm.call_small(callback, integer(1), integer(0), 2) or { panic(err) }.whole() == 8 + 2 * n - 1
		assert vm.call(callback, args) or { panic(err) }.whole() == 8 + 2 * n
	}
	assert owner.used() == before
	assert vm.active.len == 0
	owner.pop()
	owner.free()
}

fn test_warm_heap_entry_survives_borrowed_arena_callbacks_and_release() {
	mut vm := new()
	callback := vm.eval('(let ((n 0)) (lambda (delta)
		(set! n (+ n delta)) n))') or { panic(err) }
	assert vm.call(callback, [integer(1)]) or { panic(err) }.whole() == 1
	for n in 1 .. 17 {
		mut borrowed := arena.new()
		borrowed.push()
		assert vm.call_small(callback, integer(1), Value{}, 1) or { panic(err) }.whole() == 2 * n
		borrowed.pop()
		borrowed.free()
		gc_collect()
		assert vm.call(callback, [integer(1)]) or { panic(err) }.whole() == 2 * n + 1
	}
	assert vm.active.len == 0
}

fn test_reused_entries_restart_instruction_limits_after_success_and_failure() {
	mut vm := new_with_options(Options{ max_steps: 100 }) or { panic(err) }
	callback := vm.eval('(lambda (n) (let loop ((i n))
		(if (= i 0) 42 (loop (- i 1)))))') or { panic(err) }
	for _ in 0 .. 16 {
		assert vm.call(callback, [integer(3)]) or { panic(err) }.whole() == 42
	}
	if _ := vm.call_small(callback, integer(100), Value{}, 1) {
		assert false
	} else {
		assert err.msg().contains('step limit')
	}
	for _ in 0 .. 16 {
		assert vm.call_small(callback, integer(3), Value{}, 1) or { panic(err) }.whole() == 42
	}
	assert vm.active.len == 0
}

fn test_warm_bounded_call_denial_before_publication_keeps_vm_reusable() {
	// The host owns these arguments independently of the VM's chunk budget.
	mut inputs := arena.new()
	inputs.push()
	args := []Value{len: 1024 * 1024, init: integer(7)}
	inputs.pop()
	mut instance := new_bounded(Options{}, arena.ChunkLimits{ max_live_bytes: 8 * 1024 * 1024 }) or { panic(err) }
	callback := instance.eval('(lambda (a b) (+ a b))') or { panic(err) }
	for _ in 0 .. 8 {
		assert instance.call(callback, [integer(20), integer(22)]) or { panic(err) }.whole() == 42
	}
	if _ := instance.call(callback, args) {
		assert false
	} else {
		assert err is ResourceLimitRequest
		if err is ResourceLimitRequest { assert err.kind == .vm_chunk_bytes }
	}
	assert instance.vm.active.len == 0
	assert instance.call(callback, [integer(20), integer(22)]) or { panic(err) }.whole() == 42
	instance.close() or { panic(err) }
	inputs.free()
}
