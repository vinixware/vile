module scheme

fn return_review_vm() &VM {
	return new_with_options(Options{ max_steps: 2000000, max_frames: 32 }) or { panic(err.msg()) }
}

fn return_review_eval(mut vm VM, source string) string {
	result := vm.eval(source) or { panic('${source}: ${err.msg()}') }
	assert vm.active.len == 0
	return write(result) or { panic(err.msg()) }
}

fn test_return_review_active_native_reentry_preserves_caller_stack_and_parameter_base() {
	mut vm := return_review_vm()
	mut after := [0]
	vm.register('bounce', fn [mut after] (mut vm VM, _args []Value) !Value {
		result := vm.call(vm.lookup('saved')!, [integer(42)])!
		after[0]++
		return result
	}) or { panic(err.msg()) }
	assert return_review_eval(mut vm, '(define saved #f)
	 (define p (make-parameter 1))
	 (define (f)
	   (parameterize ((p 20))
	     (let ((x (call/cc (lambda (k) (set! saved k) 0))))
	       (if (= x 0) (bounce) (return (+ x (p))))))
	   missing)
	 (list 10 (+ 100 (f)) 30)') == '(10 162 30)'
	assert after[0] == 0
	for n in 43 .. 46 {
		gc_collect()
		result := vm.call(vm.lookup('saved') or { panic(err.msg()) }, [integer(n)]) or { panic(err.msg()) }
		assert write(result) or { panic(err.msg()) } == '(10 ${120 + n} 30)'
		assert return_review_eval(mut vm, '(p)') == '1'
		assert after[0] == 0
	}
	assert return_review_eval(mut vm, '(parameterize ((p 77)) (saved 46))') == '(10 166 30)'
	assert return_review_eval(mut vm, '(p)') == '1'
}

fn test_return_review_ret_bridge_survives_active_native_escape_and_multishot_replay() {
	mut vm := return_review_vm()
	mut after := [0]
	vm.register('bounce', fn [mut after] (mut vm VM, _args []Value) !Value {
		vm.call(vm.lookup('saved')!, [integer(42)])!
		after[0]++
		return integer(-1)
	}) or { panic(err.msg()) }
	assert return_review_eval(mut vm, '(define saved #f)
	 (define (f)
	   (let () (return (call/cc (lambda (k) (set! saved k) (bounce)))) missing)
	   missing)
	 (list 10 (+ 100 (f)) 30)') == '(10 142 30)'
	assert after[0] == 0
	for n in 43 .. 46 {
		gc_collect()
		result := vm.call(vm.lookup('saved') or { panic(err.msg()) }, [integer(n)]) or { panic(err.msg()) }
		assert write(result) or { panic(err.msg()) } == '(10 ${100 + n} 30)'
		assert vm.active.len == 0
		assert after[0] == 0
	}
}

fn test_return_review_argument_continuations_replay_before_stack_relocation() {
	mut vm := return_review_vm()
	assert return_review_eval(mut vm, '(define saved #f)
	 (define (f) (return (+ 10 (call/cc (lambda (k) (set! saved k) 1)))) missing)
	 (list 100 (f) 200)') == '(100 11 200)'
	for n in 40 .. 43 {
		gc_collect()
		result := vm.call(vm.lookup('saved') or { panic(err.msg()) }, [integer(n)]) or { panic(err.msg()) }
		assert write(result) or { panic(err.msg()) } == '(100 ${10 + n} 200)'
		assert vm.active.len == 0
	}
}

fn test_return_review_multiple_live_source_activations_keep_distinct_markers() {
	mut vm := return_review_vm()
	assert return_review_eval(mut vm, '(define saved #f)
	 (define (f n)
	   (if (= n 0)
	       (let ((x (call/cc (lambda (k) (set! saved k) 0)))) (return (+ x 7)))
	       (return (+ 1 (f (- n 1)))))
	   missing)
	 (list 100 (f 3) 200)') == '(100 10 200)'
	// Fresh invocations must not overwrite the activation slots retained by saved.
	assert return_review_eval(mut vm, '(let ((saved-old saved)) (f 2) (set! saved saved-old))') == '#<unspecified>'
	for n in 5 .. 8 {
		gc_collect()
		result := vm.call(vm.lookup('saved') or { panic(err.msg()) }, [integer(n)]) or { panic(err.msg()) }
		assert write(result) or { panic(err.msg()) } == '(100 ${10 + n} 200)'
		assert vm.active.len == 0
	}
}

fn test_return_review_escaped_named_let_has_its_own_live_boundary() {
	mut vm := return_review_vm()
	assert return_review_eval(mut vm, '(define loop-save #f)
	 (define (f)
	   (let loop () (set! loop-save loop) (return 7) missing)
	   99)
	 (list (f) (loop-save))') == '(99 7)'
	gc_collect()
	assert return_review_eval(mut vm, '(loop-save)') == '7'
}

fn test_return_review_initializers_and_do_steps_target_the_enclosing_source() {
	for body in [
		'(let loop ((x (return 42))) missing)',
		'(let ((x (return 42))) missing)',
		'(let* ((x 1) (y (return 42))) missing)',
		'(letrec ((x (return 42))) missing)',
		'(letrec* ((x 1) (y (return 42))) missing)',
		'(let-values (((x) (return 42))) missing)',
		'(let*-values (((x) 1) ((y) (return 42))) missing)',
		'(parameterize (((return 42) 0)) missing)',
		'(parameterize ((p (return 42))) missing)',
		'(do ((i (return 42) (+ i 1))) ((> i 0) missing) missing)',
		'(do ((i 0 (+ i 1))) ((return 42) missing) missing)',
		'(do ((i 0 (return 42))) ((> i 0) missing) #f)',
	] {
		mut vm := return_review_vm()
		assert return_review_eval(mut vm, '(define p (make-parameter 1)) (define (f) ${body} missing) (f)') == '42', body
		assert return_review_eval(mut vm, '(p)') == '1'
	}
	mut vm := return_review_vm()
	assert return_review_eval(mut vm, '(define (f) (let-values (((x) (return (values 20 22)))) missing) missing)
	 (call-with-values f list)') == '(20 22)'
}

fn test_return_review_zero_slot_and_same_width_helpers_retain_exit_environment() {
	for body in [
		'(let () (let-values () (parameterize () (letrec () (return 42)))))',
		'(let ((a 1) (b 2) (c 3) (d 4) (e 5) (g 6)) (return 42))',
		'(return (let () (return 42)))',
		'(return (let-values () (let () (return 42))))',
		'(let () (return (let () (return 42))) missing)',
		'(let () (return (if #t (let () (return 42)) missing)) missing)',
	] {
		mut vm := return_review_vm()
		assert return_review_eval(mut vm, '(define (f) ${body} missing) (list 10 (f) 30)') == '(10 42 30)', body
	}
}

fn test_return_review_inserted_marker_relocates_all_forward_branch_targets() {
	mut vm := return_review_vm()
	assert return_review_eval(mut vm, '(define (f x)
	 (if (= x 0) (return 42) #f)
	 (list (and (> x 0) x) (or #f x)
	       (cond ((= x 1) 20) (else 30))
	       (case x ((1) 40) ((2) => (lambda (k) (+ 40 k))) (else 50))))
	 (list (f 0) (f 1) (f 2))') == '(42 (1 1 20 40) (2 2 30 42))'
}

fn test_return_review_forward_branch_calls_and_pending_arguments_remain_bounded() {
	for body in [
		'(return (cond ((= n 0) acc) (else (f (- n 1) (+ acc n)))))',
		'(return (case n ((0) acc) (else (f (- n 1) (+ acc n)))))',
		'(return (or (and (= n 0) acc) (f (- n 1) (+ acc n))))',
		'(return (let () (if (= n 0) (return acc) (return (f (- n 1) (+ acc n))))))',
	] {
		mut vm := new_with_options(Options{ max_steps: 2000000, max_frames: 4 }) or { panic(err.msg()) }
		assert return_review_eval(mut vm, '(define (f n acc) (let () ${body} missing) missing) (list 10 (f 10000 0) 30)') == '(10 50005000 30)', body
	}
}

fn test_return_review_parameter_fallback_preserves_mutated_binding_locations_on_replay() {
	mut vm := return_review_vm()
	assert return_review_eval(mut vm, '(define saved #f) (define p (make-parameter 1))
	 (define (g) (call/cc (lambda (k) (set! saved k) (p))))
	 (define (f)
	   (parameterize ((p 20)) (p 42) (return (g)))
	   missing)
	 (list 10 (f) 30 (p))') == '(10 42 30 1)'
	for n in 43 .. 46 {
		gc_collect()
		result := vm.call(vm.lookup('saved') or { panic(err.msg()) }, [integer(n)]) or { panic(err.msg()) }
		assert write(result) or { panic(err.msg()) } == '(10 ${n} 30 1)'
		assert return_review_eval(mut vm, '(p)') == '1'
	}
}

fn test_return_review_deferred_barrier_is_lexical_and_allows_nested_procedures() {
	mut vm := return_review_vm()
	assert return_review_eval(mut vm, '(define (f) (delay (return 42))) (define delayed (f)) 20') == '20'
	if _ := vm.eval('(force delayed)') {
		assert false, 'a delayed return must not retain its enclosing source activation'
	} else {
		assert err.msg().contains('delayed expression'), err.msg()
	}
	assert vm.active.len == 0
	assert return_review_eval(mut vm, '(force (delay ((lambda () (return 42)))))') == '42'
	assert return_review_eval(mut vm, '(define (g) (eval (quote ((lambda () (return 42)))) (interaction-environment))) (g)') == '42'
	if _ := vm.eval('(define (h) (eval (quote (return 42)) (interaction-environment))) (h)') {
		assert false, 'eval must not find a dynamically enclosing return target'
	} else {
		assert err.msg().contains('procedure body'), err.msg()
	}
	assert vm.active.len == 0
	assert return_review_eval(mut vm, '(+ 20 22)') == '42'
}

fn test_return_review_ret_bridge_preserves_zero_and_multiple_values_in_caller_context() {
	mut vm := return_review_vm()
	assert return_review_eval(mut vm, '(define saved #f)
	 (define (f) (return (call/cc (lambda (k) (set! saved k) (values 20 22)))) missing)
	 (list 10 (call-with-values f list) 30)') == '(10 (20 22) 30)'
	for i, args in [[]Value{}, [integer(42)], [integer(4), integer(2), integer(0)]] {
		gc_collect()
		result := vm.call(vm.lookup('saved') or { panic(err.msg()) }, args) or { panic(err.msg()) }
		assert write(result) or { panic(err.msg()) } == ['(10 () 30)', '(10 (42) 30)', '(10 (4 2 0) 30)'][i]
		assert vm.active.len == 0
	}
}
