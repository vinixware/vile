module scheme

import arena

fn test_return_calls_through_immediate_binding_scopes_reuse_abandoned_helpers() {
	mut owner := arena.new()
	owner.push()
	defer {
		owner.pop()
		owner.free()
	}
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 4 })!
	procedure := vm.eval('(define (run n total)
		(if (= n 0) total
		 (begin (let () (define next (- n 1))
		  (return (run next (+ total 1)))) unreachable))) run')!
	mut args := [integer(8), integer(0)]
	assert vm.call(procedure, args)!.as_integer()! == 8
	mut fixed := -1
	for count in [1, 101, 10001] {
		container_store_validated(mut args, 0, integer(count))
		before := owner.used()
		assert vm.call(procedure, args)!.as_integer()! == count
		used := owner.used() - before
		if fixed < 0 { fixed = used }
		assert used == fixed, '${count} return calls used ${used} bytes; expected fixed ${fixed}'
	}
}
