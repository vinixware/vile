module scheme

fn goops_keyword_text(mut vm VM, source string) string {
	value := vm.eval(source) or { panic('${source}: ${err}') }
	return write(value) or { panic(err) }
}

fn test_goops_define_method_star_matches_guile_optional_keyword_rest_example() {
	mut vm := new()
	actual := goops_keyword_text(mut vm, '(import (vile goops))
 (define-method* (foo (a <integer>) b #:optional c
                  #:key (d 2) e #:rest f)
  (list a b c d e f))
 (foo 1 (quote x) #:d 3 (quote y))')
	assert actual == '(1 x #f 3 #f (#:d 3 y))'
	assert goops_keyword_text(mut vm, '(foo 1 (quote x) 9 #:e 7)') ==
		'(1 x 9 2 7 (#:e 7))'
	assert goops_keyword_text(mut vm, '(let ((s (method-specializers
  (car (generic-function-methods foo)))))
  (list (class-name (car s)) (class-name (cadr s)) (eq? (cddr s) <top>)))') ==
		'(<integer> <top> #t)'
}

fn test_goops_define_method_star_dispatch_next_method_and_escaped_next() {
	mut vm := new()
	actual := goops_keyword_text(mut vm, '(import (vile goops))
 (define saved #f)
 (define-method* (f (x <number>) #:key (y 1)) (+ x y))
 (define-method* (f (x <integer>) #:key (y 1))
  (set! saved next-method)
  (+ 1 (next-method)))
 (list (f 4 #:y 5) (saved))')
	assert actual == '(10 9)'
	assert goops_keyword_text(mut vm, '(f 4)') == '6'
}

fn test_goops_define_method_star_rejects_invalid_calls_and_signatures() {
	mut vm := new()
	goops_keyword_text(mut vm, '(import (vile goops))
 (define-method* (f (x <number>) #:key (y 2)) (+ x y))')
	for source in ['(f 1 #:unknown 3)', '(f 1 #:y)', '(f 1 2)',
		'(define-method* (bad (x <number>) #:key (x 2)) x)', '(define-method* (bad (x <number> 3)) x)',
		'(define-method* (bad #:optional x #:optional y) x)', '(list (define-method* (bad x) x))'] {
		if _ := vm.eval(source) { panic('accepted invalid keyword method: ${source}') }
	}
	assert goops_keyword_text(mut vm, '(f 1 #:y 3)') == '4'
}

fn test_goops_define_method_star_lexical_and_vile_frontend() {
	mut vm := new()
	assert goops_keyword_text(mut vm, '(let ((define-method* +))
  (define-method* 20 22))') == '42'
	assert goops_keyword_text(mut vm, '(import (vile goops))
 (let ((offset 5))
  (define-method* (local (x <number>) #:key (y 1)) (+ x y offset))
  (local 2 #:y 3))') == '10'
	alt := vm.eval_alt('import((vile,goops))
 number_cls := class-of(1)
 |define-method*|((alt_method, (x, number_cls), #:key, (y, 2)), x + y)
 alt_method(4, #:y, 3)') or { panic(err) }
	assert alt.whole() == 7
}

fn test_goops_method_star_constructs_attachable_keyword_methods() {
	mut vm := new()
	actual := goops_keyword_text(mut vm, '(import (vile goops))
 (define g (make-generic (quote g)))
 (define base (method* ((x <number>) #:key (y 1)) (+ x y)))
 (define child (method* ((x <integer>) #:key (y 1)) (+ 1 (next-method))))
 (define before (list (is-a? base <method>)
  (method-generic-function base) ((method-procedure base) 3 #:y 4)))
 (add-method! g base) (add-method! g child)
 (list before (g 4 #:y 5) (eq? (method-generic-function child) g))')
	assert actual == '((#t #f 7) 10 #t)'
	assert goops_keyword_text(mut vm, '(let ((method* +)) (method* 20 22))') == '42'
	alt := vm.eval_alt('number_cls := class-of(1)
 alt_instance := |method*|(((x, number_cls), #:key, (y, 2)), x + y)
 (method-procedure(alt_instance))(3, #:y, 4)') or { panic(err) }
	assert alt.whole() == 7
}

fn test_goops_keyword_method_syntax_imports_with_r7_prefix() {
	mut vm := new()
	assert goops_keyword_text(mut vm, '(import (prefix (vile goops) g:))
 (g:define-method* (f (x g:<number>) #:key (y 2)) (+ x y))
 (define m (g:method* ((x g:<number>) #:key (y 3)) (+ x y)))
 (list (f 4 #:y 5) ((g:method-procedure m) 4 #:y 5))') == '(9 9)'
}
