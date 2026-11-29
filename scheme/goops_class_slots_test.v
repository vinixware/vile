module scheme

fn class_slot_text(mut vm VM, source string) string {
	value := vm.eval(source) or { panic('${source}: ${err.msg()}') }
	return write(value) or { panic(err) }
}

fn test_goops_class_slot_access_uses_shared_and_each_subclass_cells() {
	mut vm := new()
	actual := class_slot_text(mut vm, '(import (vile goops))
 (define-class <base> ()
  (shared #:allocation #:class #:init-value 2)
  (own #:allocation #:each-subclass #:init-value 3))
 (define-class <child> (<base>))
 (define base (make <base>))
 (define child (make <child>))
 (list (class-slot-ref <base> (quote shared))
  (class-slot-ref <child> (quote shared))
  (class-slot-ref <base> (quote own))
  (class-slot-ref <child> (quote own)))')
	if actual != '(2 2 3 3)' { panic(actual) }
	changed := class_slot_text(mut vm, '(list
  (class-slot-set! <child> (quote shared) 11)
  (class-slot-set! <child> (quote own) 8)
  (class-slot-ref <base> (quote shared))
  (class-slot-ref <base> (quote own))
  (class-slot-ref <child> (quote own))
  (slot-ref base (quote shared))
  (slot-ref child (quote own)))')
	if changed != '(#<unspecified> #<unspecified> 11 3 8 11 8)' { panic(changed) }
}

fn test_goops_class_slot_access_direct_make_class_and_vile_frontend() {
	mut vm := new()
	actual := class_slot_text(mut vm, '(import (vile goops))
 (define <direct> (make-class (list <object>)
  (list (list (quote value) #:allocation #:class #:init-value 6))
  #:name (quote <direct>)))
 (class-slot-ref <direct> (quote value))')
	if actual != '6' { panic(actual) }
	alt := vm.eval_alt('import((vile,goops))
 define-class(local_class, (), (value, #:allocation, #:class, #:init-value, 4))
 class-slot-set!(local_class, quote(value), 9)
 class-slot-ref(local_class, quote(value))') or { panic(err) }
	if alt.whole() != 9 { panic('Vile class slot access returned wrong value') }
}

fn test_goops_class_slot_access_rejects_invalid_and_unbound_slots() {
	mut vm := new()
	vm.eval('(import (vile goops))
 (define-class <slots> ()
  (shared #:allocation #:class)
  (instance #:init-value 1))') or { panic(err) }
	for source in [
		'(class-slot-ref <slots> (quote shared))',
		'(class-slot-ref <slots> (quote instance))',
		'(class-slot-set! <slots> (quote instance) 2)',
		'(class-slot-ref <slots> (quote missing))',
		'(class-slot-ref <slots> 1)',
		'(class-slot-ref 1 (quote shared))',
		'(class-slot-set! <slots> (quote shared))',
	] {
		if _ := vm.eval(source) { panic('accepted invalid class slot access: ${source}') }
	}
	actual := class_slot_text(mut vm, '(class-slot-set! <slots> (quote shared) 7)
 (class-slot-ref <slots> (quote shared))')
	if actual != '7' { panic(actual) }
}
