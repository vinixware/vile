module scheme

fn test_goops_effective_method_factories() {
	mut vm := new()
	value := vm.eval("(define events '())
(define (factory tag fn)
  (lambda (next)
    (set! events (cons tag events))
    (lambda (v) (fn v next))))
(define g (make-generic))
(define root-method
  (make <method> #:specializers (list <number>)
    #:make-procedure (factory 'base (lambda (v next) (+ v 1)))))
(define child-method
  (make <method> #:specializers (list <integer>)
    #:make-procedure (factory 'child (lambda (v next) (* 2 (next v))))))
(add-method! g root-method)
(add-method! g child-method)
(define effective
  (compute-effective-method g (list child-method root-method) (vector <integer>)))
(list events (effective 3) (effective 8) events)") or { panic(err) }
	actual := write(value) or { panic(err) }
	if actual != '((child base) 8 18 (child base))' {
		panic('unexpected effective method result: ${actual}')
	}
}

fn test_goops_effective_method_lexical() {
	mut vm := new()
	value := vm.eval('(define g (make-generic))
(define base (method ((x <number>)) (list x)))
(define child (method ((x <integer>))
  (set! x (+ x 5)) (lambda () (next-method))))
(define effective (compute-effective-method g (list child base) (vector <integer>)))
(define first (effective 1)) (define second (effective 10))
(list (first) (second) (first))') or { panic(err) }
	actual := write(value) or { panic(err) }
	if actual != '((6) (15) (6))' { panic('unexpected effective method result: ${actual}') }
}

fn test_goops_effective_method_override() {
	mut vm := new()
	value := vm.eval('(define-class <custom> (<generic>))
(define-method (compute-specialized-effective-method (g <custom>) (m <method>) types next)
  (let ((ordinary (next-method)) (class (vector-ref types 0)))
    (lambda (x) (list (eq? class <integer>) (ordinary x)))))
(define g (make <custom>))
(define m (method ((x <integer>)) x))
(define effective (compute-effective-method g (list m) (vector <integer>)))
(effective 7)') or { panic(err) }
	actual := write(value) or { panic(err) }
	if actual != '(#t 7)' { panic('unexpected effective method result: ${actual}') }
}

fn test_goops_effective_method_accessors() {
	mut vm := new()
	value := vm.eval('(define-class <box> () (x #:accessor box-x #:init-value 1))
(define-class <other-box> (<box>) y)
(define box (make <other-box>))
(define set-box-x (setter box-x))
(define read-box
  (compute-effective-method box-x (compute-applicable-methods box-x (list box))
    (vector <other-box>)))
(define change-box
  (compute-effective-method set-box-x (compute-applicable-methods set-box-x (list box 9))
    (vector <other-box> <integer>)))
(define initial (read-box box))
(change-box box 9)
(list initial (read-box box) (box-x box))') or { panic(err) }
	actual := write(value) or { panic(err) }
	if actual != '(1 9 9)' { panic('unexpected effective method result: ${actual}') }
}

fn test_goops_effective_method_no_next() {
	mut vm := new()
	value := vm.eval('(define-class <tracked> (<generic>))
(define g (make <tracked>))
(define-method (no-next-method (generic <tracked>) args) (list (eq? generic g) args))
(define m (method ((x <number>)) (next-method (+ x 1))))
(define effective (compute-effective-method g (list m) (vector <integer>)))
(list (effective 3) (effective 20))') or { panic(err) }
	actual := write(value) or { panic(err) }
	if actual != '((#t (4)) (#t (21)))' { panic('unexpected effective method result: ${actual}') }
}

fn test_normal_generic_calls_build_and_cache_the_complete_effective_procedure() {
	mut vm := new()
	value := vm.eval("(define events '())
(define g (make-generic))
(define root (make <method> #:specializers (list <number>)
 #:make-procedure (lambda (next) (set! events (cons 'base events)) (lambda (x) x))))
(add-method! g root)
(add-method! g (method ((x <integer>)) (+ x 1)))
(define first (g 2)) (define second (g 4))
(list first second events)") or { panic(err) }
	text := write(value) or { panic(err) }
	if text != '(3 5 (base))' { panic(text) }
}

fn test_custom_effective_procedure_is_used_through_both_frontends_and_invalidated() {
	mut vm := new()
	value := vm.eval('(define-class <tracked> (<generic>))
 (define g (make <tracked>)) (define builds 0)
 (add-method! g (method ((x <integer>)) (+ x 2)))
 (define-method (compute-effective-method (gf <tracked>) methods types)
   (set! builds (+ 1 builds))
   (let ((next (next-method)))
    (vector-set! types 0 #f)
    (lambda (x) (* 3 (next x)))))
 (list (g 4) (g 5) builds)') or { panic(err) }
	text := write(value) or { panic(err) }
	if text != '(18 21 1)' { panic(text) }
	next := vm.eval_alt('g(10)') or { panic(err) }
	if next.whole() != 36 { panic('Vile call missed effective method') }
	result := vm.eval('(define-method (compute-effective-method (gf <tracked>) methods types)
  (set! builds (+ builds 10)) (lambda (x) x))
 (list (g 9) (g 10) builds)') or { panic(err) }
	actual := write(result) or { panic(err) }
	if actual != '(9 10 11)' { panic(actual) }
}

fn test_effective_method_cache_masks_unspecialized_rest_types() {
	mut vm := new()
	result := vm.eval('(define-class <tracked> (<generic>))
 (define g (make <tracked>)) (define tags #f) (define builds 0)
 (add-method! g (method ((x <integer>) . rest) rest))
 (define-method (compute-effective-method (gf <tracked>) methods types)
   (set! builds (+ builds 1))
   (set! tags (map (lambda (c) (and c (class-name c))) (vector->list types)))
   (next-method))
 (list (g 1 2 #f) (g 5 "tail" 4) builds tags)') or { panic(err) }
	actual := write(result) or { panic(err) }
	if actual != '((2 #f) ("tail" 4) 1 (<integer> #f #f))' { panic(actual) }
}

fn test_cached_accessors_observe_low_getter_setter_replacement_and_keep_old_procedures() {
	mut vm := new()
	value := vm.eval("(define-class <parent> () (x #:accessor get-x #:init-value 3))
 (define-class <child> (<parent>))
 (define inst (make <child>)) (define d (class-slot-definition <child> 'x))
 (define old (compute-effective-method get-x (compute-applicable-methods get-x (list inst))
   (vector <child>)))
 (define a (get-x inst))
 (set! (get-x inst) 8)
 (slot-set! d 'slot-ref (lambda (obj) (+ (old obj) 100)))
 (slot-set! d 'slot-set! (lambda (obj x) (slot-set! obj 'x (+ x 1))))
 (define b (get-x inst))
 (set! (get-x inst) 41)
 (list a b (get-x inst) (old inst))") or { panic(err) }
	actual := write(value) or { panic(err) }
	if actual != '(3 108 142 42)' { panic(actual) }
}
