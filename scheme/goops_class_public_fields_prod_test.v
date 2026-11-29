module scheme

import arena

fn class_public_fields_expect(mut vm VM, source string, expected string) {
	value := vm.eval(source) or { panic(err) }
	actual := write(value) or { panic(err) }
	if actual != expected { panic('expected ${expected}, got ${actual}') }
}

fn test_class_public_method_list_is_distinct_from_registered_dependencies() {
	mut vm := new()
	class_public_fields_expect(mut vm, '(define c (make-class (quote ()) (quote ())))
 (define g (make-generic (quote g)))
 (define m (make <method> #:specializers (list c) #:procedure (lambda (v) 42)))
 (add-method! g m) (slot-set! c (quote direct-methods) (quote ()))
 (list (length (class-direct-methods c)) (eq? (method-generic-function m) g)
  (eq? m (car (generic-function-methods g))) (g (make c)))', '(0 #t #t 42)')
	c := (vm.lookup('c') or { panic(err) }).goops_class_pointer()
	if vm.goops_direct_methods(c).len != 1 {
		panic('public overwrite removed the private dependency')
	}
	class_public_fields_expect(mut vm, '(define replacement
 (make <method> #:specializers (list c) #:procedure (lambda (v) 99)))
 (add-method! g replacement)
 (list (length (class-direct-methods c))
  (eq? replacement (car (class-direct-methods c))) (g (make c)))', '(1 #t 99)')
}

fn test_class_public_subclass_list_can_be_overwritten_then_published_again() {
	mut vm := new()
	class_public_fields_expect(mut vm, '(define parent (make-class (quote ()) (quote ())))
 (define old (make-class (list parent) (quote ())))
 (slot-set! parent (quote direct-subclasses) (quote ()))
 (define before (length (class-direct-subclasses parent)))
 (define fresh (make-class (list parent) (quote ())))
 (list before (length (class-direct-subclasses parent))
  (eq? fresh (car (class-direct-subclasses parent)))
  (eq? parent (car (class-direct-supers old))))', '(0 1 #t #t)')
	parent := (vm.lookup('parent') or { panic(err) }).goops_class_pointer()
	if vm.goops_direct_subclasses(parent).len != 2 {
		panic('public overwrite removed a private dependency')
	}
}

fn test_class_redefinition_republishes_parent_links_without_retired_identities() {
	mut vm := new()
	class_public_fields_expect(mut vm, '(define a (make-class (quote ()) (quote ())))
 (define b (make-class (quote ()) (quote ())))
 (define c (make-class (list a) (quote ()) #:metaclass <redefinable-class>))
 (class-redefinition c (make-class (list b) (quote ()) #:metaclass <redefinable-class>))
 (list (length (class-direct-subclasses a)) (length (class-direct-subclasses b))
  (eq? c (car (class-direct-subclasses b))))', '(0 1 #t)')
}

fn test_class_public_reference_entries_check_arena_lifetimes() {
	mut owner := arena.new()
	owner.push()
	mut vm := new()
	c := vm.eval('(make-class (quote ()) (quote ()))') or { panic(err) }
	mut child := arena.new()
	child.push()
	make_class := vm.lookup('make-class') or { panic(err) }
	derived := vm.call(make_class, [list([c]), nil_value()]) or { panic(err) }
	make := vm.lookup('make') or { panic(err) }
	method := vm.call(make, [goops_class_value(vm.goops.method_class)]) or { panic(err) }
	child.pop()
	set_slot := vm.lookup('slot-set!') or { panic(err) }
	for field, value in {
		'direct-subclasses': derived
		'direct-methods':    method
	} {
		vm.call(set_slot, [c, text_value(.symbol, field), list([value])]) or { panic(err) }
	}
	for name in ['class-direct-subclasses', 'class-direct-methods'] {
		get := vm.lookup(name) or { panic(err) }
		value := vm.call(get, [c]) or { panic(err) }
		if (value.list_length() or { panic(err) }) != 1 { panic('live weak field entry missing') }
	}
	child.free()
	for name in ['class-direct-subclasses', 'class-direct-methods'] {
		get := vm.lookup(name) or { panic(err) }
		value := vm.call(get, [c]) or { panic(err) }
		if (value.list_length() or { panic(err) }) != 0 {
			panic('expired weak field entry exposed')
		}
	}
	owner.pop()
	owner.free()
}

fn test_public_class_overwrite_cannot_hide_private_redefinition_owner_checks() {
	mut owner := arena.new()
	owner.push()
	mut vm := new()
	parent := vm.eval('(make-class (quote ()) (quote ()) #:metaclass <redefinable-class>)') or { panic(err) }
	mut child := arena.new()
	child.push()
	make_class := vm.lookup('make-class') or { panic(err) }
	vm.call(make_class, [list([parent]), nil_value()]) or { panic(err) }
	child.pop()
	set_slot := vm.lookup('slot-set!') or { panic(err) }
	vm.call(set_slot, [parent, text_value(.symbol, 'direct-subclasses'), nil_value()]) or { panic(err) }
	fresh := vm.eval('(make-class (quote ()) (quote ((added #:init-value 3))) #:metaclass <redefinable-class>)') or { panic(err) }
	redefine := vm.lookup('class-redefinition') or { panic(err) }
	version := parent.goops_class_pointer().version
	if _ := vm.call(redefine, [parent, fresh]) {
		panic('public subclass overwrite bypassed the private owner preflight')
	} else {
		if !err.msg().contains('arena boundary') { panic(err) }
	}
	if parent.goops_class_pointer().version != version || vm.active.len != 0 {
		panic('rejected class redefinition published a layout')
	}
	if vm.goops_direct_subclasses(parent.goops_class_pointer()).len != 1 {
		panic('public field overwrote the live private registry')
	}
	child.free()
	vm.call(redefine, [parent, fresh]) or { panic(err) }
	if parent.goops_class_pointer().version != version + 1 { panic('owner-safe retry failed') }
	owner.pop()
	owner.free()
}

fn test_class_public_metadata_uses_owner_allocator_and_reuses_capacity() {
	mut owner := arena.new()
	owner.push()
	mut vm := new()
	parent := vm.eval('(make-class (quote ()) (quote ()))') or { panic(err) }
	make_class := vm.lookup('make-class') or { panic(err) }
	mut before := 0
	for i in 0 .. 1024 {
		if i == 32 { before = owner.used() }
		mut child := arena.new()
		child.push()
		vm.call(make_class, [list([parent]), nil_value()]) or { panic(err) }
		child.pop()
		child.free()
	}
	delta := owner.used() - before
	if delta > 65536 { panic('temporary classes retained ${delta} bytes in the owner arena') }
	get := vm.lookup('class-direct-subclasses') or { panic(err) }
	value := vm.call(get, [parent]) or { panic(err) }
	if (value.list_length() or { panic(err) }) != 0 { panic('expired temporary subclass exposed') }
	owner.pop()
	owner.free()
}

fn test_generic_dispatch_field_write_keeps_public_class_field_data() {
	mut vm := new()
	class_public_fields_expect(mut vm, '(define c (make-class (quote ()) (quote ())))
 (define g (make-generic (quote g)))
 (define m (make <method> #:specializers (list c) #:procedure (lambda (v) 42)))
 (add-method! g m) (slot-set! g (quote methods) (quote ()))
 (define kept (list (length (class-direct-methods c))
  (eq? m (car (class-direct-methods c))) (length (generic-function-methods g))
  (eq? g (method-generic-function m))))
 (define fresh (make <method> #:specializers (list c) #:procedure (lambda (v) 99)))
 (slot-set! g (quote methods) (list fresh))
 (list kept (length (class-direct-methods c))
  (eq? m (car (class-direct-methods c))) (g (make c)))', '((1 #t 0 #t) 1 #t 99)')
}
