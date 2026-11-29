module scheme

import arena

fn goops_slots_eval(mut vm VM, source string) string {
	value := vm.eval(source) or { panic('${source}: ${err}') }
	return write(value) or { panic(err) }
}

fn test_goops_make_class_instances_and_slots_match_guile_reference() {
	mut vm := new()
	actual := goops_slots_eval(mut vm, '(import (vile goops))
 (define <point> (make-class (list <object>)
  (quote ((x #:init-keyword #:x) (y #:init-value 7))) #:name (quote <point>)))
 (define p (make <point> #:x 4))
 (list (class-name <point>)
  (map class-name (class-precedence-list <point>))
  (class-name (class-of p)) (instance? p)
  (slot-ref p (quote x)) (slot-ref p (quote y))
  (slot-bound? p (quote x)) (slot-exists? p (quote y))
  (slot-exists? p (quote z)))')
	assert actual == '(<point> (<point> <object> <top>) <point> #t 4 7 #t #t #f)'
	assert goops_slots_eval(mut vm, '(slot-set! p (quote x) 9)') == '9'
	assert goops_slots_eval(mut vm, '(slot-ref p (quote x))') == '9'
	assert goops_slots_eval(mut vm, '(instance? (make <object>))') == '#t'
	assert goops_slots_eval(mut vm, '(class-name (make-class (quote ()) (quote ())))') == '(unbound)'
	assert goops_slots_eval(mut vm, '(let ((a (make-class (list <object>) (quote ()) #:name (quote <same>)))
  (b (make-class (list <object>) (quote ()) #:name (quote <same>))))
  (eq? a b))') == '#f'
	assert goops_slots_eval(mut vm, '(map class-name (class-precedence-list
  (make-class (quote ()) (quote ()) #:name (quote <empty>))))') == '(<empty> <object> <top>)'
	assert goops_slots_eval(mut vm, '(slot-bound? (make <point>) (quote x))') == '#f'
	assert goops_slots_eval(mut vm, '(slot-ref (make <point> #:z 9) (quote y))') == '7'
}

fn test_goops_class_and_slot_errors_do_not_publish_partial_classes() {
	mut vm := new()
	vm.ensure_goops()
	for source in [
		'(make-class (list <object>) (quote ((x) (x))) #:name (quote <bad>))',
		'(make-class (list <object> <object>) (quote ()) #:name (quote <bad>))',
		'(make-class (list <object>) (quote ((x #:allocation #:unknown-allocation))) #:name (quote <bad>))',
		'(make-class (list <object>) (quote ((x #:accessor 42))) #:name (quote <bad>))',
	] {
		before := vm.goops.classes.len
		if _ := vm.eval(source) { panic('accepted invalid class: ${source}') }
		assert vm.goops.classes.len == before
	}
	goops_slots_eval(mut vm, '(define <point> (make-class (list <object>)
  (quote ((x #:init-keyword #:x))) #:name (quote <point>)))
 (define p (make <point>))')
	for source in ['(slot-ref p (quote x))', '(slot-ref p (quote z))', '(slot-set! p (quote z) 9)',
		'(make <point> #:x)', '(make <integer>)', '(make <class> #:slots)'] {
		if _ := vm.eval(source) { panic('accepted invalid slot operation: ${source}') }
	}
	assert goops_slots_eval(mut vm, '(slot-set! p (quote x) 10)') == '10'
	assert goops_slots_eval(mut vm, '(slot-ref p (quote x))') == '10'
	gc_collect()
	assert goops_slots_eval(mut vm, '(slot-ref p (quote x))') == '10'
	mut other := new()
	foreign := vm.lookup('p') or { panic(err) }
	other.define('foreign-instance', foreign) or { panic(err) }
	for source in ['(class-of foreign-instance)', '(slot-ref foreign-instance (quote x))',
		'(slot-set! foreign-instance (quote x) 3)'] {
		if _ := other.eval(source) { panic('accepted foreign instance: ${source}') }
	}
}

fn test_goops_multiple_inheritance_slot_order_and_override() {
	mut vm := new()
	actual := goops_slots_eval(mut vm, '(define <a> (make-class (list <object>)
  (quote ((x #:init-value 1))) #:name (quote <a>)))
 (define <b> (make-class (list <object>)
  (quote ((y #:init-value 2))) #:name (quote <b>)))
 (define <c> (make-class (list <a> <b>)
  (quote ((z #:init-value 3))) #:name (quote <c>)))
 (define obj (make <c>))
 (list (map class-name (class-precedence-list <c>))
  (slot-ref obj (quote x)) (slot-ref obj (quote y))
  (slot-ref obj (quote z)))')
	assert actual == '((<c> <a> <b> <object> <top>) 1 2 3)'
	class := vm.lookup('<c>') or { panic(err) }
	slots := class.goops_class_pointer().slots
	assert slots.len == 3
	assert slots[0].name == 'y' && slots[1].name == 'x' && slots[2].name == 'z'
	assert goops_slots_eval(mut vm, '(define <d> (make-class (list <a>)
  (quote ((x #:init-value 5) (w #:init-value 6))) #:name (quote <d>)))
 (define d (make <d>))
 (list (slot-ref d (quote x)) (slot-ref d (quote w)))') == '(5 6)'
}

fn test_goops_slot_operations_share_scheme_and_vile_frontends() {
	mut vm := new()
	vm.eval('(define point_class (make-class (list <object>)
  (quote ((x #:init-keyword #:x))) #:name (quote <point>)))') or { panic(err) }
	first := vm.eval_alt('import((vile,goops))
 p := make(point_class, #:x, 4)
 slot-ref(p, quote(x))') or { panic(err) }
	assert first.whole() == 4
	assert goops_slots_eval(mut vm, '(slot-set! p (quote x) 12)') == '12'
	second := vm.eval_alt('slot-ref(p, quote(x))') or { panic(err) }
	assert second.whole() == 12
}

fn test_goops_instances_use_one_scanned_arena_allocation() {
	mut region := arena.new()
	defer { region.free() }
	region.push()
	mut vm := new()
	class := vm.eval('(make-class (list <object>) (quote ((x) (y))) #:name (quote <point>))') or {
		panic(err)
	}
	args := [class]
	before := region.used()
	mut instance := Value{}
	for _ in 0 .. 1000 {
		instance = goops_make_native(mut vm, args) or { panic(err) }
	}
	delta := region.used() - before
	region.pop()
	assert instance.tag == .goops_instance
	// One initial alignment gap is possible. Any extra allocation per call
	// would add at least another aligned block on all 1000 iterations.
	expected := 1000 * (goops_field_offset() + 2 * int(sizeof(Value)))
	assert delta >= expected && delta < expected + 16
}

fn test_goops_temporary_classes_do_not_publish_into_vm_arena() {
	mut owner_region := arena.new()
	defer { owner_region.free() }
	owner_region.push()
	mut vm := new()
	assert vm.goops.deferred
	owner_region.pop()
	mut temporary := arena.new()
	temporary.push()
	root_object := vm.lookup('<object>') or { panic(err) }
	assert owner_region.owns(root_object.pointer()) && !temporary.owns(root_object.pointer())
	baseline := vm.goops.classes.len
	class := vm.eval('(make-class (list <object>) (quote ((x #:init-value 3))) #:name (quote <temporary>))') or {
		panic(err)
	}
	assert temporary.owns(class.goops_class_pointer())
	assert vm.goops.classes.len == baseline
	temporary.pop()
	temporary.free()
	owner_region.push()
	assert goops_slots_eval(mut vm, '(class-name <object>)') == '<object>'
	assert vm.goops.classes.len == baseline
	owner_region.pop()
}

fn test_goops_class_allocated_slots_share_storage_with_subclasses() {
	mut vm := new()
	actual := goops_slots_eval(mut vm, '(import (vile goops))
 (define count 0)
 (define-class <shared> ()
  (x #:allocation #:class #:init-keyword #:x
     #:init-form (begin (set! count (+ count 1)) count))
  (y #:init-value 7))
 (define-class <child> (<shared>))
 (define a (make <shared>))
 (define b (make <child>))
 (list count (slot-ref a (quote x)) (slot-ref b (quote x))
  (slot-ref a (quote y)) (slot-ref b (quote y)))')
	assert actual == '(1 1 1 7 7)'
	gc_collect()
	assert goops_slots_eval(mut vm, '(slot-set! a (quote x) 5)
 (list (slot-ref a (quote x)) (slot-ref b (quote x)))') == '(5 5)'
	assert goops_slots_eval(mut vm, '(make <child> #:x 9)
 (list (slot-ref a (quote x)) (slot-ref b (quote x)))') == '(9 9)'
	assert goops_slots_eval(mut vm, '(slot-set! a (quote y) 10)
 (list (slot-ref a (quote y)) (slot-ref b (quote y)))') == '(10 7)'
	shared_class := vm.lookup('<shared>') or { panic(err) }
	child := vm.lookup('<child>') or { panic(err) }
	assert shared_class.goops_class_pointer().instance_fields == 1
	assert child.goops_class_pointer().instance_fields == 1
	assert voidptr(shared_class.goops_class_pointer().slots[0].shared) == voidptr(child.goops_class_pointer().slots[0].shared)
	assert goops_slots_eval(mut vm, '(define-class <empty-shared> ()
  (z #:allocation #:class))
 (define c (make <empty-shared>))
 (list (slot-bound? c (quote z))
       (begin (slot-set! c (quote z) 6) (slot-ref c (quote z))))') == '(#f 6)'
}

fn test_goops_class_slot_override_and_invalid_allocation_options() {
	mut vm := new()
	assert goops_slots_eval(mut vm, '(import (vile goops))
 (define-class <base> () (x #:allocation #:class #:init-value 1))
 (define-class <derived> (<base>) (x #:allocation #:instance #:init-value 2))
 (define a (make <base>)) (define b (make <derived>))
 (slot-set! a (quote x) 5)
 (list (slot-ref a (quote x)) (slot-ref b (quote x)))') == '(5 2)'
	for source in [
		'(define-class <bad> () (x #:allocation #:virtual))',
		'(define-class <bad> () (x #:allocation 3))',
		'(define-class <bad> () (x #:allocation #:unknown-allocation #:allocation #:instance))',
		'(make-class (list <object>) (quote ((x #:allocation #:virtual))))',
	] {
		if _ := vm.eval(source) { panic('accepted invalid slot allocation: ${source}') }
	}
	assert goops_slots_eval(mut vm, '(slot-ref a (quote x))') == '5'
}

fn test_goops_class_allocated_slots_work_in_vile_frontend() {
	mut vm := new()
	value := vm.eval_alt('import((vile,goops))
 define-class(shared_cls, (), (x, #:allocation, #:class, #:init-value, 3))
 a := make(shared_cls)
 b := make(shared_cls)
 slot-set!(a, quote(x), 8)
 slot-ref(b, quote(x))') or { panic(err) }
	assert value.whole() == 8
}

fn test_goops_class_slots_do_not_expand_each_instance() {
	mut region := arena.new()
	defer { region.free() }
	region.push()
	mut vm := new()
	class := vm.eval('(make-class (list <object>)
  (quote ((shared #:allocation #:class #:init-value 2)))
  #:name (quote <compact>))') or { panic(err) }
	assert class.goops_class_pointer().instance_fields == 0
	args := [class]
	before := region.used()
	mut last := Value{}
	for _ in 0 .. 1000 {
		last = goops_make_native(mut vm, args) or { panic(err) }
	}
	delta := region.used() - before
	region.pop()
	assert last.tag == .goops_instance
	expected := 1000 * goops_field_offset()
	assert delta >= expected && delta < expected + 16
}
