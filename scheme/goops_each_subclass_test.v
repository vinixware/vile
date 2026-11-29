module scheme

fn each_subclass_text(mut vm VM, source string) string {
	value := vm.eval(source) or { panic('${source}: ${err.msg()}') }
	return write(value) or { panic(err) }
}

fn test_goops_each_subclass_cells_are_independent_across_classes() {
	mut vm := new()
	actual := each_subclass_text(mut vm, '(import (vile goops))
 (define calls 0)
 (define-class <base> ()
  (x #:allocation #:each-subclass
     #:init-form (begin (set! calls (+ calls 1)) calls)))
 (define-class <child> (<base>))
 (define-class <sibling> (<base>))
 (define-class <grandchild> (<child>))
 (define base (make <base>))
 (define child (make <child>))
 (define sibling (make <sibling>))
 (define grandchild (make <grandchild>))
 (list calls (slot-ref base (quote x)) (slot-ref child (quote x))
  (slot-ref sibling (quote x)) (slot-ref grandchild (quote x)))')
	if actual != '(4 1 2 3 4)' { panic(actual) }
	changed := each_subclass_text(mut vm, '(slot-set! child (quote x) 99)
 (list (slot-ref base (quote x)) (slot-ref (make <child>) (quote x))
  (slot-ref sibling (quote x)) (slot-ref grandchild (quote x)) calls)')
	if changed != '(1 99 3 4 4)' { panic(changed) }
	base := vm.lookup('<base>') or { panic(err) }
	child_class := vm.lookup('<child>') or { panic(err) }
	if base.goops_class_pointer().instance_fields != 0
		|| child_class.goops_class_pointer().instance_fields != 0 {
		panic('each-subclass slot reserved instance fields')
	}
}

fn test_goops_each_subclass_init_keywords_and_both_frontends() {
	mut vm := new()
	actual := each_subclass_text(mut vm, '(import (vile goops))
 (define-class <root> () (x #:allocation #:each-subclass
  #:init-keyword #:x #:init-value 3))
 (define-class <branch> (<root>))
 (define root (make <root>))
 (define branch (make <branch> #:x 42))
 (list (slot-ref root (quote x)) (slot-ref branch (quote x))
  (slot-ref (make <branch>) (quote x)))')
	if actual != '(3 42 42)' { panic(actual) }
	vm.eval('(define branch_class <branch>)') or { panic(err) }
	alt := vm.eval_alt('slot-ref(make(branch_class), quote(x))') or { panic(err) }
	if alt.whole() != 42 { panic('Vile frontend lost subclass cell') }
	shared := each_subclass_text(mut vm, '(define-class <value-base> ()
  (x #:allocation #:each-subclass #:init-value (list 1)))
 (define-class <value-child> (<value-base>))
 (define value-base (make <value-base>))
 (define value-child (make <value-child>))
 (define same-initial-value
  (eq? (slot-ref value-base (quote x)) (slot-ref value-child (quote x))))
 (slot-set! value-child (quote x) (list 2))
 (list same-initial-value (slot-ref value-base (quote x))
  (slot-ref value-child (quote x)))')
	if shared != '(#t (1) (2))' { panic(shared) }
}

fn test_goops_each_subclass_direct_make_class_and_initializer_failures() {
	mut vm := new()
	actual := each_subclass_text(mut vm, '(import (vile goops))
 (define calls 0)
 (define <direct> (make-class (list <object>)
  (list (list (quote x) #:allocation #:each-subclass #:init-thunk
   (lambda () (set! calls (+ calls 1)) calls))) #:name (quote <direct>)))
 (define <derived> (make-class (list <direct>) (quote ()) #:name (quote <derived>)))
 (list calls (slot-ref (make <direct>) (quote x))
  (slot-ref (make <derived>) (quote x)))')
	if actual != '(2 1 2)' { panic(actual) }
	// Guile 3.0.11 keeps the first occurrence of a slot option. Duplicate
	// allocation keywords are valid; their order determines the allocation.
	for source, expected in {
		'(slot-definition-allocation (class-slot-definition
  (make-class (list <object>)
   (quote ((x #:allocation #:each-subclass #:allocation #:class)))) (quote x)))': '#:each-subclass'
		'(slot-definition-allocation (class-slot-definition
  (make-class (list <object>)
   (quote ((x #:allocation #:class #:allocation #:each-subclass)))) (quote x)))': '#:class'
		'(slot-ref (make (make-class (list <object>)
  (quote ((x #:init-value 1 #:init-value 2))))) (quote x))':                                                           '1'
	} {
		value := each_subclass_text(mut vm, source)
		if value != expected { panic('expected ${expected}, got ${value}') }
	}
	// Keep Vile's single-value initializer contract as a separate rejection;
	// Guile accepts that case, unlike an unknown allocation keyword.
	for source in [
		'(make-class (list <object>)
  (quote ((x #:allocation #:unknown))))',
		'(make-class (list <object>)
  (list (list (quote x) #:allocation #:each-subclass #:init-thunk
   (lambda () (values 1 2)))))',
	] {
		if _ := vm.eval(source) { panic('accepted invalid class: ${source}') }
	}
}
