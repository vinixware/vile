module scheme

fn comparison_search_text(source string) string {
	mut vm := new()
	return write(vm.eval(source) or { panic('${source}: ${err}') }) or { panic(err) }
}

fn test_member_and_assoc_accept_custom_comparators_with_normal_scheme_truth_values() {
	for source, expected in {
		'(member "B" (quote ("a" "b" "c")) string-ci=?)':               '("b" "c")'
		'(assoc 2.0 (quote ((1 1) (2 4) (3 9))) =)':                    '(2 4)'
		'(member 42 (quote (1 2 3)) =)':                                '#f'
		'(assoc 42 (quote ()) =)':                                      '#f'
		'(member 2 (quote (1 2 3)) (lambda (a b) (if (= a b) 42 #f)))': '(2 3)'
		'(member 2 (quote (1 2 3)))':                                   '(2 3)'
		'(assoc (quote a) (quote ((a . 42))))':                         '(a . 42)'
	} {
		assert comparison_search_text(source) == expected, source
	}
}

fn test_search_comparator_continuations_preserve_the_current_candidate_and_remaining_tail() {
	mut vm := new()
	assert write(vm.eval('(define saved #f)
		(member 42 (quote (1 2 3)) (lambda (a b)
		  (if (= b 2) (call/cc (lambda (k) (set! saved k) #f)) #f)))') or { panic(err) }) or { panic(err) } == '#f'
	gc_collect()
	assert write(vm.eval('(saved #t)') or { panic(err) }) or { panic(err) } == '(2 3)'
	assert write(vm.eval('(saved #f)') or { panic(err) }) or { panic(err) } == '#f'
	assert write(vm.eval('(saved 42)') or { panic(err) }) or { panic(err) } == '(2 3)'
	assert write(vm.eval('(assoc 42 (quote ((1 . 10) (2 . 20) (3 . 30)))
		(lambda (a b) (if (= b 2) (call/cc (lambda (k) (set! saved k) #f)) #f)))') or { panic(err) }) or { panic(err) } == '#f'
	assert write(vm.eval('(saved #t)') or { panic(err) }) or { panic(err) } == '(2 . 20)'
	assert write(vm.eval('(saved #f)') or { panic(err) }) or { panic(err) } == '#f'
}

fn test_custom_search_comparators_can_escape_and_native_callbacks_preserve_parameter_bindings() {
	assert comparison_search_text('(call/cc (lambda (exit)
		(member 42 (quote (1 2 3)) (lambda (a b) (if (= b 2) (exit b) #f)))))') == '2'
	mut vm := new()
	vm.eval('(define p (make-parameter 1))') or { panic(err) }
	vm.register('host-compare', fn (mut vm VM, args []Value) !Value {
		parameter := vm.eval('(p)')!.as_integer()!
		return boolean(args[1].as_integer()! == parameter)
	}) or { panic(err) }
	assert write(vm.eval('(parameterize ((p 2)) (member 42 (quote (1 2 3)) host-compare))') or { panic(err) }) or { panic(err) } == '(2 3)'
}

fn test_search_callback_failures_arities_types_and_mutations_are_located_and_recoverable() {
	mut vm := new()
	for source in ['(member)', '(member 1)', '(member 1 (list) = =)', '(assoc 1 (list) 42)',
		'(member 3 (quote (1 . 2)) =)', '(assoc 1 (quote (1 2 3)) =)',
		'(member 1 (quote (1)) (lambda (x y) (values)))', '(member 1 (quote (1)) (lambda (x) x))',
		'(let ((x (list 1 2 3))) (member 4 x (lambda (a b) (set-cdr! x (list)) #f)))'] {
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err is EvalError
		}
		assert vm.active.len == 0
		assert vm.eval('42') or { panic(err) }.as_integer() or { panic(err) } == 42
	}
	if _ := vm.eval('(member 1 (quote (2))\n  (lambda (a b) (/ 1 0)))') {
		assert false
	} else {
		assert err is EvalError
		if err is EvalError {
			assert err.line == 2
		}
	}
}

fn test_custom_search_comparators_work_in_vile_and_v_host_entry_calls() {
	mut vm := new()
	assert write(vm.eval_alt('member("B",list("a","b","c"),string-ci=?)') or { panic(err) }) or { panic(err) } == '("b" "c")'
	member := vm.lookup('member') or { panic(err) }
	predicate := vm.lookup('=') or { panic(err) }
	assert write(vm.call(member, [integer(2), list([integer(1), integer(2), integer(3)]), predicate]) or { panic(err) }) or { panic(err) } == '(2 3)'
}
