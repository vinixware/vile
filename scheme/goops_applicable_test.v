module scheme

fn applicable_text(mut vm VM, source string) string {
	value := vm.eval(source) or { panic('${source}: ${err.msg()}') }
	return write(value) or { panic(err) }
}

fn expect_applicable(mut vm VM, source string, expected string) {
	actual := applicable_text(mut vm, source)
	if actual != expected { panic('${source}: expected ${expected}, got ${actual}') }
}

fn test_goops_applicable_instances_call_and_pass_as_callbacks() {
	mut vm := new()
	expect_applicable(mut vm, '(import (vile goops))
 (define-class <adder> (<applicable-struct>) (delta #:init-value 1))
 (define add (make <adder> #:procedure (lambda (x) (+ x 1))))
 (list (procedure? add) (is-a? add <applicable>)
  (slot-exists? add (quote procedure)) (add 41)
  (apply add (list 8)) (map add (list 1 2)))', '(#t #t #t 42 9 (2 3))')
	expect_applicable(mut vm, '(define-generic g)
 (add-method! g (make <method> #:specializers (list <number>) #:procedure add))
 (g 41)', '42')
	alt := vm.eval_alt('add(41)') or { panic(err) }
	if alt.whole() != 42 { panic('Vile applicable call returned ${alt.whole()}') }
	mapped := vm.eval_alt('map(add,list(1,2))') or { panic(err) }
	if mapped.list_length() or { panic(err) } != 2 { panic('Vile callback lost map items') }
}

fn test_goops_applicable_bare_vile_expression_and_host_call() {
	mut vm := new()
	object := vm.eval('(import (vile goops))
 (define callable (make <applicable-struct> #:procedure (lambda () 42)))
 callable') or { panic(err) }
	if !object.is_callable() { panic('applicable instance is not a procedure') }
	bare := vm.eval_alt('callable') or { panic(err) }
	if bare.whole() != 42 { panic('bare applicable expression did not call') }
	reference := vm.eval('callable') or { panic(err) }
	if reference.kind() != .goops_instance { panic('Scheme reference called the instance') }
	host_result := vm.call(object, []Value{}) or { panic(err) }
	if host_result.whole() != 42 { panic('host call returned wrong value') }
	mut other := new()
	if _ := other.call(object, []Value{}) {
		panic('called an applicable instance owned by another VM')
	}
}

fn test_goops_applicable_tail_calls_and_continuations() {
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 4 }) or { panic(err) }
	expect_applicable(mut vm, '(import (vile goops))
 (define recur (make <applicable-struct>))
 (slot-set! recur (quote procedure)
  (lambda (n acc) (if (= n 0) acc (recur (- n 1) (+ acc 1)))))
 (recur 50000 0)', '50000')
	expect_applicable(mut vm, '(call/cc (lambda (k)
 (define escape (make <applicable-struct> #:procedure k))
 (escape 42) 0))', '42')
}

fn test_goops_applicable_slot_binding_and_cycles() {
	mut vm := new()
	expect_applicable(mut vm, '(import (vile goops))
 (define-class <shared-call> (<applicable-struct>)
  (procedure #:allocation #:class #:init-value (lambda (x) (+ x 2))))
 (define shared (make <shared-call>))
 (list (procedure? (make <applicable-struct>)) (shared 40))', '(#t 42)')
	for source in ['(define empty (make <applicable-struct>)) (empty)',
		'(define bad (make <applicable-struct> #:procedure 3)) (bad)',
		'(define self (make <applicable-struct>))
  (slot-set! self (quote procedure) self) (self)',
		'(define left (make <applicable-struct>))
  (define right (make <applicable-struct>))
  (slot-set! left (quote procedure) right)
  (slot-set! right (quote procedure) left) (left)'] {
		if _ := vm.eval(source) { panic('accepted invalid applicable call: ${source}') }
	}
	expect_applicable(mut vm, '(slot-set! bad (quote procedure) (lambda (x) x))
 (bad 42)', '42')
}

fn test_goops_applicable_objects_work_in_dynamic_and_port_callbacks() {
	mut vm := new()
	expect_applicable(mut vm, '(import (vile goops))
 (define events (quote ()))
 (define (note event) (set! events (cons event events)))
 (define before (make <applicable-struct> #:procedure (lambda () (note (quote before)))))
 (define after (make <applicable-struct> #:procedure (lambda () (note (quote after)))))
 (define result (dynamic-wind before (lambda () 42) after))
 (list result events)', '(42 (after before))')
	expect_applicable(mut vm, '(define writer (make <applicable-struct>
  #:procedure (lambda (buffer start count) (note (quote write)) count)))
 (define closer (make <applicable-struct>
  #:procedure (lambda () (note (quote close)))))
 (define output (make-custom-binary-output-port "applicable" writer #f #f closer))
 (write-u8 65 output) (close-output-port output) events', '(close write after before)')
}

fn test_goops_applicable_setters_parameters_and_port_positions() {
	mut vm := new()
	expect_applicable(mut vm, '(import (vile goops))
 (define cell 0)
 (define get (make <applicable-struct> #:procedure (lambda () cell)))
 (define put (make <applicable-struct> #:procedure (lambda (value) (set! cell value))))
 (define accessor (make-procedure-with-setter get put))
 (set! (accessor) 42)
 (list (accessor) (procedure? (setter accessor)))', '(42 #t)')
	expect_applicable(mut vm, '(define converter
  (make <applicable-struct> #:procedure (lambda (x) (+ x 1))))
 (define parameter (make-parameter 1 converter))
 (list (parameter) (parameterize ((parameter 3)) (parameter)) (parameter))', '(2 4 2)')
	expect_applicable(mut vm, '(define get-position
  (make <applicable-struct> #:procedure (lambda () 7)))
 (define set-position
  (make <applicable-struct> #:procedure (lambda (position) position)))
 (define positioned (make-custom-binary-output-port "applicable-position"
  (lambda (buffer start count) count) get-position set-position #f))
 (list (port-has-port-position? positioned)
  (port-has-set-port-position!? positioned) (port-position positioned))', '(#t #t 7)')
	expect_applicable(mut vm, '(define hash-callback
  (make <applicable-struct> #:procedure (lambda (key) 1)))
 (define equal-callback
  (make <applicable-struct> #:procedure (lambda (left right) (equal? left right))))
 (define table (make-hashtable hash-callback equal-callback))
 (hashtable-set! table (quote key) 42)
 (hashtable-ref table (quote key) #f)', '42')
	expect_applicable(mut vm, '(define collect
  (make <applicable-struct> #:procedure (lambda (port) (put-u8 port 65))))
 (call-with-bytevector-output-port collect)', '#u8(65)')
}
