module scheme

fn test_native_binding_guards_reuse_checks_but_refresh_arguments_and_global_scalars() {
	mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
	vm.eval('(define offset 0) (define (work x)(+ x offset))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		result := vm.eval('(let loop ((i 0)(total 0))
 (if (< i 100) (begin (procedure? work) (loop (+ i 1) (+ total (work i)))) total))')!
		assert result.whole() == 4950
		scope := unsafe { &NativeScope(vm.native_execution_scope) }
		assert scope.hits == 100 && scope.guard_checks == 1
		assert vm.eval('(list (work 1) (begin (set! offset 41) (work 1)))')!.tag == .pair
		assert vm.call(vm.lookup('work')!, [integer(1)])!.whole() == 42
		return unspecified()
	})!
}

fn test_native_binding_guards_follow_closure_and_primitive_rebindings_in_one_machine() {
	mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
	vm.eval('(define (helper x)(+ x 1)) (define (work x)(helper x))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		result := vm.eval('(list (work 1)
 (begin (set! helper (lambda(x)(+ x 9))) (work 1))
 (begin (set! + -) (work 1)))')!
		assert write(result)! == '(2 10 -8)'
		scope := unsafe { &NativeScope(vm.native_execution_scope) }
		assert scope.guard_checks >= 3
		return unspecified()
	})!
}

fn test_native_binding_guards_never_cache_live_captured_cells() {
	mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
	vm.eval('(define accessors (let ((n 1)) (list (lambda(x)(+ x n)) (lambda(x)(set! n x)))))
 (define getter (car accessors)) (define setter (cadr accessors))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		scope := unsafe { &NativeScope(vm.native_execution_scope) }
		revision := scope.binding_revision
		result := vm.eval('(list (getter 1) (begin (setter 41) (getter 1)))')!
		assert write(result)! == '(2 42)'
		assert scope.binding_revision == revision
		assert scope.hits == 2 && scope.guard_checks == 1
		return unspecified()
	})!
}

fn test_native_binding_guards_observe_primitive_protocol_installation_and_reset() {
	mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
	vm.eval('(define (work x y)(+ x y))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		assert vm.call(vm.lookup('work')!, [integer(40),integer(2)])!.whole() == 42
		scope := unsafe { &NativeScope(vm.native_execution_scope) }
		before := scope.binding_revision
		first := vm.goops_primitive_generic(vm.lookup('+')!, true)!
		assert scope.binding_revision != before
		assert vm.call(vm.lookup('work')!, [integer(40),integer(2)])!.whole() == 42
		assert scope.hits == 1
		reset_before := scope.binding_revision
		second := vm.goops_primitive_generic(vm.lookup('+')!, true)!
		assert first.pointer() != second.pointer() && scope.binding_revision != reset_before
		assert vm.call(vm.lookup('work')!, [integer(40),integer(2)])!.whole() == 42
		assert scope.hits == 1
		return unspecified()
	})!
}

fn test_native_binding_revision_wrap_invalidates_plans_and_saturated_syntax_never_caches() {
	mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
	vm.eval('(define offset 1) (define (work x)(+ x offset))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		assert vm.call(vm.lookup('work')!, [integer(40)])!.whole() == 41
		mut scope := unsafe { &NativeScope(vm.native_execution_scope) }
		assert scope.plans.len == 1 && scope.plans[0].guards_valid
		scope.binding_revision = ~u64(0)
		vm.replace_global(vm.global_index('offset')!, integer(2))
		assert scope.binding_revision == 0 && !scope.plans[0].guards_valid
		assert vm.call(vm.lookup('work')!, [integer(40)])!.whole() == 42
		assert scope.plans[0].guards_valid
		checks := scope.guard_checks
		mut owner := vm.owner
		owner.syntax_generation = ~u64(0)
		assert vm.call(vm.lookup('work')!, [integer(40)])!.whole() == 42
		assert vm.call(vm.lookup('work')!, [integer(40)])!.whole() == 42
		assert scope.guard_checks == checks + 2
		return unspecified()
	})!
}
