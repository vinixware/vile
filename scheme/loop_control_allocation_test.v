module scheme

import arena

fn test_break_iteration_count_does_not_add_allocation_or_exit_markers() {
	mut region := arena.new()
	region.push()
	defer {
		region.pop()
		region.free()
	}
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 4 }) or { panic(err.msg()) }
	vm.eval('(define (run n)
   (do ((i 0 (+ i 1))) ((> i n) missing) (if (= i n) (break))) 42)') or { panic(err.msg()) }
	run := vm.lookup('run') or { panic(err.msg()) }
	mut arguments := [integer(1)]
	vm.call(run, arguments) or { panic(err.msg()) }
	mut fixed := 0
	for n in [1, 101, 10001] {
		container_store_validated(mut arguments, 0, integer(n))
		before := region.used()
		assert vm.call(run, arguments) or { panic(err.msg()) }.as_integer() or { panic(err.msg()) } == 42
		allocated := region.used() - before
		if fixed == 0 { fixed = allocated }
		assert allocated == fixed, '${n} iterations: ${allocated} bytes, expected fixed ${fixed}'
	}
}
