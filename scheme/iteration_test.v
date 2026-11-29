module scheme

fn iteration_text(source string) string {
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 16 }) or { panic(err) }
	value := vm.eval(source) or { panic(err) }
	return write(value) or { panic(err) }
}

fn test_map_and_for_each_evaluate_callbacks_in_the_vm_and_preserve_order() {
	for source, expected in {
		"(map (lambda (n) (* n n)) '(1 2 3 4))":                                                                  '(1 4 9 16)'
		"(map + '(1 2 3) '(10 20 30))":                                                                           '(11 22 33)'
		"(map list '(1 2) '(3 4) '(5 6))":                                                                        '((1 3 5) (2 4 6))'
		"(map + '())":                                                                                            '()'
		"(map + '() '())":                                                                                        '()'
		"(let ((n 0)) (map (lambda (x) (set! n (+ n 1)) (list x n)) '(4 5 6)))":                                  '((4 1) (5 2) (6 3))'
		"(let ((out (make-vector 3))) (for-each (lambda (i x) (vector-set! out i x)) '(0 1 2) '(10 20 30)) out)": '#(10 20 30)'
		"(let ((out '())) (for-each (lambda (x) (set! out (cons x out))) '(1 2 3)) out)":                         '(3 2 1)'
		'(map call/cc (list (lambda (k) (k 42)) (lambda (k) 7)))':                                                '(42 7)'
	} {
		assert iteration_text(source) == expected, source
	}
	mut vm := new()
	assert vm.eval("(for-each + '())") or { panic(err) }.kind() == .unspecified
}

fn test_map_results_are_fresh_and_escaped_iteration_state_is_persistent() {
	mut vm := new()
	first := vm.eval("(define saved #f) (map (lambda (x) (if (= x 2) (call/cc (lambda (k) (set! saved k) x)) x)) '(1 2 3))") or { panic(err) }
	assert write(first) or { panic(err) } == '(1 2 3)'
	vm.define('first-result', first) or { panic(err) }
	vm.eval('(set-car! first-result 99)') or { panic(err) }
	gc_collect()
	second := vm.eval('(saved 20)') or { panic(err) }
	assert write(second) or { panic(err) } == '(1 20 3)'
	assert write(first) or { panic(err) } == '(99 2 3)'
	assert write(vm.eval('(saved 200)') or { panic(err) }) or { panic(err) } == '(1 200 3)'
	// Original input heads and the rest-argument spine must not be retained in
	// hidden bridge parameter slots after they have moved into the cursor state.
	continuation := vm.lookup('saved') or { panic(err) }.procedure_pointer().continuation
	mut checked := false
	for frame in continuation.frames {
		if isnil(frame.function.code) && frame.function.slot_count == 4 {
			for i in 0 .. 3 {
				assert frame.env.slots[i].tag == .unspecified
			}
			checked = true
		}
	}
	assert checked
}

fn test_map_continuations_from_multiple_iterations_restore_the_right_prefixes() {
	mut vm := new()
	result := vm.eval("(define saved '()) (map (lambda (x) (call/cc (lambda (k) (set! saved (cons k saved)) x))) '(1 2 3))") or { panic(err) }
	assert write(result) or { panic(err) } == '(1 2 3)'
	vm.eval('(define last-k (car saved)) (define middle-k (cadr saved)) (define first-k (caddr saved))') or { panic(err) }
	assert write(vm.eval('(middle-k 20)') or { panic(err) }) or { panic(err) } == '(1 20 3)'
	assert write(vm.eval('(first-k 10)') or { panic(err) }) or { panic(err) } == '(10 2 3)'
	assert write(vm.eval('(last-k 30)') or { panic(err) }) or { panic(err) } == '(1 2 30)'
	assert write(result) or { panic(err) } == '(1 2 3)'
	assert vm.active.len == 0
}

fn test_for_each_and_direct_call_cc_callbacks_keep_private_bridge_snapshots() {
	mut vm := new()
	vm.eval("(define saved #f) (define total 0) (for-each (lambda (x) (if (= x 2) (call/cc (lambda (k) (set! saved k) 0)) 0) (set! total (+ total x))) '(1 2 3))") or { panic(err) }
	assert vm.lookup('total') or { panic(err) }.as_integer() or { panic(err) } == 6
	vm.eval('(saved 0)') or { panic(err) }
	assert vm.lookup('total') or { panic(err) }.as_integer() or { panic(err) } == 11
	vm.eval('(map call/cc (list (lambda (k) (set! saved k) 1) (lambda (k) 2)))') or { panic(err) }
	assert write(vm.eval('(saved 42)') or { panic(err) }) or { panic(err) } == '(42 2)'
	assert write(vm.eval('(saved 99)') or { panic(err) }) or { panic(err) } == '(99 2)'
}

fn test_iteration_type_length_cycle_and_mutation_errors_recover() {
	mut vm := new()
	for source in ['(map)', '(map +)', "(map 1 '())", "(map + '(1 . 2))", "(map (lambda () 1) '(1))",
		'(let ((xs (list 1))) (set-cdr! xs xs) (map + xs))',
		"(let ((xs (list 1 2 3))) (map (lambda (x) (set-cdr! (cdr xs) '()) x) xs))"] {
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err is EvalError, source
		}
		assert vm.active.len == 0
		assert vm.eval('42') or { panic(err) }.as_integer() or { panic(err) } == 42
	}
}

fn test_large_iteration_uses_bounded_vm_return_frames() {
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 4 }) or { panic(err) }
	result := vm.eval("(define (build n xs) (if (= n 0) xs (build (- n 1) (cons n xs)))) (define input (build 50000 '())) (length (map (lambda (x) (+ x 1)) input))") or { panic(err) }
	assert result.as_integer() or { panic(err) } == 50000
	assert vm.active.len == 0
}
