module scheme

fn goops_syntax_text(mut vm VM, source string) string {
	value := vm.eval(source) or { panic('${source}: ${err}') }
	return write(value) or { panic(err) }
}

fn test_define_class_evaluates_init_value_once_and_uses_private_helpers() {
	mut vm := new()
	actual := goops_syntax_text(mut vm, '(import (vile goops))
 (define n 0)
 (let ((make-class #f) (list #f))
  (define-class <point> ()
   (x #:init-keyword #:x)
   (y #:init-value (begin (set! n (+ n 1)) n)))
  (vector (class-name <point>)
   (slot-ref (make <point> #:x 4) (quote x))
   (slot-ref (make <point>) (quote y))
   (slot-ref (make <point>) (quote y)) n))')
	assert actual == '#(<point> 4 1 1 1)'
}

fn test_define_class_uses_r7_imports_and_both_frontends() {
	mut vm := new()
	actual := goops_syntax_text(mut vm, '(import (prefix (vile goops) g:))
 (g:define-class <a> () (x #:init-value 2))
 (g:define-class <b> (<a>) (y #:init-value 3))
 (define b (g:make <b>))
 (list (map g:class-name (g:class-precedence-list <b>))
  (g:slot-ref b (quote x)) (g:slot-ref b (quote y)))')
	assert actual == '((<b> <a> <object> <top>) 2 3)'
	alt := vm.eval_alt('import((vile,goops))
 define-class(local_class, (), (value, #:init-value, 9))
 item := make(local_class)
 slot-ref(item, quote(value))') or { panic(err) }
	assert alt.whole() == 9
}

fn test_define_class_init_form_runs_per_unsupplied_instance() {
	mut vm := new()
	actual := goops_syntax_text(mut vm, '(import (vile goops))
 (define n 0)
 (define-class <counter> ()
  (x #:init-keyword #:x #:init-form (begin (set! n (+ n 1)) n)))
 (list n (slot-ref (make <counter>) (quote x)) n
  (slot-ref (make <counter> #:x 8) (quote x)) n
  (slot-ref (make <counter>) (quote x)) n)')
	assert actual == '(0 1 1 8 1 2 2)'
	assert goops_syntax_text(mut vm, '(let ((seed 40))
  (define-class <local> ()
   (value #:init-form (call/cc (lambda (k) (set! seed (+ seed 1)) (k seed)))))
  (list (slot-ref (make <local>) (quote value))
   (slot-ref (make <local>) (quote value))))') == '(41 42)'
	assert goops_syntax_text(mut vm, '(define-class <self> ()
  (name #:init-form (class-name <self>)))
 (slot-ref (make <self>) (quote name))') == '<self>'
	if _ := vm.eval('(define-class <bad-init> () (value #:init-form (values 1 2)))
 (make <bad-init>)') {
		panic('accepted multiple values from slot init-form')
	}
}

fn test_define_class_rejects_malformed_slots_and_expression_positions() {
	mut vm := new()
	assert goops_syntax_text(mut vm, '(let ((define-class +)) (define-class 20 22))') == '42'
	for source in ['(define-class)', '(define-class <x>)', '(define-class 3 ())', '(define-class <x> 2)',
		'(define-class <x> () (x #:init-value))', '(define-class <x> () (x #:init-keyword 3))',
		'(list (define-class <x> ()))'] {
		if _ := vm.eval(source) { panic('accepted invalid define-class: ${source}') }
	}
	assert goops_syntax_text(mut vm, '(define-class <okay> () (x #:init-value 5))
  (slot-ref (make <okay>) (quote x))') == '5'
}
