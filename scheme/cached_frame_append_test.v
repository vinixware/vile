module scheme

fn cached_frame_test_machine(mut vm VM, count int, capacity int) !&Machine {
	callee := vm.eval('(lambda(x)(+ x 1))')!
	caller := vm.eval('(lambda()0)')!.procedure_pointer().function
	env := &Environment{}
	mut frames := []CallFrame{cap: capacity}
	for i in 0 .. count {
		frames << CallFrame{function: caller, env: env, ip: i + 1, base: i + 2}
	}
	return &Machine{function: caller, env: env, ip: 7, base: 2, steps: 9,
		stack: [callee, integer(42)], frames: frames}
}

fn test_cached_frame_append_preserves_owned_buffer_snapshot_and_caller_registers() {
	mut vm := new_with_options(Options{max_steps: 0, max_frames: 0})!
	mut machine := cached_frame_test_machine(mut vm, 1, 2)!
	before := machine.frames.clone()
	data := machine.frames.data
	function := machine.function
	env := machine.env
	assert machine.enter_cached_closure[PlainMachineLoop](vm, 1, false)
	assert machine.frames.data == data && machine.frames.len == 2 && machine.frames.cap == 2
	assert before.len == 1 && machine.steps == 10
	assert voidptr(machine.frames[0].function) == voidptr(before[0].function)
	assert voidptr(machine.frames[0].env) == voidptr(before[0].env)
	assert machine.frames[0].ip == 1 && machine.frames[0].base == 2
	assert voidptr(machine.frames[1].function) == voidptr(function)
	assert voidptr(machine.frames[1].env) == voidptr(env)
	assert machine.frames[1].ip == 7 && machine.frames[1].base == 2
	assert machine.base == 0 && machine.stack.len == 0 && machine.ip == 0
	assert machine.env.slots[0].whole() == 42
	assert before[0].ip == 1 && before[0].base == 2
}

fn test_cached_frame_append_declines_full_capacity_and_frame_limit_without_mutation() {
	for limited in [false, true] {
		mut vm := new_with_options(Options{max_steps: 0, max_frames: if limited { 1 } else { 0 }})!
		mut machine := cached_frame_test_machine(mut vm, 1, if limited { 2 } else { 1 })!
		data := machine.frames.data
		function := machine.function
		env := machine.env
		assert !machine.enter_cached_closure[PlainMachineLoop](vm, 1, false)
		assert machine.frames.data == data && machine.frames.len == 1
		assert voidptr(machine.function) == voidptr(function) && voidptr(machine.env) == voidptr(env)
		assert machine.steps == 9 && machine.ip == 7 && machine.base == 2
		assert machine.stack.len == 2 && machine.stack[1].whole() == 42
		assert machine.frames[0].ip == 1 && machine.frames[0].base == 2
	}
}

fn test_cached_frame_tail_entry_does_not_require_or_append_a_return_frame() {
	mut vm := new_with_options(Options{max_steps: 0, max_frames: 0})!
	mut machine := cached_frame_test_machine(mut vm, 0, 0)!
	machine.base = 0
	assert machine.enter_cached_closure[PlainMachineLoop](vm, 1, true)
	assert machine.frames.len == 0 && machine.frames.cap == 0
	assert machine.steps == 10 && machine.stack.len == 0
	assert machine.env.slots[0].whole() == 42
}

fn test_cached_frames_survive_capture_then_growth_and_multishot_replay() {
	mut vm := new_with_options(Options{max_steps: 0, max_frames: 0})!
	vm.eval('(define saved #f)
 (define(deep n)(if (= n 0) 0 (+ 1(deep(- n 1)))))
 (define(work bias)
 (+ bias(let((x(call/cc(lambda(k)(set! saved k) 10))))(deep 128) x)))')!
	assert vm.call(vm.lookup('work')!, [integer(5)])!.whole() == 15
	for n in [20, 30] {
		gc_collect()
		assert vm.call(vm.lookup('saved')!, [integer(n)])!.whole() == n + 5
		assert vm.active.len == 0
	}
}
