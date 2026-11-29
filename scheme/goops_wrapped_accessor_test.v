module scheme

import arena

fn wrapped_accessor_expect(mut vm VM, source string, expected string) {
	value := vm.eval(source) or { panic('${source}: ${err}') }
	actual := write(value) or { panic(err) }
	if actual != expected { panic('expected ${expected}, got ${actual}: ${source}') }
}

fn test_goops_direct_class_installs_methods_on_wrapped_generic_getters_and_setters() {
	mut vm := new()
	wrapped_accessor_expect(mut vm, '(define getter (make-generic (quote getter)))
 (define putter (make-generic (quote putter)))
 (define wrapped (make-procedure-with-setter getter putter))
 (define retained wrapped)
 (define c (make-class (quote ())
  (list (list (quote x) #:init-value 5 #:getter getter #:setter putter #:accessor wrapped))))
 (define object (make c))
 (define before (list (getter object) (wrapped object)))
 (putter object 6) (define middle (wrapped object))
 (set! (wrapped object) 8)
 (list before middle (slot-ref object (quote x)) (eq? retained wrapped)
  (generic? wrapped) (eq? (slot-definition-accessor (class-slot-definition c (quote x))) wrapped)
  (eq? (method-generic-function (car (generic-function-methods getter))) getter)
  (eq? (method-generic-function (car (generic-function-methods putter))) putter))',
		'((5 5) 6 8 #t #f #t #t #t)')
}

fn test_goops_wrapped_accessor_factories_keep_public_accessor_identity() {
	mut vm := new()
	wrapped_accessor_expect(mut vm, '(define public (make-accessor (quote public)))
 (define c (make-class (quote ()) (list (list (quote x) #:init-value 3 #:accessor public))))
 (list (public (make c))
  (eq? (method-generic-function (car (generic-function-methods public))) public)
  (eq? (method-generic-function (car (generic-function-methods (setter public)))) (setter public)))',
		'(3 #t #t)')
}

fn test_goops_wrapped_accessor_factories_run_on_the_current_evaluator() {
	mut vm := new()
	wrapped_accessor_expect(mut vm, '(define getter (make-generic)) (define putter (make-generic))
 (define wrapped (make-procedure-with-setter getter putter))
 (define meta (make-class (list <class>) (quote ())))
 (define saved #f) (define produced #f) (define calls 0)
 (define-method (compute-getter-method (c meta) slot)
  (set! calls (+ calls 1))
  (let ((m (next-method))) (set! produced m)
    (call/cc (lambda (k) (set! saved k) m))))
 (define c (make-class (quote ()) (list (list (quote x) #:init-value 42 #:accessor wrapped))
              #:metaclass meta))
 (list (wrapped (make c)) calls)', '(42 1)')
	wrapped_accessor_expect(mut vm, '(saved produced)', '(42 1)')
}

fn test_goops_invalid_wrapped_accessors_do_not_publish_half_a_method_pair() {
	mut vm := new()
	wrapped_accessor_expect(mut vm, '(define-class repeated ()
  (x #:init-value 5 #:getter repeated-getter #:getter repeated-getter))
 (list (repeated-getter (make repeated)) (length (generic-function-methods repeated-getter)))', '(5 1)')
	wrapped_accessor_expect(mut vm, '(define optional (make-class (quote ())
  (quote ((x #:init-value 9 #:getter #f #:setter #f)))))
 (slot-ref (make optional) (quote x))', '9')
	vm.eval('(define getter (make-generic))
 (define invalid (make-procedure-with-setter getter (lambda (o v) v)))') or { panic(err) }
	if _ := vm.eval('(make-class (quote ()) (list (list (quote x) #:accessor invalid)))') {
		panic('accepted a nongeneric wrapped setter')
	}
	wrapped_accessor_expect(mut vm, '(length (generic-function-methods getter))', '0')
	mut foreign_region := arena.new()
	foreign_region.push()
	foreign_putter := vm.eval('(make-generic)') or { panic(err) }
	foreign_region.pop()
	getter := vm.lookup('getter') or { panic(err) }
	wrapper_maker := vm.lookup('make-procedure-with-setter') or { panic(err) }
	wrapped_foreign := vm.call(wrapper_maker, [getter, foreign_putter]) or { panic(err) }
	make_class := vm.lookup('make-class') or { panic(err) }
	specs := list([list([text_value(.symbol, 'x'), keyword('accessor') or { panic(err) },
		wrapped_foreign])])
	if _ := vm.call(make_class, [nil_value(), specs]) {
		panic('published into a foreign wrapped setter')
	}
	wrapped_accessor_expect(mut vm, '(length (generic-function-methods getter))', '0')
	foreign_region.free()
	vm.eval('(define putter (make-generic))
 (define wrapped (make-procedure-with-setter getter putter))') or { panic(err) }
	mut temporary := arena.new()
	temporary.push()
	if _ := vm.eval('(make-class (quote ()) (list (list (quote x) #:accessor wrapped)))') {
		panic('published temporary accessor methods into persistent generics')
	}
	temporary.pop()
	temporary.free()
	wrapped_accessor_expect(mut vm, '(list (length (generic-function-methods getter))
  (length (generic-function-methods putter)))', '(0 0)')
	wrapped_accessor_expect(mut vm, '(define c (make-class (quote ())
  (list (list (quote x) #:init-value 42 #:accessor wrapped))))
 (wrapped (make c))', '42')
}

fn test_goops_direct_wrapped_accessor_works_in_vile_syntax() {
	mut vm := new()
	result := vm.eval_alt('getter := make-generic()
 putter := make-generic()
 wrapped := make-procedure-with-setter(getter, putter)
 local_class := make-class(list(), list(list(quote(value), #:init-value, 5, #:accessor, wrapped)))
 object := make(local_class)
 (setter(wrapped))(object, 9)
 wrapped(object)') or { panic(err) }
	if result.whole() != 9 { panic('wrong wrapped Vile accessor value') }
}
