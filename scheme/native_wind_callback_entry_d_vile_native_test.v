module scheme

fn test_native_wind_callbacks_keep_backend_priority() {
	mut vm := new_with_options(Options{max_steps: 0, max_frames: 0})!
	vm.eval('(define(before)1)(define(body)42)(define(after)3)')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		assert vm.eval('(dynamic-wind before body after)')!.whole() == 42
		hits, deopts := vm.native_execution_stats()
		assert hits == 3 && deopts == 0
		return unspecified()
	})!
}

fn test_native_wind_fallback_keeps_replay_after_scope_cleanup() {
	mut vm := new_with_options(Options{max_steps: 0, max_frames: 0})!
	vm.eval('(define saved #f)(define path(list))
 (define(before)(set! path(cons 1 path)))
 (define(body)(call/cc(lambda(k)(set! saved k) 42)))
 (define(after)(set! path(cons 3 path)))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		assert vm.eval('(dynamic-wind before body after)')!.whole() == 42
		return unspecified()
	})!
	gc_collect()
	assert vm.call(vm.lookup('saved')!, [integer(99)])!.whole() == 99
	assert write(vm.eval('(reverse path)')!)! == '(1 3 1 3)'
	assert vm.active.len == 0
}
