module scheme

import arena

fn procedural_text(mut vm VM, source string) string {
	return write(vm.eval(source) or { panic('${source}: ${err}') }) or { panic(err) }
}

fn test_procedural_syntax_expressions_wrap_constants_and_convert_their_values() {
	mut vm := new()
	for source, expected in {
		'(syntax->datum (syntax (hello 1 #(2 3))))':                     '(hello 1 #(2 3))'
		'(identifier? (syntax hello))':                                  '#t'
		'(identifier? (syntax (hello)))':                                '#f'
		'(identifier? 42)':                                              '#f'
		'(bound-identifier=? (syntax x) (syntax x))':                    '#t'
		'(free-identifier=? (syntax +) (syntax +))':                     '#t'
		'(bound-identifier=? (syntax x) (syntax y))':                    '#f'
		'(syntax->datum (datum->syntax (syntax x) (quote (a #(b 1)))))': '(a #(b 1))'
	} {
		assert procedural_text(mut vm, source) == expected, source
	}
	value := vm.eval('(syntax x)') or { panic(err) }
	data := syntax_object_ref(value) or { panic(err) }
	assert voidptr(data.data.owner) == voidptr(vm.owner)
}

fn test_procedural_syntax_case_matches_raw_wrapped_and_empty_inputs() {
	mut vm := new()
	for source, expected in {
		'(syntax-case 42 () (x (syntax->datum (syntax x))))':                                           '42'
		"(syntax-case '(1 2) () ((x y) (syntax->datum (syntax (y x)))))":                               '(2 1)'
		"(syntax-case '() () ((x ...) (syntax->datum (syntax (x ...)))))":                              '()'
		'(syntax-case (syntax (key 42)) (key) ((key x) (syntax->datum (syntax x))) (_ 0))':             '42'
		"(syntax-case '(other 42) (key) ((key x) 1) ((_ x) 2))":                                        '2'
		'(let ((key 1)) (syntax-case (syntax key) (key) (key #t) (_ #f)))':                             '#t'
		"(syntax-case '#(1 2 3) () (#(x ... last) (syntax->datum (syntax (last x ...)))))":             '(3 1 2)'
		'(syntax-case (syntax (1 2 . end)) () ((x ... . tail) (syntax->datum (syntax (tail x ...)))))': '(end 1 2)'
	} {
		assert procedural_text(mut vm, source) == expected, source
	}
}

fn test_procedural_syntax_case_fenders_and_input_evaluate_in_order_once() {
	mut vm := new()
	assert procedural_text(mut vm, "(define visits 0) (define attempts 0)
 (syntax-case (begin (set! visits (+ visits 1)) '(7)) ()
  ((x) (begin (set! attempts (+ attempts 1)) #f) 0)
  ((x) (begin (set! attempts (+ attempts 10)) (identifier? (syntax x))) 1)
  ((x) #t (+ visits attempts (syntax->datum (syntax x))))
  (_ missing))") == '19'
	assert procedural_text(mut vm, '(syntax-case (syntax (hello)) () ((x) (identifier? (syntax x)) 1) (_ 2))') == '1'
	assert procedural_text(mut vm, "(syntax-case '(42) () ((x) (identifier? (syntax x)) 1) (_ 2))") == '2'
}

fn test_procedural_syntax_case_nested_frames_join_repetitions_and_keep_shadowing() {
	mut vm := new()
	assert procedural_text(mut vm, "(syntax-case '(1 2) () ((x ...)
  (syntax-case '(3 4) () ((y ...) (syntax->datum (syntax ((x y) ...)))))))") == '((1 3) (2 4))'
	assert procedural_text(mut vm, "(syntax-case '((1 2) () (3)) () (((x ...) ...)
  (syntax->datum (syntax (x ... ...)))))") == '(1 2 3)'
	assert procedural_text(mut vm, "(syntax-case '(1 2) () ((x ...)
  (syntax-case '(3 4) () ((x ...) (syntax->datum (syntax (x ...)))))))") == '(3 4)'
	assert procedural_text(mut vm, "(syntax-case '(42) () ((x) (let ((x 9)) (syntax->datum (syntax x)))))") == 'x'
	assert procedural_text(mut vm, "(syntax-case '(42) () ((x)
  (let-syntax ((emit (syntax-rules () ((_) (syntax x))))) (syntax->datum (emit)))))") == '42'
}

fn test_procedural_syntax_case_escaping_closures_retain_fresh_clause_locations() {
	mut vm := new()
	assert procedural_text(mut vm, '(define make
  (lambda (n) (syntax-case n () (x (lambda () (syntax->datum (syntax x)))))))
  (define a (make 1)) (define b (make 2)) (list (a) (b) (a))') == '(1 2 1)'
	assert procedural_text(mut vm, "(define saved #f)
 (syntax-case '(7) () ((x) (begin (set! saved (lambda () (syntax->datum (syntax x)))) #f) 0) (_ 42))
 (syntax-case '(8) () ((x) 99)) (saved)") == '7'
}

fn test_procedural_syntax_case_continuations_can_reselect_a_fender() {
	mut vm := new()
	assert procedural_text(mut vm, "(define k #f)
 (syntax-case '(7) () ((x) (call/cc (lambda (c) (set! k c) #t)) (syntax->datum (syntax x))) (_ 99))") == '7'
	assert procedural_text(mut vm, '(k #f)') == '99'
	assert procedural_text(mut vm, '(k #t)') == '7'
	assert procedural_text(mut vm, '(k #f)') == '99'
}

fn test_procedural_syntax_case_preserves_multiple_values_and_source_returns() {
	mut vm := new()
	for source in [
		"(call-with-values (lambda () (syntax-case '(7) () ((x) (values (syntax->datum (syntax x)) 8)))) list)",
		"(call-with-values (lambda () (syntax-case '(7) () ((x) #t (values (syntax->datum (syntax x)) 8)))) list)",
	] {
		assert procedural_text(mut vm, source) == '(7 8)'
	}
	assert procedural_text(mut vm, "((lambda () (syntax-case '(1) () ((x) (return 42) (syntax x)) (_ 99))))") == '42'
	assert procedural_text(mut vm, "((lambda () (+ 1 (syntax-case '(1) () ((x) (return 42) 99)))))") == '42'
	assert procedural_text(mut vm, "((lambda () (syntax-case '(1) () ((x) #t (return 42))) missing))") == '42'
}

fn test_procedural_syntax_case_output_is_tail_called_with_and_without_fenders() {
	for fender in ['', '#t'] {
		mut vm := new_with_options(Options{ max_frames: 12, max_steps: 0 }) or { panic(err) }
		source := '(define (go n) (syntax-case n () (x ${fender} (if (= (syntax->datum (syntax x)) 0) 42 (go (- n 1)))))) (go 5000)'
		assert procedural_text(mut vm, source) == '42', fender
	}
}

fn test_procedural_syntax_case_errors_validate_scope_shapes_and_literal_lists() {
	for source in [
		'(syntax-case 1 ())',
		'(syntax-case 1 (_) (_ 42))',
		'(syntax-case 1 (...) (_ 42))',
		'(syntax-case 1 (x x) (_ 42))',
		'(syntax-case 1 () (x))',
		'(syntax-case 1 () (x 1 2 3))',
		'(syntax-case 1 () ((x x) 42))',
		'(syntax-case 1 () (x x))',
		'(syntax-case 1 () (x (set! x 2)))',
		"(syntax-case '(1 2) () ((x ...) (syntax x)))",
		"(syntax-case '(1 2) () ((x ...) (syntax-case '(3) () ((y ...) (syntax ((x y) ...))))))",
	] {
		mut vm := new()
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err is EvalError, source
		}
	}
}

fn test_procedural_syntax_case_gc_free_arena_outputs_outlive_compiler_scratch() {
	mut owner := arena.new()
	owner.push()
	mut vm := new()
	output := vm.eval('(syntax-case (syntax (a b)) () ((x y) (syntax #(y x))))') or { panic(err) }
	for _ in 0 .. 10 { vm.eval("(syntax-case '(0) () ((x) #t (syntax x)))") or { panic(err) } }
	assert write(syntax_to_datum(output) or { panic(err) }) or { panic(err) } == '#(b a)'
	owner.pop()
	owner.free()
}
