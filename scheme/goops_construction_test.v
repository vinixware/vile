module scheme

import arena

fn construction_text(mut vm VM, source string) string {
	result := vm.eval(source) or { panic('${source}: ${err.msg()}') }
	return write(result) or { panic(err) }
}

fn construction_expect(actual string, expected string) {
	if actual != expected { panic('expected ${expected}, got ${actual}') }
}

fn test_goops_raw_slot_constructor_defaults_and_options() {
	mut vm := new()
	actual := construction_text(mut vm, '(import (vile goops))
 (define s (make <slot>))
 (define named (make <slot> #:name (quote x) #:init-value 42))
 (list (class-name (class-of s)) (instance? s)
  (slot-definition-name s) (slot-definition-allocation s)
  (slot-definition-init-value s) (slot-definition-init-form s)
  (slot-definition-init-thunk s) (slot-definition-init-keyword s)
  (slot-definition-getter s) (slot-definition-setter s) (slot-definition-accessor s)
  (slot-definition-options s) (slot-definition-init-thunk named)
  (slot-definition-options named))')
	construction_expect(actual, '(<slot> #t (unbound) #:instance (unbound) (unbound) #f #f #f #f #f () #f (#:name x #:init-value 42))')
}

fn test_goops_raw_slot_options_first_keyword_and_extension_metadata() {
	mut vm := new()
	actual := construction_text(mut vm, '(define data (list 1))
 (define s (make <slot> #:name 123 #:custom data #:init-value 1 #:init-value 2
  #:getter 7 #:setter #f #:accessor (if #f 1)))
 (set-car! data 42)
 (list (slot-definition-name s) (slot-definition-init-value s)
  (slot-definition-getter s) (slot-definition-setter s) (slot-definition-accessor s)
  (slot-definition-options s))')
	construction_expect(actual, '(123 1 7 #f #<unspecified> (#:name 123 #:custom (42) #:init-value 1 #:init-value 2 #:getter 7 #:setter #f #:accessor #<unspecified>))')
}

fn test_goops_raw_class_constructor_defaults_and_explicit_layout() {
	mut vm := new()
	actual := construction_text(mut vm, '(define c (make <class>))
 (define explicit (make <class> #:name (quote <box>) #:dsupers (list <object>)
  #:slots (quote (x (y #:init-value 42)))))
 (define o (make explicit))
 (list (class-name c) (map class-name (class-direct-supers c))
  (map class-name (class-precedence-list c)) (class-slots c)
  (class-name (class-of c)) (instance? c)
  (class-name explicit) (map slot-definition-name (class-slots explicit))
  (slot-bound? o (quote x)) (slot-ref o (quote y)))')
	construction_expect(actual, '(??? () (???) () <class> #t <box> (x y) #f 42)')
}

fn test_goops_prebuilt_direct_slot_identity_effective_copy_and_inheritance() {
	mut vm := new()
	actual := construction_text(mut vm, '(define s (make <slot> #:name (quote x) #:init-thunk (lambda () 42)))
 (define c (make-class (list <object>) (list s)))
 (define child (make-class (list c) (quote ())))
 (define direct (car (class-direct-slots c)))
 (define effective (car (class-slots c)))
 (list (eq? s direct) (eq? direct effective)
  (eq? effective (car (class-slots child)))
  (eq? (slot-definition-options direct) (slot-definition-options effective))
  (slot-ref (make c) (quote x)) (slot-ref (make child) (quote x)))')
	construction_expect(actual, '(#t #f #f #f 42 42)')
}

fn test_goops_prebuilt_init_value_without_thunk_leaves_instance_slot_unbound() {
	mut vm := new()
	actual := construction_text(mut vm, '(define s (make <slot> #:name (quote x) #:init-value 42 #:init-keyword #:x))
 (define c (make <class> #:dsupers (list <object>) #:slots (list s)))
 (define inherited (make-class (list c) (quote ())))
 (list (slot-definition-init-value s)
  (slot-definition-init-value (car (class-slots c)))
  (slot-definition-init-thunk (car (class-slots c)))
  (slot-bound? (make c) (quote x)) (slot-bound? (make inherited) (quote x))
  (slot-ref (make c #:x 9) (quote x)))')
	construction_expect(actual, '(42 42 #f #f #f 9)')
}

fn test_goops_prebuilt_shared_slots_allocate_cells_for_each_defining_class() {
	mut vm := new()
	actual := construction_text(mut vm, '(define s (make <slot> #:name (quote x) #:allocation #:class #:init-value 42))
 (define a (make-class (list <object>) (list s)))
 (define b (make-class (list <object>) (list s)))
 (define child (make-class (list a) (quote ())))
 (class-slot-set! a (quote x) 7)
 (list (eq? s (car (class-direct-slots a))) (eq? s (car (class-direct-slots b)))
  (class-slot-ref a (quote x)) (class-slot-ref b (quote x))
  (class-slot-ref child (quote x)))')
	construction_expect(actual, '(#t #t 7 42 7)')
}

fn test_goops_prebuilt_each_subclass_thunks_and_direct_reuse() {
	mut vm := new()
	actual := construction_text(mut vm, '(define count 0)
 (define s (make <slot> #:name (quote x) #:allocation #:each-subclass
  #:init-thunk (lambda () (set! count (+ count 1)) count)))
 (define a (make-class (list <object>) (list s)))
 (define b (make-class (list a) (quote ())))
 (define c (make-class (list <object>) (list s)))
 (list count (class-slot-ref a (quote x)) (class-slot-ref b (quote x)) (class-slot-ref c (quote x)))')
	construction_expect(actual, '(3 1 2 3)')
}

fn test_goops_prebuilt_virtual_slots_use_recorded_options_and_initializer() {
	mut vm := new()
	actual := construction_text(mut vm, '(define data 1) (define writes 0)
 (define s (make <slot> #:name (quote v) #:allocation #:virtual #:init-value 42
  #:slot-ref (lambda (o) data)
  #:slot-set! (lambda (o v) (set! writes (+ writes 1)) (set! data v))))
 (define c (make-class (list <object>) (list s)))
 (define o (make c))
 (define before (list writes (slot-ref o (quote v))))
 (slot-set! o (quote v) 9)
 (define t (make <slot> #:name (quote v) #:allocation #:virtual #:init-thunk (lambda () 44)
  #:slot-ref (lambda (o) data) #:slot-set! (lambda (o v) (set! data v))))
 (define d (make-class (list <object>) (list t)))
 (list before writes (slot-ref (make d) (quote v)))')
	construction_expect(actual, '((0 1) 1 44)')
}

fn test_goops_prebuilt_slot_accessors_extend_existing_generics() {
	mut vm := new()
	actual := construction_text(mut vm, '(define accessor (make-accessor (quote value)))
 (define s (make <slot> #:name (quote x) #:accessor accessor #:init-thunk (lambda () 42)))
 (define c (make-class (list <object>) (list s)))
 (define o (make c))
 (list (accessor o) ((setter accessor) o 9) (accessor o)
  (eq? (slot-definition-accessor (car (class-slots c))) accessor))')
	construction_expect(actual, '(42 9 9 #t)')
}

fn test_goops_slot_construction_retains_lexical_initializers_under_gc() {
	mut vm := new()
	construction_text(mut vm, '(define s (let ((value (list 41)))
  (make <slot> #:name (quote x) #:init-form (quote (+ 1 (car value)))
   #:init-thunk (lambda () (+ 1 (car value))))))
 (define c (make-class (list <object>) (list s)))')
	for _ in 0 .. 50 {
		gc_collect()
		construction_expect(construction_text(mut vm, '(slot-ref (make c) (quote x))'), '42')
	}
}

fn test_goops_construction_errors_and_recovery() {
	mut vm := new()
	for source in [
		'(make <slot> #:name)',
		'(make <slot> 1 2)',
		'(make <slot> #:init-thunk 1)',
		'(make <slot> #:init-thunk (lambda (x) x))',
		'(make <slot> #:init-thunk (case-lambda ((x) x)))',
		'(make <class> #:slots)',
		'(make <class> #:dsupers 1)',
		'(make-class (list <object>) (list (make <slot>)))',
		'(make-class (list <object>) (list (make <slot> #:name (quote x) #:allocation #:unknown)))',
		'(make-class (list <object>) (list (make <slot> #:name (quote x) #:getter 1)))',
		'(let ((s (make <slot> #:name (quote x)))) (make-class (list <object>) (list s s)))',
		'(let ((slots (list (make <slot> #:name (quote x))))) (set-cdr! slots slots) (make <class> #:slots slots))',
	] {
		if _ := vm.eval(source) { panic('accepted invalid constructor: ${source}') }
	}
	construction_expect(construction_text(mut vm, '(slot-definition-name (make <slot> #:name (quote ok) #:init-thunk (case-lambda (() 1) ((x) x))))'), 'ok')
}

fn test_goops_construction_rejects_foreign_slot_and_class_references() {
	mut first := new()
	mut second := new()
	slot := first.eval('(make <slot> #:name (quote x))') or { panic(err) }
	make_class := second.lookup('make-class') or { panic(err) }
	object := second.lookup('<object>') or { panic(err) }
	if _ := second.call(make_class, [list([object]), list([slot])]) {
		panic('accepted foreign slot')
	}
	slot_class := second.lookup('<slot>') or { panic(err) }
	make := second.lookup('make') or { panic(err) }
	thunk := first.eval('(lambda () 42)') or { panic(err) }
	if _ := second.call(make, [slot_class, keyword('init-thunk') or { panic(err) }, thunk]) {
		panic('accepted foreign initializer')
	}
}

fn test_goops_construction_in_vile_and_r7_library_exports() {
	mut vm := new()
	construction_expect(construction_text(mut vm, '(define-library (meta constructors)
  (export slot-class class-class object-class)
  (import (scheme base) (vile goops))
  (begin (define slot-class <slot>) (define class-class <class>) (define object-class <object>)))
 (import (meta constructors) (vile goops))
 (class-name slot-class)'), '<slot>')
	value := vm.eval_alt('s := make(slot-class, #:name, quote(x), #:init-thunk, fn() { 42 })
  c := make(class-class, #:name, quote(box), #:dsupers, list(object-class), #:slots, list(s))
  slot-ref(make(c), quote(x))') or { panic(err) }
	if value.whole() != 42 { panic('Vile constructor result') }
}

fn test_goops_prebuilt_slot_can_outlive_class_created_in_temporary_arena() {
	mut owner := arena.new()
	defer { owner.free() }
	owner.push()
	mut vm := new()
	slot := vm.eval('(make <slot> #:name (quote x) #:init-thunk (lambda () 42))') or { panic(err) }
	make_class := vm.lookup('make-class') or { panic(err) }
	object := vm.lookup('<object>') or { panic(err) }
	property := vm.lookup('slot-definition-name') or { panic(err) }
	owner.pop()
	mut temporary := arena.new()
	temporary.push()
	class := vm.call(make_class, [list([object]), list([slot])]) or { panic(err) }
	if !temporary.owns(class.pointer()) { panic('class escaped its allocation region') }
	temporary.pop()
	temporary.free()
	owner.push()
	result := vm.call(property, [slot]) or { panic(err) }
	owner.pop()
	if result.tag != .symbol || result.text() != 'x' {
		panic('construction mutated original slot owner')
	}
}

fn test_goops_prebuilt_shared_initializer_can_exit_and_reenter_host() {
	mut vm := new()
	vm.register('host-initialize', fn (mut nested VM, _args []Value) !Value {
		return nested.eval('(+ 40 2)')
	}) or { panic(err) }
	actual := construction_text(mut vm, '(define escape #f)
 (define s (make <slot> #:name (quote x) #:allocation #:class
  #:init-thunk (lambda () (escape 9))))
 (define escaped (call/cc (lambda (k) (set! escape k)
  (make-class (list <object>) (list s)) 0)))
 (define t (make <slot> #:name (quote x) #:allocation #:class #:init-thunk host-initialize))
 (define c (make <class> #:dsupers (list <object>) #:slots (list t)))
 (list escaped (class-slot-ref c (quote x)))')
	construction_expect(actual, '(9 42)')
}

fn test_goops_raw_class_keeps_non_symbol_and_unspecified_names() {
	mut vm := new()
	actual := construction_text(mut vm, '(list
  (class-name (make <class> #:name 123 #:name 456))
  (class-name (make <class> #:name (if #f 1)))
  (class-name (make <class> #:custom 9)))')
	construction_expect(actual, '(123 #<unspecified> ???)')
}

fn test_goops_class_construction_keeps_non_lexical_symbol_names() {
	mut vm := new()
	actual := construction_text(mut vm, '(define name (string->symbol "has spaces"))
  (define a (make-class (quote ()) (quote ()) #:name name))
  (define b (make <class> #:name name))
  (list (eq? name (class-name a)) (eq? name (class-name b))
   (symbol->string (class-name a)))')
	construction_expect(actual, '(#t #t "has spaces")')
}
