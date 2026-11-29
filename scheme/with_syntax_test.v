module scheme

fn with_syntax_text(mut vm VM, source string) string {
	return write(vm.eval(source) or { panic('${source}: ${err.msg()}') }) or { panic(err) }
}

fn test_with_syntax_destructures_parallel_inputs_and_nested_ellipses() {
	mut vm := new()
	assert with_syntax_text(mut vm, "(syntax->datum
  (with-syntax (((x ...) '(1 2)) ((y . ys) '(3 4 5))) (syntax (x ... y . ys))))") == '(1 2 3 4 5)'
	assert with_syntax_text(mut vm, '(with-syntax ((x (syntax 1)))
  (syntax->datum (with-syntax ((x (syntax 2)) (y (syntax x))) (syntax (x y)))))') == '(2 1)'
	assert with_syntax_text(mut vm, "(syntax->datum (with-syntax ((((x ...) ...) '((1 2) () (3)))) (syntax (x ... ...))))") == '(1 2 3)'
}

fn test_with_syntax_supports_empty_bindings_definitions_and_escaped_pattern_closures() {
	mut vm := new()
	assert with_syntax_text(mut vm, '(with-syntax () 1 42)') == '42'
	assert with_syntax_text(mut vm, '(define saved
  (with-syntax ((x (syntax 42))) (define (get) (syntax x)) get))
  (syntax->datum (saved))') == '42'
	gc_collect()
	assert with_syntax_text(mut vm, '(syntax->datum (saved))') == '42'
}

fn test_with_syntax_evaluates_rhs_once_in_order_without_capturing_list_or_let() {
	mut vm := new()
	assert with_syntax_text(mut vm, "(define seen '())
  (with-syntax ((x (begin (set! seen (cons 1 seen)) 20))
                (y (begin (set! seen (cons 2 seen)) 22)))
   (list (syntax->datum (syntax x)) (syntax->datum (syntax y)) (reverse seen)))") == '(20 22 (1 2))'
	assert with_syntax_text(mut vm, '(let ((list #f) (let #f))
  (with-syntax ((x (syntax 42))) (syntax->datum (syntax x))))') == '42'
	vm.eval('(set! list #f)') or { panic(err) }
	assert with_syntax_text(mut vm, '(with-syntax ((x 42)) (syntax->datum (syntax x)))') == '42'
}

fn test_with_syntax_exposes_values_results_and_source_control_transfer() {
	mut vm := new()
	assert with_syntax_text(mut vm, '(call-with-values (lambda () (with-syntax () (values 20 22))) +)') == '42'
	assert with_syntax_text(mut vm, '(define (f) (with-syntax ((x 42)) (return (syntax->datum (syntax x))) missing) 99) (f)') == '42'
	assert with_syntax_text(mut vm, '(define (g) (return (with-syntax ((x 42)) (syntax->datum (syntax x)))) missing) (g)') == '42'
}

fn test_with_syntax_is_hygienic_inside_real_transformers_and_exports() {
	mut vm := new()
	assert with_syntax_text(mut vm, '(define-syntax parallel
  (lambda (stx)
   (syntax-case stx ()
    ((_ ((name init) ...) body ...)
     (with-syntax (((tmp ...) (generate-temporaries (syntax (name ...)))))
      (syntax (let ((tmp init) ...) (let ((name tmp) ...) body ...))))))))
  (let ((t 99) (x 10)) (parallel ((x (+ x 1)) (y x)) (list x y t)))') == '(11 10 99)'
	assert with_syntax_text(mut vm, '(import (scheme base) (rename (vile syntax-case) (with-syntax bind-stx)))
  (syntax->datum (bind-stx ((x 42)) (syntax x)))') == '42'
}

fn test_with_syntax_vile_frontend_and_keyword_shadowing() {
	mut vm := new()
	assert (vm.eval_alt('syntax->datum(with-syntax((x(syntax(42)),),syntax(x)))') or { panic(err) }).as_integer() or { panic(err) } == 42
	assert with_syntax_text(mut vm, '(let ((with-syntax (lambda (x) x))) (with-syntax 42))') == '42'
}

fn test_with_syntax_reports_bad_bindings_patterns_values_and_vm_recovers() {
	for source in ['(with-syntax)', '(with-syntax ())', '(with-syntax 42 1)', '(with-syntax ((x)) 1)',
		'(with-syntax ((x 1 2)) 1)', '(with-syntax ((x 1) (x 2)) (syntax x))',
		'(with-syntax (((a b) (syntax (1)))) (syntax a))', '(with-syntax ((x 1)) x)',
		'(with-syntax ((x (values))) (syntax x))', '(with-syntax ((x (values 1 2))) (syntax x))'] {
		mut vm := new()
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err is EvalError, '${source}: ${err.msg()}'
		}
		assert vm.active.len == 0
		assert with_syntax_text(mut vm, '(+ 20 22)') == '42'
	}
}

fn test_with_syntax_maintains_tail_space_for_repeated_matching() {
	mut vm := new_with_options(Options{ max_steps: 2000000, max_frames: 12 }) or { panic(err) }
	assert with_syntax_text(mut vm, '(define (loop n)
  (with-syntax ((x n)) (if (= n 0) (syntax->datum (syntax x)) (loop (- n 1)))))
  (loop 10000)') == '0'
}
