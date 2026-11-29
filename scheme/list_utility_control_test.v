module scheme

fn utility_control_text(value Value) string { return write(value) or { panic(err) } }

fn test_filter_and_partition_continuations_do_not_mutate_previous_results() {
	for name in ['filter', 'partition', 'remp'] {
		mut vm := new_with_options(Options{ max_steps: 0 }) or { panic(err) }
		first := vm.eval('(define saved (list))
			(call-with-values (lambda () (${name} (lambda (x)
			  (let ((answer (even? x))) (call/cc (lambda (k)
			    (set! saved (cons (cons k answer) saved)) answer)))) (list 1 2 3 4 5 6))) list)') or { panic(err) }
		expected := match name {
			'filter' { '((2 4 6))' }
			'partition' { '((2 4 6) (1 3 5))' }
			else { '((1 3 5))' }
		}
		assert utility_control_text(first) == expected
		saved := vm.lookup('saved') or { panic(err) }.list_items() or { panic(err) }
		for entry in saved {
			continuation, answer := entry.pair_parts() or { panic(err) }
			gc_collect()
			result := vm.call(continuation, [answer]) or { panic(err) }
			assert utility_control_text(result) == expected
			assert utility_control_text(first) == expected
			assert vm.active.len == 0
		}
	}
}

fn test_list_search_and_fold_continuations_keep_pending_rows_and_accumulators() {
	for source, expected in {
		"(find (lambda (x) (call/cc (lambda (k) (set! saved k) (even? x)))) '(1 2 3))":         '2'
		"(fold-left (lambda (a b) (call/cc (lambda (k) (set! saved k) (+ a b)))) 0 '(1 2 3))":  '6'
		"(fold-right (lambda (a b) (call/cc (lambda (k) (set! saved k) (+ a b)))) 0 '(1 2 3))": '6'
	} {
		mut vm := new()
		vm.eval('(define saved #f)') or { panic(err) }
		assert utility_control_text(vm.eval(source) or { panic(err) }) == expected
		for _ in 0 .. 3 {
			gc_collect()
			answer := if source.starts_with('(find') { boolean(true) } else { integer(6) }
			assert utility_control_text(vm.call(vm.lookup('saved') or { panic(err) }, [answer]) or { panic(err) }) == expected
		}
	}
}

fn test_multi_list_predicates_short_circuit_and_restore_parameters_through_native_reentry() {
	mut vm := new()
	vm.eval('(define p (make-parameter 1))') or { panic(err) }
	vm.register('host-less', fn (mut vm VM, args []Value) !Value {
		assert vm.eval('(p)')!.as_integer()! == 42
		return vm.call(vm.lookup('<')!, args)
	}) or { panic(err) }
	assert vm.eval("(parameterize ((p 42)) (for-all host-less '(1 2) '(2 3)))") or { panic(err) }.is_true()
	assert vm.eval('(p)') or { panic(err) }.as_integer() or { panic(err) } == 1
	assert vm.eval("(call/cc (lambda (exit) (filter (lambda (x) (if (= x 2) (exit 42) #f)) '(1 2 3))))") or { panic(err) }.as_integer() or { panic(err) } == 42
	assert vm.active.len == 0
}

fn test_new_driver_callbacks_propagate_exit_requests_and_restore_host_context() {
	for name in ['exit', 'emergency-exit'] {
		for expression in [
			'(find (lambda (x) (@exit 7)) (list 1))',
			'(memp (lambda (x) (@exit 7)) (list 1))',
			'(assp (lambda (x) (@exit 7)) (list (cons 1 2)))',
			'(for-all (lambda (x) (@exit 7)) (list 1))',
			'(exists (lambda (x) (@exit 7)) (list 1 2))',
			'(filter (lambda (x) (@exit 7)) (list 1 2))',
			'(partition (lambda (x) (@exit 7)) (list 1 2))',
			'(remp (lambda (x) (@exit 7)) (list 1 2))',
			'(fold-left (lambda (a b) (@exit 7)) 0 (list 1 2))',
			'(fold-right (lambda (a b) (@exit 7)) 0 (list 1 2))',
			'(list-sort (lambda (a b) (@exit 7)) (list 2 1))',
			'(vector-sort (lambda (a b) (@exit 7)) (vector 2 1))',
			'(vector-sort! (lambda (a b) (@exit 7)) (vector 2 1))',
			'(member 1 (list 2) (lambda (a b) (@exit 7)))',
		] {
			mut vm := new()
			code := expression.replace('@exit', name)
			if _ := vm.eval('(define mark 0) (define p (make-parameter 1))
				(dynamic-wind (lambda () (set! mark 1))
				 (lambda () (parameterize ((p 42)) ${code}))
				 (lambda () (set! mark 2)))') {
				assert false, code
			} else {
				assert is_control_transfer(err), '${code}: ${err}'
				assert err is ExitRequest, '${code}: ${err}'
				if err is ExitRequest {
					assert err.status == 7
					assert err.emergency == (name == 'emergency-exit')
				}
			}
			assert vm.active.len == 0
			assert utility_control_text(vm.eval('(list mark (p))') or { panic(err) }) == if name == 'exit' {
				'(2 1)'
			} else {
				'(1 1)'
			}
			assert vm.eval('42') or { panic(err) }.as_integer() or { panic(err) } == 42
		}
	}
}
