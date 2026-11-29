module scheme

fn control_table_text(mut vm VM, source string) string {
	return write(vm.eval(source) or { panic('${source}: ${err}') }) or { panic(err) }
}

fn test_saved_hash_and_equivalence_callbacks_use_live_tables_without_stale_indices() {
	mut vm := new()
	vm.eval('(define saved #f) (define h (make-hashtable
	 (lambda (x) (if saved 0 (call/cc (lambda (k) (set! saved k) 0)))) =))
	 (hashtable-set! h 1 10)') or { panic(err) }
	for _ in 0 .. 3 {
		gc_collect()
		vm.eval('(saved 0)') or { panic(err) }
		assert control_table_text(mut vm, '(list (hashtable-size h) (hashtable-ref h 1 0))') == '(1 10)'
	}
	assert control_table_text(mut vm, '(set! saved #f)
	 (define e (make-hashtable (lambda (x) 0)
	  (lambda (a b) (if saved (= a b) (call/cc (lambda (k) (set! saved k) #t))))))
	 (hashtable-set! e 1 10) (hashtable-ref e 1 #f)') == '10'
	vm.eval('(hashtable-clear! e) (hashtable-set! e 2 20)') or { panic(err) }
	assert control_table_text(mut vm, '(saved #t)') == '#f'
	vm.eval('(hashtable-set! e 1 99)') or { panic(err) }
	assert control_table_text(mut vm, '(saved #t)') == '99'
}

fn test_update_continuations_commit_each_return_without_rerunning_the_updater() {
	for constructor in ['(make-eqv-hashtable)', '(make-hashtable (lambda (x) 0) =)'] {
		mut vm := new()
		vm.eval('(define saved #f) (define calls 0) (define h ${constructor}) (hashtable-set! h 1 1)
		 (hashtable-update! h 1 (lambda (x) (set! calls (+ calls 1))
		  (call/cc (lambda (k) (set! saved k) (+ x 1)))) 0)') or { panic(err) }
		assert control_table_text(mut vm, '(hashtable-ref h 1 0)') == '2'
		vm.eval('(hashtable-delete! h 1) (hashtable-set! h 2 100)') or { panic(err) }
		for result in [7, 8, 9] {
			gc_collect()
			vm.eval('(saved ${result})') or { panic(err) }
			assert control_table_text(mut vm, '(list calls (hashtable-size h) (hashtable-ref h 1 0) (hashtable-ref h 2 0))') == '(1 2 ${result} 100)'
		}
	}
}

fn test_custom_callback_mutations_are_detected_across_native_reentry_and_escape_leaves_no_busy_state() {
	mut vm := new()
	vm.register('mutate-target', fn (mut vm VM, _args []Value) !Value {
		return vm.eval('(hashtable-clear! h)')
	}) or { panic(err) }
	for callback in ['(lambda (x) (hashtable-set! h 2 3) 0)', '(lambda (x) (mutate-target) 0)'] {
		vm.eval('(define h (make-hashtable ${callback} =))') or { panic(err) }
		if _ := vm.eval('(hashtable-ref h 1 #f)') {
			assert false
		} else {
			assert err.msg().contains('must not mutate')
		}
		assert control_table_text(mut vm, '(hashtable-size h)') == '0'
	}
	assert control_table_text(mut vm, '(define escape #f) (define first #t)
	 (define h (make-hashtable (lambda (x) (if first (begin (set! first #f) (escape 42)) 0)) =))
	 (call/cc (lambda (k) (set! escape k) (hashtable-ref h 1 #f)))') == '42'
	assert control_table_text(mut vm, '(hashtable-set! h 1 99) (hashtable-ref h 1 #f)') == '99'
	if _ := vm.eval('(hashtable-update! h 1 (lambda (x) (hashtable-delete! h 1) x) 0)') {
		assert false
	} else {
		assert err.msg().contains('must not mutate')
	}
	// Eq/eqv updater purity is the standard precondition. If violated, commit
	// still looks up the current array/bucket state rather than corrupting it.
	assert control_table_text(mut vm, '(define fast (make-eqv-hashtable)) (hashtable-set! fast 1 1)
	 (hashtable-update! fast 1 (lambda (x) (hashtable-clear! fast) (hashtable-set! fast 2 100) 42) 0)
	 (list (hashtable-size fast) (hashtable-ref fast 1 0) (hashtable-ref fast 2 0))') == '(2 42 100)'
}

fn test_hashtable_callbacks_share_parameters_budgets_and_exit_control() {
	mut vm := new()
	vm.eval('(define p (make-parameter 0))') or { panic(err) }
	vm.register('host-hash', fn (mut vm VM, _args []Value) !Value {
		assert vm.eval('(p)')!.as_integer()! == 42
		return integer(0)
	}) or { panic(err) }
	assert control_table_text(mut vm, '(parameterize ((p 42)) (hashtable-ref (make-hashtable host-hash =) 1 99))') == '99'
	for emergency in [false, true] {
		name := if emergency { 'emergency-exit' } else { 'exit' }
		for expression in [
			'(hashtable-ref (make-hashtable (lambda (x) (@exit 7)) =) 1 #f)',
			'(let ((h (make-hashtable (lambda (x) 0) (lambda (a b) (@exit 7))))) (hashtable-set! h 1 1) (hashtable-ref h 1 #f))',
			'(hashtable-update! (make-eqv-hashtable) 1 (lambda (x) (@exit 7)) 0)',
		] {
			code := expression.replace('@exit', name)
			if _ := vm.eval('(define mark 0) (dynamic-wind (lambda () (set! mark 1))
			 (lambda () ${code}) (lambda () (set! mark 2)))') {
				assert false
			} else {
				assert err is ExitRequest
				if err is ExitRequest {
					assert err.status == 7 && err.emergency == emergency
				}
			}
			assert vm.active.len == 0
			assert control_table_text(mut vm, 'mark') == if emergency { '1' } else { '2' }
		}
	}
	mut limited := new_with_options(Options{ max_steps: 180 }) or { panic(err) }
	if _ := limited.eval('(hashtable-ref (make-hashtable (lambda (x) (let loop () (loop))) =) 1 #f)') {
		assert false
	} else {
		assert err.msg().contains('step limit')
	}
	assert limited.active.len == 0
}
