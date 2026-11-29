module scheme

import arena

// These are explicit oracles so optimized builds execute the same operations.
fn convenience_expect(mut vm VM, source string, expected string) {
	value := vm.eval(source) or { panic('${source}: ${err}') }
	actual := write(value) or { panic(err) }
	if actual != expected { panic('expected ${expected}, got ${actual}: ${source}') }
}

fn test_goops_method_builds_fixed_rest_and_empty_methods_with_source_metadata() {
	mut vm := new()
	convenience_expect(mut vm, '(define fixed (method ((x <number>) y) (+ x y)))
 (define variadic (method ((x <number>) . rest) (cons x rest)))
 (define all (method args args))
 (list (is-a? fixed <method>) (method-generic-function fixed)
  (map class-name (method-specializers fixed))
  ((method-procedure fixed) 2 3) (method-formals fixed)
  ((method-procedure variadic) 1 2 3) (method-formals variadic)
  (eq? (cdr (method-specializers variadic)) <top>)
  ((method-procedure all) 4 5) (method-formals all)
  (is-a? (method ()) <method>) (is-a? (method* ()) <method>)
  (slot-ref fixed (quote body)) (method-source fixed))',
		'(#t #f (<number> <top>) 5 (x y) (1 2 3) (x . rest) #t (4 5) args #t #t ((+ x y)) #f)')
	convenience_expect(mut vm, '(list (slot-ref (method ()) (quote body))
 (slot-ref (method* ()) (quote body)))', '(((if #f #f)) ((if #f #f)))')
	convenience_expect(mut vm, '(define keyed (method* ((x <number>) #:optional (y 1) #:key (z 2)) (+ x y z)))
 (list (method-formals keyed) ((method-procedure keyed) 3 #:z 4))',
		'((x #:optional (y 1) #:key (z 2)) 8)')
}

fn test_goops_method_lexical_next_bindings_escape_and_resume() {
	mut vm := new()
	convenience_expect(mut vm, '(define g (make-generic (quote g)))
 (add-method! g (method ((x <number>) . rest) (cons x rest)))
 (add-method! g (method ((x <integer>) . rest)
   (set! x (+ x 1)) (set! rest (cons 9 rest))
   (lambda () (next-method))))
 (define first (g 2 3)) (define second (g 4 5))
 (list (first) (second))', '((3 9 3) (5 9 5))')
	convenience_expect(mut vm, '(define saved #f)
 (define h (make-generic))
 (add-method! h (method ((x <number>)) (* x 2)))
 (add-method! h (method ((x <integer>))
   (+ (call/cc (lambda (k) (set! saved k) 10)) (next-method))))
 (h 4)', '18')
	convenience_expect(mut vm, '(saved 20)', '28')
	convenience_expect(mut vm, '(saved 30)', '38')
}

fn test_goops_class_expression_evaluates_options_and_lexical_slot_initializers() {
	mut vm := new()
	convenience_expect(mut vm, '(let ((seed 40) (get (make-accessor)))
 (let ((c (class () bare
   (value #:accessor get #:init-form (begin (set! seed (+ seed 1)) seed))
   #:name (quote first) #:name (quote second) #:extension 8)))
  (let ((a (make c)) (b (make c)))
   (list (class-name c) (slot-bound? a (quote bare)) (get a) (get b) seed))))',
		'(first #f 41 42 42)')
	convenience_expect(mut vm, '(let ((make-class #f) (list #f) (make #f))
  (class-name (class () #:name (quote private-helpers))))', 'private-helpers')
	convenience_expect(mut vm, '(class-name (class ()))', '(unbound)')
}

fn test_goops_standard_define_class_preserves_standard_options_and_redefinition_protocol() {
	mut vm := new()
	convenience_expect(mut vm, '(standard-define-class local () bare
  (x #:init-value 1) #:metaclass <redefinable-class> #:name (quote custom))
 (define retained local) (define object (make local))
 (standard-define-class local () (added #:init-value 2) (x #:init-value 3)
   #:metaclass <redefinable-class>)
 (list (eq? retained local) (class-name local)
   (slot-ref object (quote x)) (slot-ref object (quote added)))', '(#t local 1 2)')
	convenience_expect(mut vm, '(standard-define-class forward ()
  (early #:init-value (procedure? later)) (late #:accessor later))
 (slot-ref (make forward) (quote early))', '#t')
	convenience_expect(mut vm, '(let ((offset 7))
  (standard-define-class inner () bare (x #:init-value offset #:accessor inner-x)
    #:name (quote named))
  (list (class-name inner) (inner-x (make inner)) (slot-bound? (make inner) (quote bare))))',
		'(named 7 #f)')
}

fn test_goops_define_accessor_names_resets_and_upgrades_procedures_and_generics() {
	mut vm := new()
	convenience_expect(mut vm, '(define-accessor ax)
 (define saved ax)
 (add-method! ax (method ((x <number>)) (+ x 1)))
 (list (class-name (class-of ax)) (generic-function-name ax)
   (generic-function-name (setter ax)) (ax 3))', '(<accessor> ax setter:ax 4)')
	convenience_expect(mut vm, '(define-accessor ax)
 (list (eq? saved ax) (length (generic-function-methods ax)) (saved 3))', '(#f 0 4)')
	convenience_expect(mut vm, '(define isolated (make-generic (quote isolated)))
 (define base-method (method ((x <number>)) 1))
 (add-method! isolated base-method)
 (define retained isolated) (define-accessor isolated)
 (add-method! isolated (method ((x <integer>)) 2))
 (list (class-name (class-of retained)) (class-name (class-of isolated))
   (retained 1) (isolated 1) (eq? (method-generic-function base-method) isolated))',
		'(<generic> <accessor> 1 2 #t)')
	convenience_expect(mut vm, '(define empty-extended (make-extended-generic (quote ()) (quote e)))
 (define-accessor empty-extended) (class-name (class-of empty-extended))', '<extended-generic-with-setter>')
	convenience_expect(mut vm, '(define applicable (make <applicable-struct> #:procedure (lambda (x) (+ x 5))))
 (define-accessor applicable) (applicable 3)', '8')
	convenience_expect(mut vm, '(define p (lambda (x) (+ x 2)))
 (define-accessor p)
 (define g (make-generic (quote g)))
 (add-method! g (method ((x <number>)) (+ x 3)))
 (define old-g g) (define-accessor g)
 (define constant 42) (define-accessor constant)
 (list (p 3) (class-name (class-of p)) (eq? old-g g) (g 4)
   (class-name (class-of constant)))', '(5 <accessor> #f 7 <accessor>)')
}

fn test_goops_define_accessor_preserves_procedure_and_generic_setters() {
	mut vm := new()
	convenience_expect(mut vm, '(define cell 4)
 (define p (make-procedure-with-setter (lambda () cell) (lambda (v) (set! cell v))))
 (define-accessor p) ((setter p) 9)
 (define g (make <generic-with-setter> #:setter (lambda (x v) (set! cell (+ x v)))))
 (add-method! g (method ((x <number>)) (+ cell x)))
 (define-accessor g) ((setter g) 2 3)
 (list (class-name (class-of p)) (p) (class-name (class-of g)) (g 4))',
		'(<accessor> 5 <accessor> 9)')
}

fn test_goops_convenience_forms_respect_lexical_shadowing_and_imports() {
	mut vm := new()
	convenience_expect(mut vm, '(let ((method +) (class +) (define-accessor +) (standard-define-class +))
 (list (method 20 22) (class 20 22) (define-accessor 20 22) (standard-define-class 20 22)))',
		'(42 42 42 42)')
	convenience_expect(mut vm, '(import (prefix (vile goops) g:))
 (g:define-accessor local-get)
 (define local (g:class () (x #:init-value 8 #:accessor local-get) #:name (quote local)))
 (g:standard-define-class named () (y #:init-value 9))
 (define m (g:method ((x g:<number>)) (+ x 1)))
 (list (local-get (g:make local)) (g:slot-ref (g:make named) (quote y))
  ((g:method-procedure m) 4))', '(8 9 5)')
	convenience_expect(mut vm, '(let ((offset 5))
  (define-accessor get)
  (define c (class () (x #:init-value offset #:accessor get)))
  (get (make c)))', '5')
}

fn test_goops_convenience_forms_are_hygienic_when_introduced_by_macros() {
	mut vm := new()
	convenience_expect(mut vm, '(define-syntax build
 (syntax-rules () ((_ value)
  (let ()
   (define-accessor private-get)
   (standard-define-class private-class () (slot #:init-value value #:accessor private-get))
   (define g (make-generic))
   (add-method! g (method ((object private-class)) (private-get object)))
   (g (make private-class))))))
 (let ((private-get #f) (private-class #f) (method #f) (standard-define-class #f)
       (define-accessor #f) (make-generic #f) (class #f))
  (build 42))', '42')
}

fn test_goops_class_constructor_continuations_resume_on_the_same_machine() {
	mut vm := new()
	convenience_expect(mut vm, '(define saved #f) (define calls 0)
 (define meta (make-class (list <class>) (quote ())))
 (define-method (initialize (c meta) args)
   (set! calls (+ calls 1))
   (next-method)
   (call/cc (lambda (k) (set! saved k) c)))
 (define c (class () (x #:init-value 42) #:metaclass meta #:name (quote resumed)))
 (list (class-name c) (slot-ref (make c) (quote x)) calls)', '(resumed 42 1)')
	convenience_expect(mut vm, '(saved c)', '(resumed 42 1)')
}

fn test_goops_convenience_vile_forms_share_the_same_runtime() {
	mut vm := new()
	result := vm.eval_alt('import((vile, goops))
 number_cls := class-of(1)
 define-accessor(value_of)
 anonymous := class((), (x, #:init-value, 7, #:accessor, value_of), #:name, quote(anonymous))
 standard-define-class(named, (), bare, (y, #:init-value, 9))
 method_value := method(((x, number_cls),), x + 1)
 keyed := |method*|(((x, number_cls), #:optional, (y, 2)), x + y)
 list(value_of(make(anonymous)), slot-ref(make(named), quote(y)),
   (method-procedure(method_value))(4), (method-procedure(keyed))(3))') or { panic(err) }
	if (write(result) or { panic(err) }) != '(7 9 5 5)' { panic('wrong Vile convenience result') }
}

fn test_goops_convenience_rejects_malformed_syntax_without_poisoning_the_vm() {
	mut vm := new()
	for source in ['(method)', '(method (x x) x)', '(method ((x <number> 3)) x)',
		'(method (x #:optional y) y)', '(method (x . x) x)', '(class)', '(class 3)', '(class () #:name)',
		'(class () #:name (quote c) x)', '(class () (x #:init-value))', '(define-accessor)',
		'(define-accessor 3)', '(define-accessor a b)', '(list (define-accessor a))',
		'(list (standard-define-class c ()))'] {
		if _ := vm.eval(source) { panic('accepted malformed convenience syntax: ${source}') }
	}
	convenience_expect(mut vm, '(slot-ref (make (class () (x #:init-value 42))) (quote x))', '42')
}

fn test_goops_define_accessor_rejects_publication_across_arenas() {
	mut vm := new()
	vm.eval('(define g (make-generic (quote g)))
 (add-method! g (method ((x <number>)) (+ x 1)))') or { panic(err) }
	original := vm.lookup('g') or { panic(err) }
	mut temporary := arena.new()
	temporary.push()
	if _ := vm.eval('(define-accessor g)') { panic('cross-arena accessor publication succeeded') }
	temporary.pop()
	temporary.free()
	if !eqv(original, vm.lookup('g') or { panic(err) }) {
		panic('failed publication changed the binding')
	}
	convenience_expect(mut vm, '(g 41)', '42')
}

fn test_goops_convenience_method_and_accessor_dispatch_keep_bounded_tail_space() {
	mut region := arena.new()
	region.push()
	mut vm := new_with_options(Options{ max_steps: 5000000 }) or { panic(err) }
	vm.eval('(define-accessor get-x)
 (define c (class () (x #:init-value 2 #:accessor get-x)))
 (define object (make c)) (define g (make-generic))
 (add-method! g (method ((n <number>) acc)
   (if (= n 0) acc (g (- n 1) (+ acc (get-x object))))))
 (g 50 0)') or { panic(err) }
	vm.options = Options{ ...vm.options, max_frames: 6 }
	g := vm.lookup('g') or { panic(err) }
	args := [integer(10000), integer(0)]
	before := region.used()
	result := vm.call(g, args) or { panic(err) }
	delta := region.used() - before
	if result.whole() != 20000 || delta > 65536 {
		panic('tail dispatch result/allocation: ${result.whole()}, ${delta}')
	}
	region.pop()
	region.free()
}
