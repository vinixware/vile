module scheme

fn protocol_text(mut vm VM, source string) string {
	value := vm.eval(source) or { panic('${source}: ${err.msg()}') }
	return write(value) or { panic(err) }
}

fn test_goops_protocol_bootstrap_and_native_field_accessors() {
	mut vm := new()
	assert protocol_text(mut vm, '(list
 (generic? initialize) (generic? make-instance) (generic? apply-generic)
 (generic? class-name) (generic? slot-definition-name)
 (class-name <class>) (class-name (class-of <class>))
 (is-a? <scm-slot> <class>)
 (if (memq <protected-slot> (class-precedence-list <scm-slot>)) #t #f))') ==
		'(#t #t #t #t #t <class> <class> #t #t)'
}

fn test_goops_get_keyword_optional_default_and_validation() {
	mut vm := new()
	assert protocol_text(mut vm, '(list
 (get-keyword #:x (list #:x 1 #:x 2))
 (get-keyword #:missing (list #:x 1))
 (get-keyword #:missing (list #:x 1) 42))') == '(1 #f 42)'
	for source in ['(get-keyword (quote x) (list #:x 1))', '(get-keyword #:x (list #:x))',
		'(get-keyword #:x (list #:x 1) 2 3)', '(get-keyword #:x (cons #:x 1))'] {
		if _ := vm.eval(source) { panic('accepted invalid keyword lookup: ${source}') }
	}
}

fn test_goops_protocols_are_exported_to_r7_libraries() {
	mut vm := new()
	assert protocol_text(mut vm, '(define-library (mop public)
 (export observe)
 (import (scheme base) (vile goops))
 (begin
   (define (observe)
     (list (generic? allocate-instance) (generic? class-name)
           (generic? compute-direct-slot-definition)
           (generic? apply-methods)
           (eq? (ensure-metaclass-with-supers (list <class>)) <class>)
           (get-keyword #:absent (list))
           (class-name <accessor-method>)))))
 (import (mop public))
 (observe)') == '(#t #t #t #t #t #f <accessor-method>)'
}

fn test_goops_metaclass_selection_removes_redundant_parents_and_reuses_cache() {
	mut vm := new()
	assert protocol_text(mut vm, '(define-class <left-meta> (<class>))
 (define-class <right-meta> (<class>))
 (define selected (ensure-metaclass-with-supers
                   (list <left-meta> <class> <left-meta> <right-meta>)))
 (list (eq? (ensure-metaclass-with-supers (list <class>)) <class>)
       (eq? (ensure-metaclass-with-supers (list <left-meta> <class>)) <left-meta>)
       (eq? selected (ensure-metaclass-with-supers (list <left-meta> <right-meta>)))
       (is-a? selected <class>)
       (equal? (class-direct-supers selected) (list <left-meta> <right-meta>)))') ==
		'(#t #t #t #t #t)'
}

fn test_goops_class_construction_uses_custom_initialization_protocol() {
	mut vm := new()
	assert protocol_text(mut vm, '(define-class <counted-class> (<class>))
 (define calls 0)
 (define-method (initialize (class <counted-class>) args)
   (set! calls (+ calls 1))
   (next-method))
 (define <thing> (make-class (list <object>) (list (quote x))
                            #:metaclass <counted-class> #:name (quote <thing>)))
 (define object (make <thing> #:unknown 12))
 (slot-set! object (quote x) 42)
 (list calls (class-name <thing>) (slot-ref object (quote x))
       (eq? (class-of <thing>) <counted-class>))') == '(1 <thing> 42 #t)'
}
