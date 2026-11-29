module scheme

import arena

fn ensure_accessor_expect(mut vm VM, source string, expected string) {
	value := vm.eval(source) or { panic('${source}: ${err}') }
	actual := write(value) or { panic(err) }
	if actual != expected { panic('expected ${expected}, got ${actual}: ${source}') }
}

fn test_ensure_accessor_preserves_original_generic_class_and_method_container() {
	mut vm := new()
	ensure_accessor_expect(mut vm, '(define g (make-generic (quote original)))
 (add-method! g (method ((x <number>)) (quote old)))
 (define a (ensure-accessor g (quote ignored)))
 (add-method! a (method ((x <integer>)) (quote new)))
 (list (class-name (class-of g)) (class-name (class-of a))
  (generic-function-name a) (g 1) (a 1)
  (eq? a (ensure-accessor a)) (is-a? (setter a) <generic>))',
		'(<generic> <accessor> original old new #t #t)')
}

fn test_ensure_accessor_preserves_custom_generic_fields_and_shares_method_objects() {
	mut vm := new()
	ensure_accessor_expect(mut vm, '(define-class <custom> (<generic>)
 (state #:init-value (quote preserved)))
 (define g (make <custom> #:name (quote original)))
 (add-method! g (method ((x <number>)) x))
 (define a (ensure-accessor g))
 (list (class-name (class-of g)) (slot-ref g (quote state))
  (slot-exists? a (quote state))
  (eq? (car (generic-function-methods g)) (car (generic-function-methods a)))
  (eq? (method-generic-function (car (generic-function-methods g))) a))',
		'(<custom> preserved #f #t #t)')
}

fn test_ensure_accessor_upgrades_generic_with_setter_and_keeps_setter_identity() {
	mut vm := new()
	ensure_accessor_expect(mut vm, '(define s (make-generic (quote setter)))
 (add-method! s (method ((x <number>)) (+ x 1)))
 (define g (make <generic-with-setter> #:name (quote original) #:setter s))
 (add-method! g (method ((x <number>)) (quote old)))
 (define a (ensure-accessor g))
 (add-method! a (method ((x <integer>)) (quote new)))
 (list (class-name (class-of g)) (class-name (class-of a))
  (eq? (setter a) s) ((setter a) 41) (g 1) (a 1))',
		'(<generic-with-setter> <accessor> #t 42 old new)')
}

fn test_ensure_generic_and_accessor_preserve_procedure_with_setter_contracts() {
	mut vm := new()
	ensure_accessor_expect(mut vm, '(define getter (lambda (x) (+ x 1)))
 (define setter-proc (lambda (x) (- x 1)))
 (define wrapped (make-procedure-with-setter getter setter-proc))
 (define g (ensure-generic wrapped (quote named)))
 (define a (ensure-accessor wrapped (quote named)))
 (list (class-name (class-of g)) (class-name (class-of a))
  (eq? (setter g) setter-proc) (is-a? (setter a) <generic>)
  (g 41) (a 41) ((setter a) 43) (wrapped 41))',
		'(<generic-with-setter> <accessor> #t #t 42 42 42 42)')
}

fn test_ensure_extended_accessor_replaces_parent_reverse_link_and_keeps_aliases() {
	mut vm := new()
	ensure_accessor_expect(mut vm, '(define-method (parent (x <number>)) (quote parent))
 (define g (make-extended-generic parent (quote original)))
 (define-method (g (x <number>)) (quote old))
 (define child (make-extended-generic g))
 (define a (ensure-accessor g))
 (add-method! a (method ((x <integer>)) (quote new)))
 (list (class-name (class-of g)) (class-name (class-of a))
  (if (memq g (slot-ref parent (quote extended-by))) #t #f)
  (if (memq a (slot-ref parent (quote extended-by))) #t #f)
  (g 1) (a 1) (parent 1)
  (if (memq child (slot-ref g (quote extended-by))) #t #f)
  (if (memq child (slot-ref a (quote extended-by))) #t #f))',
		'(<extended-generic> <extended-generic-with-setter> #f #t old new new #t #t)')
}

fn test_ensure_accessor_rejects_borrowed_method_retargeting_before_publication() {
	mut vm := new()
	vm.eval('(define g (make-generic (quote original)))
 (add-method! g (method ((x <number>)) x))') or { panic(err) }
	g := vm.lookup('g') or { panic(err) }
	ensure := vm.lookup('ensure-accessor') or { panic(err) }
	mut child := arena.new()
	child.push()
	if _ := vm.call(ensure, [g]) {
		panic('retargeted owner methods to a temporary accessor')
	}
	child.pop()
	child.free()
	ensure_accessor_expect(mut vm, '(list (class-name (class-of g)) (g 42)
 (eq? (method-generic-function (car (generic-function-methods g))) g))',
		'(<generic> 42 #t)')
}

fn test_ensure_accessor_isolation_is_shared_by_both_frontends() {
	mut vm := new()
	vm.eval('(define-method (g (x <number>)) x)') or { panic(err) }
	first := vm.eval_alt('a := ensure-accessor(g)
a(42)') or { panic(err) }
	vm.eval('(add-method! a (method ((x <integer>)) (+ x 1)))') or { panic(err) }
	old := vm.eval_alt('g(42)') or { panic(err) }
	upgraded := vm.eval_alt('a(42)') or { panic(err) }
	if first.whole() != 42 || old.whole() != 42 || upgraded.whole() != 43 {
		panic('Vile frontend shared the upgraded method container')
	}
}
