module scheme

import arena
import context

fn test_native_refreshes_bindings_and_captured_scalars() {
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 0 })!
	vm.eval('(define (adder n) (lambda (x) (+ x n))) (define add (adder 7)) (define (work) (add 2))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		root := vm.lookup('work')!
		assert vm.call(root, [])!.whole() == 9
		vm.eval('(set! add (adder 11))')!
		assert vm.call(root, [])!.whole() == 13
		vm.eval('(set! + (lambda (a b) (- a b)))')!
		assert vm.call(root, [])!.whole() == -9
		vm.eval('(set! add (lambda (x) 123))')!
		assert vm.call(root, [])!.whole() == 123
		return unspecified()
	})!
}

fn test_native_deoptimization_preserves_numeric_errors_truth_and_effects() {
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 0 })!
	vm.with_native_execution(fn (mut vm VM) !Value {
		assert vm.eval('((lambda () (+ 9223372036854775807 1)))')!.tag == .big_integer
		assert vm.eval('((lambda () (* -9223372036854775808 -1)))')!.tag == .big_integer
		if _ := vm.eval('((lambda () (car (quote ()))))') { return error('car nil accepted') }
		assert vm.eval('((lambda () (if (quote ()) 42 0)))')!.whole() == 42
		assert !vm.eval('((lambda () (< 2 1)))')!.is_true()
		vm.eval('(define x 0) (define (effect) (set! x (+ x 1)) x)')!
		assert vm.call(vm.lookup('effect')!, [])!.whole() == 1
		assert vm.call(vm.lookup('effect')!, [])!.whole() == 2
		return unspecified()
	})!
}

fn test_native_respects_limited_evaluation() {
	mut vm := new_with_options(Options{ max_steps: 30 })!
	vm.eval('(define (loop n) (if (= n 0) 0 (loop (- n 1))))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		if _ := vm.call(vm.lookup('loop')!, [integer(100)]) { return error('step limit bypassed') }
		hits, _ := vm.native_execution_stats()
		assert hits == 0 && isnil(vm.native_execution_scope)
		return unspecified()
	})!
}

fn test_native_independent_closures_share_code_and_keep_distinct_environments() {
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 0 })!
	vm.eval('(define (make n) (lambda (x) (+ x n))) (define a (make 7)) (define b (make 19)) (define (work x) (+ (a x) (b x)))')!
	assert vm.lookup('a')!.procedure_pointer().function == vm.lookup('b')!.procedure_pointer().function
	vm.with_native_execution(fn (mut vm VM) !Value {
		assert vm.call(vm.lookup('work')!, [integer(3)])!.whole() == 32
		vm.eval('(set! a (make 30))')!
		assert vm.call(vm.lookup('work')!, [integer(3)])!.whole() == 55
		hits, _ := vm.native_execution_stats()
		assert hits > 0
		return unspecified()
	})!
}

fn test_native_free_global_reference_revalidates_private_binding_selection() {
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 0 })!
	vm.with_native_execution(fn (mut vm VM) !Value {
		result := vm.eval('(define first-result #f)
   (define-syntax replace-private-plus
    (syntax-rules () ((_ exported)
     (begin (define (exported) (+ 20 22)) (set! first-result (exported))
      (define + *) (list first-result (exported))))))
   (replace-private-plus compute)')!
		assert write(result)! == '(42 440)'
		assert vm.call(vm.lookup('compute')!, [])!.whole() == 440
		assert vm.eval('(+ 20 22)')!.whole() == 42
		return unspecified()
	})!
}

fn test_native_private_pair_escape_and_pool_exhaustion_use_interpreter() {
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 0 })!
	vm.with_native_execution(fn (mut vm VM) !Value {
		result := vm.eval('((lambda () (cons 7 (quote ()))))')!
		assert write(result)! == '(7)'
		vm.eval('(define (build n xs) (if (= n 0) (car xs) (build (- n 1) (cons n xs))))')!
		assert vm.call(vm.lookup('build')!, [integer(5000), nil_value()])!.whole() == 1
		_, deopts := vm.native_execution_stats()
		assert deopts > 0
		return unspecified()
	})!
}

fn test_native_captured_mutation_and_continuations_preserve_effects() {
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 0 })!
	vm.eval('(define counter ((lambda(n)(lambda()(set! n (+ n 1)) n)) 0)) (define saved #f)')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		assert vm.call(vm.lookup('counter')!, [])!.whole() == 1
		assert vm.call(vm.lookup('counter')!, [])!.whole() == 2
		assert vm.eval('(+ 10 (call/cc (lambda(k)(set! saved k) 1)))')!.whole() == 11
		return unspecified()
	})!
	assert vm.call(vm.lookup('saved')!, [integer(9)])!.whole() == 19
}

fn native_controlled_work(mut vm VM) !Value {
	assert vm.eval('((lambda () (+ 1 2)))')!.whole() == 3
	hits, _ := vm.native_execution_stats()
	assert hits == 0
	return unspecified()
}

fn test_native_context_and_arena_usage_controls_disable_native_execution() {
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 0 })!
	vm.with_native_execution(fn (mut vm VM) !Value {
		mut ctx := context.background()
		vm.with_context(mut ctx, native_controlled_work)!
		return unspecified()
	})!
	mut owner := arena.new()
	owner.push()
	mut arena_vm := new_with_options(Options{ max_steps: 0, max_frames: 0 })!
	arena_vm.with_native_execution(fn (mut vm VM) !Value {
		mut owner := arena.new()
		owner.push()
		vm.with_arena_usage_limit(&owner, 1000000, native_controlled_work)!
		owner.pop()
		owner.free()
		return unspecified()
	})!
	owner.pop()
	owner.free()
}

fn test_native_borrowed_arena_never_becomes_a_cache_owner() {
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 0 })!
	vm.eval('(define (retained x) (+ x 1))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		assert vm.call(vm.lookup('retained')!, [integer(41)])!.whole() == 42
		hits, _ := vm.native_execution_stats()
		for _ in 0 .. 8 {
			mut borrowed := arena.new()
			borrowed.push()
			assert vm.call(vm.lookup('retained')!, [integer(41)])!.whole() == 42
			borrowed.pop()
			borrowed.free()
		}
		after, _ := vm.native_execution_stats()
		assert hits == after
		assert vm.call(vm.lookup('retained')!, [integer(42)])!.whole() == 43
		return unspecified()
	})!
	assert vm.call(vm.lookup('retained')!, [integer(42)])!.whole() == 43
}

fn test_native_host_scope_cleanup_on_error_preserves_vm() {
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 0 })!
	if _ := vm.with_native_execution(fn (mut vm VM) !Value {
		assert vm.eval('((lambda () (+ 20 22)))')!.whole() == 42
		return error('expected scope failure')
	}) {
		assert false
	}
	assert isnil(vm.native_execution_scope)
	assert vm.eval('(+ 40 2)')!.whole() == 42
}

fn test_native_callable_stack_merges_keep_dynamic_procedure_selection() {
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 0 })!
	vm.with_native_execution(fn (mut vm VM) !Value {
		for source in ['(lambda (p) ((if p + -) 40 2))', '(lambda (p) ((if p + +) 40 2))',
			'(lambda (p) (define f (if p + -)) (f 40 2))',
			'(lambda (p) ((if p (and + -) (or + -)) 40 2))'] {
			root := vm.eval(source)!
			if source.contains('(and') {
				assert vm.call(root, [boolean(true)])!.whole() == 38
				assert vm.call(root, [boolean(false)])!.whole() == 42
			} else {
				assert vm.call(root, [boolean(true)])!.whole() == 42
				assert vm.call(root, [boolean(false)])!.whole() == if source.contains('+ +') {
					42
				} else {
					38
				}
			}
		}
		return unspecified()
	})!
}

fn test_native_local_callable_assignment_and_first_class_results_remain_valid() {
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 0 })!
	vm.with_native_execution(fn (mut vm VM) !Value {
		root := vm.eval('(lambda () (define f +) (set! f -) (f 40 2))')!
		assert vm.call(root, [])!.whole() == 38
		maker := vm.eval('(lambda () +)')!
		addition := vm.call(maker, [])!
		assert vm.call(addition, [integer(40), integer(2)])!.whole() == 42
		return unspecified()
	})!
}

fn test_native_vile_frontend_reaches_the_same_native_call_path() {
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 0 })!
	vm.eval_alt('work := fn(n) { n + 1 }')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		assert vm.call(vm.lookup('work')!, [integer(41)])!.whole() == 42
		hits, _ := vm.native_execution_stats()
		assert hits > 0
		return unspecified()
	})!
}

fn test_native_cache_survives_gc_after_provider_rebinding() {
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 0 })!
	vm.eval('(define f (lambda(x)(+ x 1))) (define (work x)(f x))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		assert vm.call(vm.lookup('work')!, [integer(41)])!.whole() == 42
		vm.eval('(set! f (lambda(x)(* x 2)))')!
		$if gcboehm ? {
			gc_collect()
		}
		assert vm.call(vm.lookup('work')!, [integer(21)])!.whole() == 42
		return unspecified()
	})!
}

fn test_native_register_and_stack_arguments_preserve_all_eight_values() {
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 0 })!
	vm.with_native_execution(fn (mut vm VM) !Value {
		root := vm.eval('(lambda(a b c d e f g h)(+ a (+ b (+ c (+ d (+ e (+ f (+ g h))))))))')!
		assert vm.call(root, [integer(1), integer(2), integer(3), integer(4), integer(5), integer(6),
			integer(7), integer(8)])!.whole() == 36
		hits, _ := vm.native_execution_stats()
		assert hits > 0
		return unspecified()
	})!
}

fn test_native_changed_capture_tag_checks_before_using_native_arithmetic() {
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 0 })!
	vm.eval('(define (maker n)(lambda(x)(+ n x))) (define f(maker 7)) (define (work)(f 2))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		root := vm.lookup('work')!
		assert vm.call(root, [])!.whole() == 9
		vm.eval('(set! f (maker #f))')!
		if _ := vm.call(root, []) { return error('arithmetic accepted false capture') }
		vm.eval('(set! f (maker 11))')!
		assert vm.call(root, [])!.whole() == 13
		return unspecified()
	})!
}

fn test_native_explicit_file_quota_uses_the_interpreter_without_a_native_scope() {
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 0, max_open_files: 0 })!
	vm.with_native_execution(fn (mut vm VM) !Value {
		assert isnil(vm.native_execution_scope)
		assert vm.eval('((lambda () (+ 20 22)))')!.whole() == 42
		return unspecified()
	})!
}

fn test_native_depth_fallback_replays_once_and_keeps_deep_recursion_usable() {
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 0 })!
	vm.eval('(define (deep n) (if (= n 0) 0 (+ 1 (deep (- n 1)))))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		root := vm.lookup('deep')!
		assert vm.call(root, [integer(600)])!.whole() == 600
		_, deopts := vm.native_execution_stats()
		assert deopts == 1
		assert vm.call(root, [integer(601)])!.whole() == 601
		_, after := vm.native_execution_stats()
		assert after == deopts
		return unspecified()
	})!
}

fn test_native_capture_buffer_refreshes_across_plans_and_shared_code_environments() {
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 0 })!
	vm.eval('(define (make-wide a b c d e f g h) (lambda () (if a (+ b (+ c (+ d (+ e (+ f (+ g h)))))) c)))
	 (define wide (make-wide #t 2 3 4 5 6 7 8))
	 (define other (make-wide #f 20 30 40 50 60 70 80))
	 (define small ((lambda (x) (lambda () (+ x 1))) 41))
	 (define (constant) 7)')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		wide := vm.lookup('wide')!
		other := vm.lookup('other')!
		small := vm.lookup('small')!
		constant := vm.lookup('constant')!
		for _ in 0 .. 32 {
			assert vm.call(wide, [])!.whole() == 35
			assert vm.call(small, [])!.whole() == 42
			assert vm.call(other, [])!.whole() == 30
			assert vm.call(constant, [])!.whole() == 7
		}
		hits, deopts := vm.native_execution_stats()
		assert hits == 128 && deopts == 0
		return unspecified()
	})!
}

fn test_native_named_let_and_rebound_lexical_recursion_keep_cell_identity() {
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 0 })!
	vm.eval('(define (sum n) (let loop ((left n) (acc 0))
	 (if (= left 0) acc (loop (- left 1) (+ acc left)))))
	 (define replace #f)
	 (define start (letrec ((walk (lambda (n acc) (if (= n 0) acc (walk (- n 1) (+ acc n))))))
	  (set! replace (lambda (f) (set! walk f))) walk))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		assert vm.call(vm.lookup('sum')!, [integer(5000)])!.whole() == 12502500
		hits, _ := vm.native_execution_stats()
		assert hits == 1
		start := vm.lookup('start')!
		assert vm.call(start, [integer(5000), integer(0)])!.whole() == 12502500
		vm.eval('(replace (lambda (n acc) 99))')!
		assert vm.call(start, [integer(5), integer(0)])!.whole() == 99
		vm.eval('(replace start)')!
		assert vm.call(start, [integer(5000), integer(0)])!.whole() == 12502500
		return unspecified()
	})!
}

fn test_native_self_captures_refresh_shared_code_and_distinct_outer_scalars() {
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 0 })!
	vm.eval('(define (make-walk step)
	 (letrec ((walk (lambda (n acc) (if (= n 0) acc (walk (- n 1) (+ acc step)))))) walk))
	 (define first (make-walk 2)) (define second (make-walk 3))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		first := vm.lookup('first')!
		second := vm.lookup('second')!
		for _ in 0 .. 16 {
			assert vm.call(first, [integer(1000), integer(0)])!.whole() == 2000
			assert vm.call(second, [integer(1000), integer(0)])!.whole() == 3000
		}
		hits, deopts := vm.native_execution_stats()
		assert hits == 32 && deopts == 0
		return unspecified()
	})!
}

fn test_native_unlimited_tail_loop_does_not_replay_at_an_internal_instruction_ceiling() {
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 0 })!
	vm.eval('(define (long-loop n acc) (if (= n 0) acc (long-loop (- n 1) (+ acc n))))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		assert vm.call(vm.lookup('long-loop')!, [integer(2000000), integer(0)])!.whole() == 2000001000000
		hits, deopts := vm.native_execution_stats()
		assert hits == 1 && deopts == 0
		return unspecified()
	})!
}

fn test_native_nary_arithmetic_and_comparison_arities() {
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 0 })!
	vm.eval('(define (fold op a b c)
	 (if (= op 0) (+) (if (= op 1) (*)
	 (if (= op 2) (+ a) (if (= op 3) (* a) (if (= op 4) (- a)
	 (if (= op 5) (+ a b c) (if (= op 6) (* a b c) (if (= op 7) (- a b c)
	 (if (= op 8) (= a b c) (if (= op 9) (< a b c) (if (= op 10) (> a b c)
	 (if (= op 11) (<= a b c) (>= a b c))))))))))))))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		cases := {
			'(fold 0 2 3 4)': '0'
			'(fold 1 2 3 4)': '1'
			'(fold 2 2 3 4)': '2'
			'(fold 3 2 3 4)': '2'
			'(fold 4 2 3 4)': '-2'
			'(fold 5 2 3 4)': '9'
			'(fold 6 2 3 4)': '24'
			'(fold 7 2 3 4)': '-5'
			'(fold 8 3 3 3)': '#t'
			'(fold 8 3 3 4)': '#f'
			'(fold 9 2 3 4)': '#t'
			'(fold 9 2 2 4)': '#f'
			'(fold 10 4 3 2)': '#t'
			'(fold 11 2 2 4)': '#t'
			'(fold 12 4 4 2)': '#t'
		}
		for source, expected in cases { assert write(vm.eval(source)!)! == expected }
		hits, deopts := vm.native_execution_stats()
		assert hits == u64(cases.len) && deopts == 0
		return unspecified()
	})!
}

fn test_native_integer_division_matches_vm_for_signs_and_extremes() {
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 0 })!
	vm.eval('(define (divide op a b) (if (= op 0) (quotient a b) (if (= op 1) (remainder a b) (modulo a b))))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		root := vm.lookup('divide')!
		mut count := u64(0)
		for op, primitive in [Primitive.quotient, .remainder, .modulo] {
			for a in [exact_min, i64(-17), -1, 0, 1, 17, exact_max] {
				for b in [exact_min, i64(-7), -2, -1, 1, 2, 7, exact_max] {
					if op == 0 && a == exact_min && b == -1 { continue }
					expected := integer_division(primitive, integer(a), integer(b))!
					actual := vm.call(root, [integer(op), integer(a), integer(b)])!
					assert eqv(actual, expected)
					count++
				}
			}
		}
		hits, deopts := vm.native_execution_stats()
		assert hits == count && deopts == 0
		return unspecified()
	})!
}

fn test_native_nary_and_division_fallback_preserves_promotions_and_errors() {
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 0 })!
	vm.with_native_execution(fn (mut vm VM) !Value {
		for source, expected in {
			'(+ 9223372036854775807 1 -1)': '9223372036854775807'
			'(* 9223372036854775807 2 0)': '0'
			'(- -9223372036854775808)': '9223372036854775808'
			'(- -9223372036854775808 1 -1)': '-9223372036854775808'
			'(quotient -9223372036854775808 -1)': '9223372036854775808'
			'(remainder -9223372036854775808 -1)': '0'
			'(modulo -9223372036854775808 -1)': '0'
			'(quotient 7.0 3)': '2.0'
		} {
			assert write(vm.eval('((lambda () ${source}))')!)! == expected
		}
		for source in ['(-)', '(= 1)', '(< 1)', '(quotient 1)', '(quotient 1 2 3)',
			'(quotient 7 0)', '(remainder 7 0)', '(modulo 7 0)', '(+ 1 #f 2)',
			'(* 0 1 #f)', '(< 9 1 #f)'] {
			if _ := vm.eval('((lambda () ${source}))') { return error('invalid arithmetic accepted: ${source}') }
		}
		assert vm.eval('(+ 20 22)')!.whole() == 42
		return unspecified()
	})!
}
