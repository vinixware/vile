module scheme

// Independent procedural-syntax runtime oracles. Authored, not executed here.
fn review_syntax_runtime_vm() &VM {
	return new_with_options(Options{ max_steps: 4000000, max_frames: 16 }) or { panic(err.msg()) }
}

fn review_syntax_runtime_text(mut vm VM, source string) string {
	value := vm.eval(source) or { panic('${source}: ${err.msg()}') }
	return write(value) or { panic(err.msg()) }
}

fn review_syntax_host_fender(mut vm VM, args []Value) !Value {
	check_arity('review-host-fender', args.len, 1, 1)!
	value := args[0]
	vm.eval('(set! host-count (+ host-count 1))')!
	return value
}

fn review_syntax_host_resume(mut vm VM, args []Value) !Value {
	check_arity('review-host-resume', args.len, 1, 1)!
	continuation := args[0]
	return vm.call(continuation, [boolean(true)])
}

fn test_independent_syntax_runtime_input_once_and_ordered_fender_fallback() {
	mut vm := review_syntax_runtime_vm()
	assert review_syntax_runtime_text(mut vm, "
 (define reads 0) (define checks 0)
 (define result
  (syntax-case (begin (set! reads (+ reads 1)) '(7)) ()
   ((x) (begin (set! checks (+ checks 1)) #f) 999)
   ((y) (begin (set! checks (+ checks 1)) #t) (syntax->datum (syntax y)))))
 (list reads checks result)") == '(1 2 7)'
}

fn test_independent_syntax_runtime_failed_fender_closures_keep_fresh_clause_locations() {
	mut vm := review_syntax_runtime_vm()
	vm.eval('
 (define (select n)
  (let ((escaped #f))
   (syntax-case (list n) ()
    ((x) (begin (set! escaped (lambda () (syntax->datum (syntax x)))) #f) 999)
    ((y) (list escaped (syntax->datum (syntax y)))))))
 (define a (select 1)) (define b (select 2)) (select 99)') or { panic(err.msg()) }
	gc_collect()
	assert review_syntax_runtime_text(mut vm, '(list ((car a)) ((car b)) (cadr a) (cadr b))') == '(1 2 1 2)'
}

fn test_independent_syntax_runtime_fender_continuation_is_multishot_across_accept_and_reject() {
	mut vm := review_syntax_runtime_vm()
	assert review_syntax_runtime_text(mut vm, "
 (define resume #f)
 (syntax-case '(7) ()
  ((x) (call/cc (lambda (k) (set! resume k) #f)) (syntax->datum (syntax x)))
  (_ 99))") == '99'
	for source, expected in {
		'(resume #t)': '7'
		'(resume #f)': '99'
	} {
		assert review_syntax_runtime_text(mut vm, source) == expected
		assert vm.active.len == 0
	}
	gc_collect()
	assert review_syntax_runtime_text(mut vm, '(resume #t)') == '7'
}

fn test_independent_syntax_runtime_output_continuation_preserves_multiple_values_after_accept() {
	mut vm := review_syntax_runtime_vm()
	assert review_syntax_runtime_text(mut vm, "
 (define again #f)
 (call-with-values
  (lambda ()
   (syntax-case '(8) ()
    ((x) #t (call/cc (lambda (k) (set! again k) (values (syntax->datum (syntax x)) 9))))))
  list)") == '(8 9)'
	assert review_syntax_runtime_text(mut vm, '(again 4 5 6)') == '(4 5 6)'
	assert review_syntax_runtime_text(mut vm, '(again)') == '()'
	assert review_syntax_runtime_text(mut vm, '(again 42)') == '(42)'
}

fn test_independent_syntax_runtime_zero_and_many_clause_output_values() {
	for source, expected in {
		'(call-with-values (lambda () (syntax-case 0 () (_ (values)))) list)':                         '()'
		'(call-with-values (lambda () (syntax-case 0 () (_ #t (values 1 2 3)))) list)':                '(1 2 3)'
		'(call-with-values (lambda () (syntax-case 0 () (_ #f (values 999)) (_ (values 4 5)))) list)': '(4 5)'
	} {
		mut vm := review_syntax_runtime_vm()
		assert review_syntax_runtime_text(mut vm, source) == expected
	}
}

fn test_independent_syntax_runtime_fender_return_exits_source_function_in_tail_and_non_tail_contexts() {
	for source in [
		"((lambda () (syntax-case '(1) () ((x) (return 42) (syntax x)) (_ 99))))",
		"((lambda () (+ 1 (syntax-case '(1) () ((x) (return 42) (syntax x)) (_ 99)))))",
	] {
		mut vm := review_syntax_runtime_vm()
		assert review_syntax_runtime_text(mut vm, source) == '42'
	}
	mut vm := review_syntax_runtime_vm()
	assert review_syntax_runtime_text(mut vm, "
 (define p (make-parameter 1))
 (define result
  ((lambda ()
    (parameterize ((p 9))
     (syntax-case '(1) () ((x) (return (p)) (syntax x))))
    0)))
 (list result (p))") == '(9 1)'
}

fn test_independent_syntax_runtime_templates_combine_nested_repetition_frames_and_shadowing() {
	mut vm := review_syntax_runtime_vm()
	assert review_syntax_runtime_text(mut vm, "
 (syntax-case '((1 2) (3 4)) ()
  (((x ...) ...)
   (syntax-case '(10 20) ()
    ((y ...) (syntax->datum (syntax (((x y) ...) ...)))))))") == '(((1 10) (2 20)) ((3 10) (4 20)))'
	assert review_syntax_runtime_text(mut vm, "
 (syntax-case '(1) ()
  ((x) (syntax-case '(2) () ((x) (syntax->datum (syntax x))))))") == '2'
	assert review_syntax_runtime_text(mut vm, "
 (syntax-case '(1) ()
  ((x) (list (let ((x 42)) (list x (syntax->datum (syntax x))))
             (syntax->datum (syntax x)))))") == '((42 x) 1)'
}

fn test_independent_syntax_runtime_legacy_macro_definition_site_pattern_alias_is_detached_aware() {
	mut vm := review_syntax_runtime_vm()
	assert review_syntax_runtime_text(mut vm, "
 (syntax-case '(42) ()
  ((x) (let-syntax ((emit (syntax-rules () ((_) (syntax x)))))
         (syntax->datum (emit)))))") == '42'
	assert review_syntax_runtime_text(mut vm, "
 (syntax-case '(1 2 3) ()
  ((x ...)
   (let-syntax ((emit (syntax-rules () ((_) (... (syntax (x ...)))))))
    (syntax->datum (emit)))))") == '(1 2 3)'
}

fn test_independent_syntax_runtime_accepted_outputs_keep_tail_calls_bounded() {
	for clauses in [
		'((x) (if (= n 0) acc (loop (- n 1) (+ acc 1))))',
		'((x) #t (if (= n 0) acc (loop (- n 1) (+ acc 1))))',
		'((x) #f 999) ((y) #t (if (= n 0) acc (loop (- n 1) (+ acc 1))))',
	] {
		mut vm := review_syntax_runtime_vm()
		source := '(define (loop n acc) (syntax-case (list n) () ' + clauses + ')) (loop 5000 0)'
		assert review_syntax_runtime_text(mut vm, source) == '5000'
		assert vm.active.len == 0
	}
}

fn test_independent_syntax_runtime_native_fender_reentry_and_live_continuation_transfer() {
	mut vm := review_syntax_runtime_vm()
	vm.register('review-host-fender', review_syntax_host_fender) or { panic(err.msg()) }
	vm.register('review-host-resume', review_syntax_host_resume) or { panic(err.msg()) }
	assert review_syntax_runtime_text(mut vm, "
 (define host-count 0)
 (define result
  (syntax-case '(42) ()
   ((x) (review-host-fender #f) 999)
   ((y) (review-host-fender #t) (syntax->datum (syntax y)))))
 (list result host-count)") == '(42 2)'
	assert review_syntax_runtime_text(mut vm, "
 (syntax-case '(7) ()
  ((x) (call/cc (lambda (k) (review-host-resume k))) (syntax->datum (syntax x))))") == '7'
	assert vm.active.len == 0
}

fn test_independent_syntax_runtime_fender_break_and_continue_cross_only_transparent_helpers() {
	mut vm := review_syntax_runtime_vm()
	assert review_syntax_runtime_text(mut vm, '
 (let ((total 0))
  (do ((i 0 (+ i 1))) ((= i 5) total)
   (syntax-case (list i) ()
    ((x) (if (= i 2) (continue) #t)
     (set! total (+ total (syntax->datum (syntax x))))))))') == '8'
	assert review_syntax_runtime_text(mut vm, '
 (let ((total 0))
  (do ((i 0 (+ i 1))) ((= i 5) total)
   (syntax-case (list i) ()
    ((x) (if (= i 3) (break) #t)
     (set! total (+ total (syntax->datum (syntax x)))))))
  total)') == '3'
}

fn test_independent_syntax_runtime_binding_errors_are_located_and_leave_vm_reusable() {
	mut vm := review_syntax_runtime_vm()
	for source, expected in {
		"(syntax-case '(1) () ((x) x))":             'may only be referenced within syntax'
		"(syntax-case '(1) () ((x) (set! x 2)))":    'cannot assign pattern variable'
		"(syntax-case '(1) () ((x) #f (syntax x)))": 'no matching syntax-case clause'
	} {
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err.msg().contains(expected), err.msg()
			assert err is EvalError && err.line > 0
		}
		assert vm.active.len == 0
		assert review_syntax_runtime_text(mut vm, "(syntax-case '(42) () ((x) (syntax->datum (syntax x))))") == '42'
	}
}

fn test_independent_syntax_runtime_return_operand_remains_tail_through_non_tail_binding_helper() {
	for clause in [
		'(_ (if (= n 0) 0 (f (- n 1))))',
		'(_ #t (if (= n 0) 0 (f (- n 1))))',
	] {
		mut vm := review_syntax_runtime_vm()
		source := '(define (f n) (let () (return (syntax-case n () ' + clause + '))) 999) (f 5000)'
		assert review_syntax_runtime_text(mut vm, source) == '0'
	}
}

fn test_independent_syntax_runtime_input_continuation_keeps_pending_private_function_handle() {
	mut vm := review_syntax_runtime_vm()
	assert review_syntax_runtime_text(mut vm, "
 (define input-resume #f)
 (syntax-case (call/cc (lambda (k) (set! input-resume k) '(1))) ()
  ((x) (syntax->datum (syntax x))))") == '1'
	gc_collect()
	assert review_syntax_runtime_text(mut vm, "(input-resume '(2))") == '2'
	assert review_syntax_runtime_text(mut vm, "(input-resume '(3))") == '3'
	assert vm.active.len == 0
}
