module scheme

import arena

fn goops_generic_text(mut vm VM, source string) string {
	return write(vm.eval(source) or { panic('${source}: ${err}') }) or { panic(err) }
}

fn test_goops_direct_generic_and_method_api_matches_guile() {
	mut vm := new()
	assert goops_generic_text(mut vm, '(import (vile goops))
 (list (generic-function-name (make-generic #f))
  (generic-function-name (make-generic #t))
  (generic-function-name (make-generic 0)))') == '(cache-miss #t 0)'
	actual := goops_generic_text(mut vm, '(import (vile goops))
 (define g (make-generic (quote g)))
 (define m (make <method> #:specializers (list <object>)
  #:procedure (lambda (x) 10)))
 (list (class-name (class-of g)) (class-name (class-of m))
  (procedure? g) (instance? g) (instance? m)
  (is-a? g <applicable>) (is-a? g <procedure>)
  (method-generic-function m))')
	assert actual == '(<generic> <method> #t #t #t #t #f #f)'
	assert goops_generic_text(mut vm, '(add-method! g m)
 (list (g (make <object>))
  (eq? (method-generic-function m) g)
  (generic-function-name g)
  (map class-name (method-specializers m))
  (eq? (method-procedure m) (method-procedure (car (generic-function-methods g)))))') ==
		'(10 #t g (<object>) #t)'
	if _ := vm.eval('(g 7)') { panic('accepted call without applicable method') }
}

fn test_goops_generic_dispatch_prefers_more_specific_classes_and_first_argument() {
	mut vm := new()
	mut actual := goops_generic_text(mut vm, '(import (vile goops))
 (define-class <base> ())
 (define-class <child> (<base>))
 (define g (make-generic (quote g)))
 (add-method! g (make <method> #:specializers (list <object>)
  #:procedure (lambda (x) (quote object))))
 (add-method! g (make <method> #:specializers (list <base>)
  #:procedure (lambda (x) (quote base))))
 (add-method! g (make <method> #:specializers (list <child>)
  #:procedure (lambda (x) (quote child))))
 (list (g (make <child>)) (g (make <base>)) (g (make <object>)))')
	assert actual == '(child base object)'
	actual = goops_generic_text(mut vm, '(define combine (make-generic (quote combine)))
 (add-method! combine (make <method> #:specializers (list <base> <object>)
  #:procedure (lambda (x y) (quote first))))
 (add-method! combine (make <method> #:specializers (list <object> <base>)
  #:procedure (lambda (x y) (quote second))))
 (list (combine (make <child>) (make <object>))
  (combine (make <object>) (make <child>))
  (combine (make <child>) (make <child>)))')
	assert actual == '(first second first)'
}

fn test_goops_generic_rejects_cross_arena_method_publication() {
	mut owner_region := arena.new()
	defer { owner_region.free() }
	owner_region.push()
	mut vm := new()
	goops_generic_text(mut vm, '(import (vile goops))
 (define g (make-generic (quote g)))
 (add-method! g (make <method> #:specializers (list <object>)
  #:procedure (lambda (x) 42)))')
	owner_region.pop()
	mut temporary := arena.new()
	temporary.push()
	if _ := vm.eval('(add-method! g (make <method> #:specializers (list <object>)
  #:procedure (lambda (x) 99)))') {
		panic('accepted method from temporary arena')
	}
	temporary.pop()
	temporary.free()
	owner_region.push()
	assert goops_generic_text(mut vm, '(g (make <object>))') == '42'
	owner_region.pop()
}

fn test_goops_generic_method_selection_allocates_nothing() {
	mut region := arena.new()
	defer { region.free() }
	region.push()
	mut vm := new()
	goops_generic_text(mut vm, '(import (vile goops))
 (define g (make-generic (quote g)))
 (add-method! g (make <method> #:specializers (list <object>)
  #:procedure (lambda (x) x)))
 (define object (make <object>))')
	g := vm.lookup('g') or { panic(err) }
	object := vm.lookup('object') or { panic(err) }
	args := [object]
	generic := vm.checked_goops_generic(g) or { panic(err) }
	before := region.used()
	for _ in 0 .. 1000 {
		_ = vm.goops_generic_target(generic, args) or { panic(err) }
	}
	delta := region.used() - before
	region.pop()
	assert delta == 0
}

fn test_goops_duplicate_methods_replace_and_can_be_shared() {
	mut vm := new()
	assert goops_generic_text(mut vm, '(import (vile goops))
 (define g (make-generic (quote g)))
 (define h (make-generic (quote h)))
 (define empty (make <method>))
 (define first (make <method> #:specializers (list <number>)
  #:procedure (lambda (x) 1)))
 (define second (make <method> #:specializers (list <number>)
  #:procedure (lambda (x) 2)))
 (add-method! g empty)
 (add-method! g first)
 (add-method! g second)
 (list (method-procedure empty) (method-specializers empty)
  (length (generic-function-methods g))
  (eq? (car (generic-function-methods g)) second)
  (eq? (method-generic-function first) g)
  (g 1))') == '(#f () 2 #t #t 2)'
	if _ := vm.eval('(g)') { panic('accepted empty method without procedure') }
	assert goops_generic_text(mut vm, '(define empty-g (make-generic (quote empty-g)))
 (add-method! empty-g empty)
 (generic-function-methods empty-g)') != '()'
	if _ := vm.eval('(empty-g 1)') { panic('accepted fixed-arity empty method with one argument') }
	assert goops_generic_text(mut vm, '(add-method! h first)
 (list (g 1) (h 1) (eq? (method-generic-function first) h))') == '(2 1 #t)'
	assert goops_generic_text(mut vm, '(add-method! h second)
 (add-method! h second)
 (list (g 1) (h 1) (length (generic-function-methods h)))') == '(2 2 1)'
}

fn test_define_generic_is_scoped_hygienic_and_works_in_both_frontends() {
	mut vm := new()
	assert goops_generic_text(mut vm, '(import (vile goops))
 (let ((make-generic #f))
  (define-generic local)
  (add-method! local (make <method> #:specializers (list <number>)
   #:procedure (lambda (x) (+ x 1))))
  (list (generic-function-name local) (local 41)))') == '(local 42)'
	vm.eval('(define method_class <method>) (define number_class <number>)') or { panic(err) }
	alt := vm.eval_alt('import((vile,goops))
 define-generic(square)
 add-method!(square, make(method_class, #:specializers, list(number_class),
  #:procedure, fn(x) { x * x }))
 square(6)') or { panic(err) }
	assert alt.whole() == 36
	assert goops_generic_text(mut vm, '(generic-function-name square)') == 'square'
	assert goops_generic_text(mut vm, '(define (older x) (+ x 1))
 (define-generic older)
 (list (older 41) (length (generic-function-methods older)))') == '(42 1)'
	assert goops_generic_text(mut vm, '(let ((define-generic +))
  (define-generic 20 22))') == '42'
	for source in ['(define-generic)', '(define-generic 3)', '(define-generic x y)',
		'(list (define-generic x))'] {
		if _ := vm.eval(source) { panic('accepted invalid define-generic: ${source}') }
	}
}

fn test_define_method_creates_generic_dispatches_and_upgrades_procedures() {
	mut vm := new()
	assert goops_generic_text(mut vm, '(import (vile goops))
 (define-method (describe (x <number>)) (quote number))
 (define-method (describe (x <string>)) (quote string))
 (list (describe 1) (describe "x")
  (generic-function-name describe)
  (length (generic-function-methods describe)))') == '(number string describe 2)'
	assert goops_generic_text(mut vm, '(define (upgraded x) (+ x 1))
 (define-method (upgraded (x <string>)) (string-length x))
 (length (generic-function-methods upgraded))') == '2'
	assert goops_generic_text(mut vm, '(list (upgraded 41) (upgraded "hello"))') == '(42 5)'
	assert goops_generic_text(mut vm, '(let ()
  (define-method (local (x <number>)) (+ x 1))
  (define-method (local (x <string>)) (string-length x))
  (list (local 41) (local "hi")))') == '(42 2)'
	assert goops_generic_text(mut vm, '(define-generic describe)
 (length (generic-function-methods describe))') == '0'
	if _ := vm.eval('(describe 1)') { panic('redefined generic kept old methods') }
	vm.eval('(define method_class <method>) (define number_class <number>)') or { panic(err) }
	alt := vm.eval_alt('import((vile,goops))
 define-method((alt_method, (x, number_class)), x + 2)
 alt_method(40)') or { panic(err) }
	assert alt.whole() == 42
}

fn test_define_method_checks_arity_specializers_and_shadowed_keywords() {
	mut vm := new()
	assert goops_generic_text(mut vm, '(import (vile goops))
 (define-method (pick x) (quote fallback))
 (define-method (pick (x <number>)) (quote number))
 (list (pick 3) (pick "x"))') == '(number fallback)'
	if _ := vm.eval('(pick)') { panic('accepted a zero-argument call for a unary method') }
	if _ := vm.eval('(pick 1 2)') { panic('accepted two arguments for unary methods') }
	assert goops_generic_text(mut vm, '(let ((define-method +))
  (define-method 20 22))') == '42'
	for source in ['(define-method)', '(define-method (f))', '(define-method (f (x)) x)',
		'(define-method (f (x <number> 3)) x)', '(define-method (f (3 <number>)) 1)',
		'(list (define-method (f x) x))'] {
		if _ := vm.eval(source) { panic('accepted invalid define-method: ${source}') }
	}
	if _ := vm.eval('(define-method (bad (x 3)) x)') {
		panic('accepted a non-class specializer')
	}
	assert goops_generic_text(mut vm, '(let ((offset 1))
  (define-method (scoped (x <number>)) (+ x offset))
  (scoped 41))') == '42'
}

fn test_define_method_preserves_tail_calls_and_arena_ownership() {
	mut region := arena.new()
	defer { region.free() }
	region.push()
	mut vm := new_with_options(Options{ max_frames: 4 }) or { panic(err) }
	assert goops_generic_text(mut vm, '(import (vile goops))
 (define-method (sum (n <number>) acc)
  (if (= n 0) acc (sum (- n 1) (+ acc n))))
 (sum 10000 0)') == '50005000'
	region.pop()
	mut temporary := arena.new()
	temporary.push()
	if _ := vm.eval('(define-method (sum (n <number>) acc) 0)') {
		panic('published a method from a temporary arena')
	}
	temporary.pop()
	temporary.free()
	region.push()
	assert goops_generic_text(mut vm, '(sum 10000 0)') == '50005000'
	region.pop()
}

fn test_define_method_rest_signatures_match_guile_dispatch() {
	mut vm := new()
	assert goops_generic_text(mut vm, '(import (vile goops))
 (define-method (spread x . xs) (length xs))
 (define-method (spread x) (quote fixed))
 (define-method (all . args) (length args))
 (define-method (mix (x <number>) . xs) (+ x (length xs)))
 (list (spread 1) (spread 1 2 3) (all) (all 1 2)
  (mix 40 (quote a) (quote b)))') == '(fixed 2 0 2 42)'
	assert goops_generic_text(mut vm, '(let ((specializers
  (method-specializers (car (generic-function-methods all)))))
  (eq? specializers <top>))') == '#t'
	for source in ['(define-method (wrong x . x) x)', '(define-method (wrong x x) x)',
		'(define-method (wrong . 3) 3)'] {
		if _ := vm.eval(source) { panic('accepted invalid rest method: ${source}') }
	}
}

fn test_goops_direct_dotted_specializer_lists_match_guile() {
	mut vm := new()
	assert goops_generic_text(mut vm, '(import (vile goops))
 (define g (make-generic (quote g)))
 (define m (make <method> #:specializers (cons <number> <top>)
  #:procedure (lambda (x . xs) (length xs))))
 (add-method! g m)
 (list (g 1) (g 1 2 3)
  (eq? (cdr (method-specializers m)) <top>))') == '(0 2 #t)'
	if _ := vm.eval('(g "x")') { panic('accepted a mismatched fixed specializer') }
	if _ := vm.eval('(define cyclic (cons <number> (quote ())))
 (set-cdr! cyclic cyclic)
 (make <method> #:specializers cyclic #:procedure (lambda (x) x))') {
		panic('accepted cyclic method specializers')
	}
}

fn test_make_generic_class_yields_callable_generic() {
	mut vm := new()
	assert goops_generic_text(mut vm, '(import (vile goops))
 (define unnamed (make <generic>))
 (define named (make <generic> #:name (quote named)))
 (define no-name (make <generic> #:name #f))
 (add-method! named (make <method> #:specializers (list <number>)
  #:procedure (lambda (x) (+ x 1))))
 (list (generic-function-name unnamed) (generic-function-name named)
  (generic-function-name no-name)
  (class-name (class-of named)) (procedure? named)
  (named 41))') == '(cache-miss named cache-miss <generic> #t 42)'
	for source in ['(make <generic> #:name)', '(make <generic> 1 2)'] {
		if _ := vm.eval(source) { panic('accepted invalid generic initargs: ${source}') }
	}
	assert goops_generic_text(mut vm, '(generic-function-name (make <generic> #:unsupported 1))') == 'cache-miss'
}

fn test_next_method_uses_class_precedence_and_can_escape() {
	mut vm := new()
	assert goops_generic_text(mut vm, '(import (vile goops))
 (define-class <base> ())
 (define-class <child> (<base>))
 (define-method (describe (x <base>)) (list (quote base)))
 (define-method (describe (x <child>)) (cons (quote child) (next-method)))
 (describe (make <child>))') == '(child base)'
	assert goops_generic_text(mut vm, '(define saved #f)
 (define-method (capture (x <base>)) (quote base))
 (define-method (capture (x <child>))
  (set! saved next-method)
  (quote child))
 (list (capture (make <child>)) (saved))') == '(child base)'
	assert goops_generic_text(mut vm, '(define-method (replace (x <base>)) (quote base))
 (define-method (replace (x <child>)) (next-method (make <base>)))
 (replace (make <child>))') == 'base'
	assert goops_generic_text(mut vm, '(define-method (nested (x <base>)) (quote base))
 (define-method (nested (x <child>))
  (let ((call-later (lambda () (next-method))))
   (call-later)))
 (nested (make <child>))') == 'base'
	assert goops_generic_text(mut vm, '(define saved-old #f)
 (define-method (stable (x <base>)) (quote old-base))
 (define-method (stable (x <child>))
  (set! saved-old next-method)
  (quote child))
 (stable (make <child>))
 (define-method (stable (x <base>)) (quote new-base))
 (list (saved-old) (stable (make <base>)))') == '(old-base new-base)'
	if _ := vm.eval('(define-method (lonely (x <number>)) (next-method))
 (lonely 1)') {
		panic('accepted next-method without a next applicable method')
	}
	assert goops_generic_text(mut vm, '(define-method (shadow next-method) next-method)
 (shadow 42)') == '42'
	vm.eval('(define base_class <base>) (define child_class <child>)') or { panic(err) }
	alt := vm.eval_alt('import((vile,goops))
 define-method((alt_next, (x, base_class)), 40)
 define-method((alt_next, (x, child_class)), next-method() + 2)
 alt_next(make(child_class))') or { panic(err) }
	assert alt.whole() == 42
}
