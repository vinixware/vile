module scheme

fn sorted_text(value Value) string { return write(value) or { panic(err) } }

fn test_sort_continuations_branch_without_mutating_earlier_returned_results() {
	mut vm := new()
	first := vm.eval('(define saved #f)
		(define (cmp a b) (if saved (< a b) (call/cc (lambda (k) (set! saved k) (< a b)))))
		(vector-sort cmp (vector 3 2 1))') or { panic(err) }
	assert sorted_text(first) == '#(1 2 3)'
	for answer, expected in {
		'#f': '#(1 3 2)'
		'#t': '#(1 2 3)'
	} {
		gc_collect()
		result := vm.eval('(saved ${answer})') or { panic(err) }
		assert sorted_text(result) == expected
		assert sorted_text(first) == '#(1 2 3)'
	}
	vm.define('old', first) or { panic(err) }
	vm.eval('(vector-set! old 0 999)') or { panic(err) }
	assert sorted_text(vm.eval('(saved #t)') or { panic(err) }) == '#(1 2 3)'
	assert sorted_text(first) == '#(999 2 3)'
}

fn test_sort_capture_after_partial_merge_keeps_prefixes_and_all_saved_comparisons() {
	for mode in ['list-sort', 'vector-sort'] {
		mut vm := new_with_options(Options{ max_steps: 0 }) or { panic(err) }
		input := if mode == 'list-sort' { '(list 7 2 6 1 5 3 4)' } else { '(vector 7 2 6 1 5 3 4)' }
		first := vm.eval('(define saved (list))
			(${mode} (lambda (a b) (let ((answer (< a b)))
			  (call/cc (lambda (k) (set! saved (cons (cons k answer) saved)) answer)))) ${input})') or { panic(err) }
		expected := if mode == 'list-sort' { '(1 2 3 4 5 6 7)' } else { '#(1 2 3 4 5 6 7)' }
		assert sorted_text(first) == expected
		snapshots := vm.lookup('saved') or { panic(err) }.list_items() or { panic(err) }
		assert snapshots.len > 10
		for saved in snapshots {
			continuation, answer := saved.pair_parts() or { panic(err) }
			gc_collect()
			result := vm.call(continuation, [answer]) or { panic(err) }
			assert sorted_text(result) == expected
			assert sorted_text(first) == expected
			assert vm.active.len == 0
		}
	}
}

fn test_destructive_sort_saved_comparators_recommit_the_original_snapshot() {
	mut vm := new()
	vm.eval('(define saved #f) (define x (vector 3 2 1))
		(vector-sort! (lambda (a b) (if saved (< a b)
		  (call/cc (lambda (k) (set! saved k) (< a b))))) x)') or { panic(err) }
	assert sorted_text(vm.lookup('x') or { panic(err) }) == '#(1 2 3)'
	vm.eval('(vector-fill! x 99)') or { panic(err) }
	vm.eval('(saved #t)') or { panic(err) }
	assert sorted_text(vm.lookup('x') or { panic(err) }) == '#(1 2 3)'
}

fn test_sort_comparators_inherit_parameters_and_support_native_reentry_and_nonlocal_escape() {
	mut vm := new()
	vm.eval('(define p (make-parameter 1)) (define saved #f) (define leave #f) (define log (list))') or { panic(err) }
	vm.register('native-less', fn (mut vm VM, args []Value) !Value {
		assert vm.eval('(p)')!.as_integer()! == 42
		return vm.call(vm.lookup('<')!, args)
	}) or { panic(err) }
	assert sorted_text(vm.eval("(parameterize ((p 42)) (list-sort native-less '(3 1 2)))") or { panic(err) }) == '(1 2 3)'
	assert vm.eval('(call/cc (lambda (exit) (set! leave exit)
		(dynamic-wind (lambda () (set! log (cons 1 log)))
		(lambda () (parameterize ((p 42)) (vector-sort (lambda (a b)
		  (if saved (< a b) (call/cc (lambda (k) (set! saved k) (leave (p)))))) (vector 3 2 1))))
		(lambda () (set! log (cons 2 log))))))') or { panic(err) }.as_integer() or { panic(err) } == 42
	assert vm.eval('(p)') or { panic(err) }.as_integer() or { panic(err) } == 1
	gc_collect()
	assert sorted_text(vm.eval('(saved #t)') or { panic(err) }) == '#(1 2 3)'
	assert sorted_text(vm.eval('(reverse log)') or { panic(err) }) == '(1 2 1 2)'
	assert vm.active.len == 0
}
