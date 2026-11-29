module scheme

fn test_mapped_closures_retain_distinct_argument_locations_after_gc() {
	mut vm := new()
	result := vm.eval('(vector-map (lambda (x) (lambda () x)) #(20 21 22))') or { panic(err) }
	gc_collect()
	closures := result.vector_items() or { panic(err) }
	for i, closure in closures {
		assert vm.call(closure, []) or { panic(err) }.as_integer() or { panic(err) } == 20 + i
	}
	assert vm.active.len == 0
}

fn test_string_mapping_preserves_embedded_nul_characters() {
	mut vm := new()
	vm.define('input', string_value('a\x00λ😀')) or { panic(err) }
	result := vm.eval('(string-map (lambda (x) x) input)') or { panic(err) }
	assert result.as_string() or { panic(err) } == 'a\x00λ😀'
	zeroes := vm.eval('(string-map (lambda (x) (integer->char 0)) input)') or { panic(err) }
	assert zeroes.as_string() or { panic(err) } == '\x00\x00\x00\x00'
}

fn test_reentrant_vector_mapping_observes_current_input_values_after_resume() {
	mut vm := new()
	first := vm.eval('(define saved #f) (define input (vector 1 2 3))
		(vector-map (lambda (x) (if (= x 1) (call/cc (lambda (k) (set! saved k) x)) x)) input)') or { panic(err) }
	vm.eval('(vector-set! input 1 42)') or { panic(err) }
	gc_collect()
	assert write(vm.eval('(saved 10)') or { panic(err) }) or { panic(err) } == '#(10 42 3)'
	assert write(first) or { panic(err) } == '#(1 2 3)'
	assert vm.active.len == 0
}

fn test_indexed_iteration_and_comparator_search_charge_budgets_and_locate_callback_errors() {
	mut vm := new_with_options(Options{ max_steps: 1000, max_frames: 8 }) or { panic(err) }
	vm.eval('(define v (make-vector 10000 1)) (define s (make-string 10000))
		(define xs (make-list 10000 1))') or { panic(err) }
	for source in ['(vector-map (lambda (x) x) v)', '(string-map (lambda (x) x) s)', '(member 2 xs =)',
		'(for-each (lambda (x) x) xs)'] {
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err.msg().contains('step limit')
		}
		assert vm.active.len == 0
		assert vm.eval('42') or { panic(err) }.as_integer() or { panic(err) } == 42
	}
	if _ := vm.eval('(vector-map\n  (lambda (x)\n    (/ 1 0)) #(1))') {
		assert false
	} else {
		assert err is EvalError
		if err is EvalError {
			assert err.line == 3 && err.column == 5
		}
	}
	if _ := vm.eval('\n(string-map (lambda (ch) 42) "a")') {
		assert false
	} else {
		assert err is EvalError
		if err is EvalError {
			assert err.line == 2 && err.column == 1
		}
	}
}
