module scheme

fn method_protocol_text(mut vm VM, source string) string {
	return write(vm.eval(source) or { panic('${source}: ${err.msg()}') }) or { panic(err) }
}

fn test_goops_plain_method_procedure_has_its_declared_arguments() {
	mut vm := new()
	assert method_protocol_text(mut vm, '(define m (method* ((x <number>) #:key (y 1)) (+ x y)))
 (list ((method-procedure m) 3 #:y 4) (slot-ref m (quote make-procedure)))') == '(7 #f)'
}

fn test_goops_lexical_next_method_exposes_a_real_procedure_factory() {
	mut vm := new()
	assert method_protocol_text(mut vm, '(define m (method* ((x <number>)) (+ 1 (next-method))))
 (define factory (slot-ref m (quote make-procedure)))
 (list (method-procedure m) (procedure? factory)
       ((factory (lambda (x) (* x 2))) 3))') == '(#f #t 7)'
	assert method_protocol_text(mut vm, '(define replacement
   (method* ((x <number>)) (next-method (+ x 2))))
 (((slot-ref replacement (quote make-procedure)) (lambda (x) (* x 3))) 4)') == '18'
	assert method_protocol_text(mut vm, '(define guarded
   (method* ((x <number>)) (if x 42 (next-method))))
 (((slot-ref guarded (quote make-procedure)) #f) 1)') == '42'
}

fn test_goops_bound_method_factories_keep_each_calls_escaped_next_arguments() {
	mut vm := new()
	assert method_protocol_text(mut vm, '(define m (method* ((x <number>))
   (lambda () (next-method))))
 (define bound ((slot-ref m (quote make-procedure)) (lambda (x) x)))
 (define first (bound 10))
 (define second (bound 20))
 (list (first) (second))') == '(10 20)'
}

fn test_goops_next_method_forwards_current_bindings_defaults_and_original_keywords() {
	mut vm := new()
	assert method_protocol_text(mut vm, '(define m
   (method* ((x <number>) #:optional (z 3) #:key (y 2))
     (set! x (+ x 1)) (set! z (+ z 2)) (set! y 99) (next-method)))
 (define bound ((slot-ref m (quote make-procedure)) (lambda args args)))
 (list (bound 4) (bound 4 8 #:y 9))') == '((5 5) (5 10 #:y 9))'
	assert method_protocol_text(mut vm, '(import (vile goops))
 (define-method (rest-probe (x <number>) . rest)
   (set! rest (quote (8 9))) (next-method))
 (define rest-method (car (generic-function-methods rest-probe)))
 (((slot-ref rest-method (quote make-procedure)) (lambda args args)) 4 1 2)') == '(4 8 9)'
	assert method_protocol_text(mut vm, '(define-method* (g (x <number>) #:optional (z 100)) z)
 (define-method* (g (x <integer>) #:optional (z 3)) (next-method))
 (list (g 4) (g 4 8))') == '(3 8)'
}

fn test_goops_custom_method_factories_dispatch_on_the_current_machine() {
	mut vm := new()
	assert method_protocol_text(mut vm, '(define-method (g (x <number>)) (list (quote base) x))
 (add-method! g (make <method> #:specializers (list <integer>)
   #:make-procedure (lambda (next) (lambda (x) (cons (quote custom) (next x))))))
 (list (g 42) (apply-generic g (list 42)))') == '((custom base 42) (custom base 42))'
}

fn test_goops_custom_method_factory_continuations_can_resume_repeatedly() {
	mut vm := new()
	assert method_protocol_text(mut vm, '(define saved #f)
 (define-method (g (x <number>)) (* x 2))
 (add-method! g (make <method> #:specializers (list <integer>)
   #:make-procedure
     (lambda (next)
       (let ((offset (call/cc (lambda (k) (set! saved k) 10))))
         (lambda (x) (+ offset (next x)))))))
 (g 4)') == '18'
	assert method_protocol_text(mut vm, '(saved 20)') == '28'
	assert method_protocol_text(mut vm, '(saved 30)') == '38'
}

fn test_goops_method_factories_validate_their_result_and_preserve_vm_reuse() {
	mut vm := new()
	vm.eval('(define g (make-generic))
 (add-method! g (make <method> #:specializers (list <number>)
   #:make-procedure (lambda (next) 42)))') or { panic(err) }
	if _ := vm.eval('(g 1)') { panic('called a non-procedure returned by a method factory') }
	assert method_protocol_text(mut vm, '(+ 1 2)') == '3'
}

fn test_goops_method_factories_obey_caller_limits_and_reject_foreign_next() {
	mut vm := new()
	vm.eval('(define g (make-generic))
 (add-method! g (make <method> #:specializers (list <number>)
   #:make-procedure (lambda (next) (let loop () (loop)))))') or { panic(err) }
	options := vm.options
	vm.options = Options{ ...options, max_steps: 100 }
	if _ := vm.eval('(g 1)') {
		panic('method factory bypassed the caller step limit')
	} else {
		assert err is EvalError
		assert err.msg().contains('evaluation step limit exceeded')
	}
	assert vm.active.len == 0
	assert method_protocol_text(mut vm, '(+ 1 2)') == '3'
	vm.options = options
	method := vm.eval('(method* ((x <number>)) (next-method))') or { panic(err) }
	factory := method.goops_method_pointer().make_procedure
	mut foreign := new()
	next := foreign.eval('(lambda (x) x)') or { panic(err) }
	if _ := vm.call(factory, [next]) {
		panic('bound a foreign VM procedure as next-method')
	} else {
		assert err is EvalError
		assert err.msg().contains('another VM')
	}
	assert vm.active.len == 0
}

fn test_goops_method_dispatch_respects_factory_removal_and_real_next_arity() {
	mut vm := new()
	vm.eval('(define g (make-generic))
 (define m (method* ((x <number>)) (next-method)))
 (add-method! g m)
 (slot-set! m (quote make-procedure) #f)') or { panic(err) }
	if _ := vm.eval('(g 1)') {
		panic('dispatched a method with neither public procedure nor factory')
	}
	assert method_protocol_text(mut vm, '(slot-set! m (quote procedure) (lambda (x) 99)) (g 1)') == '99'
	vm.eval('(define-method (h (x <number>)) x)
 (add-method! h (make <method> #:specializers (list <integer>)
   #:make-procedure (lambda (next) (lambda (x) (next)))))') or { panic(err) }
	for source in ['(h 4)', '(apply-generic h (list 4))'] {
		if _ := vm.eval(source) {
			panic('a raw factory next callable reused implicit arguments')
		} else {
			assert err is EvalError
		}
	}
	assert vm.active.len == 0
	assert method_protocol_text(mut vm, '(+ 1 2)') == '3'
}

fn test_goops_native_accessor_and_fallback_methods_have_direct_public_procedures() {
	mut vm := new()
	assert method_protocol_text(mut vm, '(define-class <box> () (value #:init-value 7))
 (define object (make <box>))
 (define definition (car (class-slots <box>)))
 (define getter (compute-getter-method <box> definition))
 (define setter (compute-setter-method <box> definition))
 (define before ((method-procedure getter) object))
 ((method-procedure setter) object 42)
 (define fallback (ensure-generic (lambda (x) (+ x 1))))
 (list before ((method-procedure getter) object)
       (slot-ref getter (quote make-procedure)) (apply-generic fallback (list 4)))') == '(7 42 #f 5)'
}

fn test_goops_failed_bound_method_entry_does_not_poison_managed_port_cleanup() {
	mut vm := new()
	vm.eval('(define m (method* ((x <number>)) (next-method)))
 (define bound ((slot-ref m (quote make-procedure)) (lambda (x) x)))
 (define closed 0)
	(define prefix #t)
 (define raw (make-custom-binary-output-port "method-cleanup"
   (lambda (bytes start count)
     (if prefix (begin (set! prefix #f) 1) (bound))) #f #f
   (lambda () (set! closed (+ closed 1)))))
 (define port (transcoded-port raw (make-transcoder (utf-8-codec) (eol-style none))))') or { panic(err) }
	// A partial encoded write leaves bytes to flush. Closing must still invoke
	// its managed closer when that retry fails while entering a bound method.
	for source in ['(put-string port "λ")', '(close-output-port port)'] {
		if _ := vm.eval(source) {
			panic('bound method accepted a missing required argument')
		} else {
			assert err is EvalError
			assert err.msg().contains('argument')
		}
	}
	assert method_protocol_text(mut vm, 'closed') == '1'
	assert vm.active.len == 0
}
