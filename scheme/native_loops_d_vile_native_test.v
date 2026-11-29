module scheme

fn test_native_named_loop_keeps_initializer_order_and_outer_bindings() {
	mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
	vm.eval('(define (work x)
 (+ (let loop ((a (begin(set! x (+ x 1)) x)) (b (begin(set! x (* x 2)) x)))
      (if (= a 0) b (loop (- a 1) (+ b a)))) x))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		assert vm.call(vm.lookup('work')!,[integer(1)])!.whole() == 11
		assert vm.call(vm.lookup('work')!,[integer(2)])!.whole() == 18
		scope := unsafe { &NativeScope(vm.native_execution_scope) }
		assert scope.hits == 2 && scope.deopts == 0
		assert scope.plans.len == 1 && scope.plans[0].root == vm.lookup('work')!.procedure_pointer().function
		return unspecified()
	})!
}

fn test_native_named_loop_flattens_tail_recursion_through_lexical_helpers() {
	mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
	vm.eval('(define (make bias)(lambda(n)
 (let loop ((i n)(sum 0))
  (if (= i 0) sum (let ((x (+ i bias)))
   (let ((y (+ x 1))) (loop (- i 1) (+ sum x y))))))))
 (define work (make 3))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		assert vm.call(vm.lookup('work')!,[integer(4096)])!.whole() == 16809984
		scope := unsafe { &NativeScope(vm.native_execution_scope) }
		assert scope.hits == 1 && scope.deopts == 0
		assert scope.plans[0].root == vm.lookup('work')!.procedure_pointer().function
		return unspecified()
	})!
}

fn test_native_named_loops_keep_nested_and_sequential_call_frames_separate() {
	mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
	vm.eval('(define (work n)
 (+ (let first ((i n)(sum 0)) (if (= i 0) sum (first (- i 1) (+ sum i))))
    (let outer ((i n)(sum 0))
     (if (= i 0) sum
      (let ((step (let inner ((j i)(s 0))
                    (if (= j 0) s (inner (- j 1) (+ s j))))))
       (outer (- i 1) (+ sum step)))))))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		assert vm.call(vm.lookup('work')!,[integer(10)])!.whole() == 275
		scope := unsafe { &NativeScope(vm.native_execution_scope) }
		assert scope.hits == 1 && scope.deopts == 0
		assert scope.plans[0].root == vm.lookup('work')!.procedure_pointer().function
		return unspecified()
	})!
}

fn test_native_named_loop_nontail_recursion_preserves_pending_caller_values() {
	mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
	vm.eval('(define (direct n)(+ 100 (let loop ((i n)) (if (= i 0) 0 (+ i (loop (- i 1)))))))
 (define (helper n)(+ 100 (let loop ((i n))
  (if (= i 0) 0 (+ (let ((unused 0)) (loop (- i 1))) i)))))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		for name in ['direct','helper'] {
			root := vm.lookup(name)!
			assert vm.call(root,[integer(10)])!.whole() == 155
			scope := unsafe { &NativeScope(vm.native_execution_scope) }
			for plan in scope.plans { assert plan.root != root.procedure_pointer().function }
		}
		return unspecified()
	})!
}

fn test_native_named_loop_tail_barrier_preserves_outer_work_after_inner_calls() {
	mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
	vm.eval('(define (work n)
 (let outer ((i n))
  (if (= i 0) 0
   (+ (let inner ((j 0)) (if (= j 0) (outer (- i 1)) (inner 0))) i))))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		assert vm.call(vm.lookup('work')!,[integer(10)])!.whole() == 55
		return unspecified()
	})!
}

fn test_native_named_loop_escape_and_self_rebinding_use_original_vm_locations() {
	mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
	vm.eval('(define (escape n)(let loop ((i n)) (if (= i 0) loop (loop (- i 1)))))
 (define (replace)(let loop ((i 0)) (set! loop (lambda(x)(+ x 41))) (loop 1)))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		loop := vm.call(vm.lookup('escape')!,[integer(3)])!
		assert loop.tag == .procedure
		assert vm.call(loop,[integer(0)])!.pointer() == loop.pointer()
		assert vm.call(vm.lookup('replace')!,[])!.whole() == 42
		return unspecified()
	})!
}

fn test_native_named_loop_reinitializes_internal_definitions_before_replay() {
	mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
	vm.eval('(define (work v)(let loop ((i 0))
 (if (= i 0) 0 x) (define x 99)
 (vector-set! v 0 (+ 1 (vector-ref v 0))) (loop (+ i 1))))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		v := vector([integer(0)])
		if _ := vm.call(vm.lookup('work')!,[v]) { return error('loop reused an internal definition') }
		assert v.vector_pointer().items[0].whole() == 1
		_,deopts := vm.native_execution_stats()
		assert deopts > 0
		return unspecified()
	})!
}

fn test_native_named_loop_replays_vector_and_scalar_capture_updates_once() {
	mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
	vm.eval('(define cells (let ((count 0)) (list
 (lambda(v)(let loop ((i 0)) (if (= i 10) (+ 9223372036854775807 1)
  (begin (set! count (+ count 1)) (vector-set! v 0 (+ 1 (vector-ref v 0))) (loop (+ i 1))))))
 (lambda()count)))) (define work (car cells)) (define peek (cadr cells))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		v := vector([integer(0)])
		assert vm.call(vm.lookup('work')!,[v])!.tag == .big_integer
		assert v.vector_pointer().items[0].whole() == 10
		_,deopts := vm.native_execution_stats()
		assert deopts > 0
		return unspecified()
	})!
	assert vm.call(vm.lookup('peek')!,[])!.whole() == 10
}

fn test_native_named_loops_compile_actual_wm_operations_as_whole_roots() {
	mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
	vm.eval($embed_file('../bench/wm/common.scm').to_string())!
	for name in ['wm-focus','wm-layout','wm-score'] {
		before := vm.call(vm.lookup('wm-new')!,[integer(2)])!
		actual := vm.call(vm.lookup('wm-new')!,[integer(2)])!
		args := if name == 'wm-score' { [before] } else { [before,integer(37)] }
		expected := vm.call(vm.lookup(name)!,args)!
		vm.with_native_execution(fn [name,actual,expected] (mut vm VM) !Value {
			args := if name == 'wm-score' { [actual] } else { [actual,integer(37)] }
			result := vm.call(vm.lookup(name)!,args)!
			assert write(result)! == write(expected)!
			scope := unsafe { &NativeScope(vm.native_execution_scope) }
			assert scope.hits == 1 && scope.deopts == 0
			assert scope.plans.len == 1 && scope.plans[0].root == vm.lookup(name)!.procedure_pointer().function
			return unspecified()
		})!
		assert write(actual)! == write(before)!
	}
}

fn test_native_named_loop_keeps_vile_implicit_self_calls_tail() {
	mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
	vm.eval_alt('work := fn(n) { let(loop, (), { n = n - 1\n if n == 0 { 42 } else { loop } }) }')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		assert vm.call(vm.lookup('work')!,[integer(4096)])!.whole() == 42
		scope := unsafe { &NativeScope(vm.native_execution_scope) }
		assert scope.hits == 1 && scope.deopts == 0
		assert scope.plans[0].root == vm.lookup('work')!.procedure_pointer().function
		return unspecified()
	})!
}

fn test_native_named_loop_still_obeys_host_instruction_limits() {
	mut vm := new_with_options(Options{max_steps: 200})!
	vm.eval('(define (work n)(let loop ((i n)) (if (= i 0) 42 (loop (- i 1)))))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		if _ := vm.call(vm.lookup('work')!,[integer(10000)]) { return error('named loop bypassed its budget') }
		hits,_ := vm.native_execution_stats()
		assert hits == 0
		return unspecified()
	})!
}
