module scheme

fn accessor_text(mut vm VM, source string) string {
	value := vm.eval(source) or { panic('${source}: ${err.msg()}') }
	return write(value) or { panic(err) }
}

fn test_goops_accessors_keep_decoded_slot_and_setter_names() {
	mut vm := new()
	actual := accessor_text(mut vm, "(define-accessor |Read Weight|)
(define-class parcel ()
  (|Net Weight| #:init-value 3 #:accessor |Read Weight|))
(define item (make parcel))
(set! (|Read Weight| item) 11)
(list (|Read Weight| item) (slot-ref item '|Net Weight|)
  (eq? (generic-function-name (setter |Read Weight|)) '|setter:Read Weight|))")
	assert actual == '(11 11 #t)'
}

fn test_goops_define_class_getter_setter_accessor_and_generalized_assignment() {
	mut vm := new()
	actual := accessor_text(mut vm, '(import (vile goops) (vile setters))
 (define-class <point> ()
  (x #:init-value 1 #:getter get-x #:setter set-x #:accessor x))
 (define p (make <point>))
 (list (get-x p) (x p) (set-x p 4) (get-x p)
  (set! (x p) 9) (slot-ref p (quote x))
  (length (generic-function-methods get-x)))')
	if actual != '(1 1 4 4 #<unspecified> 9 1)' { panic(actual) }
	accessor := vm.lookup('x') or { panic(err) }
	if accessor.tag != .procedure || accessor.procedure_pointer().mode != .goops_accessor {
		panic('accessor is not a procedure with setter')
	}
}

fn test_goops_slot_accessors_reuse_generics_and_dispatch_subclasses() {
	mut vm := new()
	actual := accessor_text(mut vm, '(import (vile goops) (vile setters))
 (let ()
  (define-class <base> () (x #:init-value 2 #:getter get-x #:accessor x))
 (define-class <child> (<base>) (x #:init-value 3 #:getter get-x #:accessor x))
  (define base (make <base>))
  (define child (make <child>))
  (set! (x child) 7)
  (list (get-x base) (get-x child) (x base) (x child)
   (length (generic-function-methods get-x))
   (length (generic-function-methods (setter x)))))')
	if actual != '(2 7 2 7 2 2)' { panic(actual) }
}

fn test_goops_slot_accessors_upgrade_functions_and_replace_data_bindings() {
	mut vm := new()
	actual := accessor_text(mut vm, '(import (vile goops) (vile setters))
 (define get-x (lambda (obj) (quote old)))
 (define x 17)
 (define-class <item> () (value #:init-value 6
  #:getter get-x #:accessor x))
 (define item (make <item>))
 (list (get-x item) (get-x 10) (x item)
  (procedure? (setter x)))')
	if actual != '(6 old 6 #t)' { panic(actual) }
}

fn test_goops_make_class_accepts_preexisting_generic_slot_options() {
	mut vm := new()
	actual := accessor_text(mut vm, '(import (vile goops) (vile setters))
 (define get-x (make-generic (quote get-x)))
 (define set-x (make-generic (quote set-x)))
 (define x (make-procedure-with-setter get-x set-x))
 (define <direct> (make-class (list <object>)
  (list (list (quote value) #:init-value 5 #:getter get-x
   #:setter set-x #:accessor x)) #:name (quote <direct>)))
 (define d (make <direct>))
 (list (get-x d) (set-x d 6) (x d) (set! (x d) 8)
  (slot-ref d (quote value)))')
	if actual != '(5 6 6 #<unspecified> 8)' { panic(actual) }
}

fn test_goops_slot_accessor_bindings_export_from_r7_library() {
	mut vm := new()
	actual := accessor_text(mut vm, '(define-library (accessor demo)
  (export <box> box-value get-box-value)
  (import (scheme base) (vile goops) (vile setters))
  (begin (define-class <box> ()
    (value #:init-value 4 #:getter get-box-value #:accessor box-value))))
 (import (accessor demo))
 (define b (make <box>))
 (set! (box-value b) 10)
 (list (box-value b) (get-box-value b))')
	if actual != '(10 10)' { panic(actual) }
}

fn test_goops_slot_accessors_work_in_vile_syntax() {
	mut vm := new()
	value := vm.eval_alt('import((vile,goops))
 import((vile,setters))
 define-class(local_class, (), (value, #:init-value, 3,
   #:getter, get_value, #:setter, set_value, #:accessor, value))
 obj := make(local_class)
 set_value(obj, 11)
 value(obj)') or { panic(err) }
	if value.whole() != 11 { panic('Vile slot accessor returned wrong value') }
}

fn test_goops_slot_accessor_options_reject_invalid_generics() {
	mut vm := new()
	accessor_text(mut vm, '(import (vile goops))')
	for source in [
		'(make-class (list <object>) (quote ((x #:getter 1))))',
		'(make-class (list <object>) (quote ((x #:setter 42))))',
		'(make-class (list <object>) (quote ((x #:accessor 1))))',
		'(define-class <bad> () (x #:getter 1))',
		'(define-class <bad> () (x #:accessor 1))',
		'(define-class <bad> () (x #:allocation #:unknown-allocation))',
	] {
		if _ := vm.eval(source) { panic('accepted invalid slot accessor: ${source}') }
	}
}
