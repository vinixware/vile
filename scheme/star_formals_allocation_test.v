module scheme

import arena

fn test_lambda_star_tail_binding_uses_fixed_arena_storage() {
	for source in [
		'(define* (run n #:optional (acc 0)) (if (= n 0) acc (run (- n 1) (+ acc 1))))',
		'(define* (run n #:key (acc 0)) (if (= n 0) acc (run (- n 1) #:acc (+ acc 1))))',
	] {
		star_allocation_fixed(source)
	}
}

fn star_allocation_fixed(source string) {
	mut region := arena.new()
	region.push()
	defer {
		region.pop()
		region.free()
	}
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 4 }) or { panic(err) }
	vm.eval(source) or { panic(err) }
	run := vm.lookup('run') or { panic(err) }
	mut arguments := [integer(1)]
	vm.call(run, arguments) or { panic(err) }
	mut fixed := -1
	for count in [1, 101, 10001] {
		container_store_validated(mut arguments, 0, integer(count))
		before := region.used()
		value := vm.call(run, arguments) or { panic(err) }
		assert value.whole() == count
		used := region.used() - before
		if fixed < 0 { fixed = used }
		assert used == fixed, '${source}: ${count} calls used ${used}, expected ${fixed}'
	}
}
