module scheme

import arena
import context

fn dispatch_empty_error(mut _vm VM, _args []Value) !Value {
	return IError(none)
}

// A V Result's failure flag is independent of the dynamic IError payload.
// Neither ordinary nor controlled dispatch may mistake a none payload for success.
fn test_dispatch_preserves_failed_native_result_with_none_error_payload() {
	for controlled in [false, true] {
		for alt in [false, true] {
			mut vm := new()
			vm.register('empty-error', dispatch_empty_error) or { panic(err.msg()) }
			vm.eval('(define observed #f)') or { panic(err.msg()) }
			work := fn [alt] (mut vm VM) !Value {
				return if alt {
					vm.eval_alt('empty-error()\nobserved = #t')
				} else {
					vm.eval('(empty-error) (set! observed #t)')
				}
			}
			mut background := context.background()
			mut ctx, cancel := context.with_cancel(mut background)
			if controlled {
				if _ := vm.with_context(mut ctx, work) {
					assert false, 'controlled native failure was swallowed: alt=${alt}'
				}
			} else {
				if _ := work(mut vm) {
					assert false, 'ordinary native failure was swallowed: alt=${alt}'
				}
			}
			cancel()
			assert vm.active.len == 0
			assert !vm.eval('observed') or { panic(err.msg()) }.is_true()
			assert (vm.eval('(+ 20 22)') or { panic(err.msg()) }).whole() == 42
		}
	}
}

fn test_dispatch_tail_loop_retained_allocation_is_independent_of_instruction_count() {
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 8 }) or { panic(err.msg()) }
	vm.eval('(define (allocation-loop n acc) (if (= n 0) acc (allocation-loop (- n 1) (+ acc n))))') or { panic(err.msg()) }
	procedure := vm.lookup('allocation-loop') or { panic(err.msg()) }
	mut region := arena.new(chunk_size: 1048576)
	region.push()
	defer {
		region.pop()
		region.free()
	}
	vm.call(procedure, [integer(100), integer(0)]) or { panic(err.msg()) }
	mut retained := []int{cap: 2}
	for count in [1000, 100000] {
		args := [integer(count), integer(0)]
		before := region.used()
		value := vm.call(procedure, args) or { panic(err.msg()) }
		retained << region.used() - before
		assert value.whole() == i64(count) * (count + 1) / 2
	}
	// Entry/frame storage is bounded. Executing 100 times more instructions must
	// not allocate an error box (or any other object) on every instruction.
	assert retained[0] <= 4096, retained.str()
	assert retained[1] <= retained[0] + 512, retained.str()
}
