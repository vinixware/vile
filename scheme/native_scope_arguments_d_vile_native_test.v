module scheme

fn test_native_scope_arguments_lower_parallel_and_nontail_bindings() {
	mut vm := new_with_options(Options{max_steps: 0, max_frames: 0})!
	vm.eval('(define(work x)
 (+ (let ((a(+ x 1))(b(* x 2))) (+ a b x))
    (let ((v(+ x 3))) (* v 2))))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		assert vm.call(vm.lookup('work')!, [integer(10)])!.whole() == 67
		assert vm.call(vm.lookup('work')!, [integer(20)])!.whole() == 127
		hits, deopts := vm.native_execution_stats()
		assert hits == 2 && deopts == 0
		return unspecified()
	})!
}

fn test_native_scope_arguments_fallback_keeps_initializer_continuations() {
	mut vm := new_with_options(Options{max_steps: 0, max_frames: 0})!
	vm.eval('(define saved #f)(define(work x)
 (let ((a(call/cc(lambda(k)(set! saved k) x)))(b(+ x 2))) (+ a b x)))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		assert vm.call(vm.lookup('work')!, [integer(10)])!.whole() == 32
		gc_collect()
		assert vm.call(vm.lookup('saved')!, [integer(20)])!.whole() == 42
		assert vm.call(vm.lookup('saved')!, [integer(30)])!.whole() == 52
		return unspecified()
	})!
}

fn test_native_map_callbacks_keep_backend_priority_over_cached_vm_entry() {
	mut vm := new_with_options(Options{max_steps: 0, max_frames: 0})!
	vm.eval('(define(twice x)(* x 2))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		assert write(vm.eval("(map twice '(1 2 3))")!)! == '(2 4 6)'
		hits, deopts := vm.native_execution_stats()
		assert hits == 3 && deopts == 0
		return unspecified()
	})!
}
