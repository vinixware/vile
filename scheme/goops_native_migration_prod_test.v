module scheme

import arena
import context

fn native_migration_expect(mut vm VM, source string, expected string) {
	value := vm.eval(source) or { panic(err) }
	actual := write(value) or { panic(err) }
	if actual != expected { panic('expected ${expected}, got ${actual}') }
}

fn test_native_method_layout_migration_preserves_installed_identity_and_dispatch() {
	mut vm := new()
	native_migration_expect(mut vm, '(define c (make-class (list <method>)
 (quote ((x #:init-value 1))) #:metaclass <redefinable-class>))
 (define m (make c #:specializers (list <integer>) #:procedure (lambda (v) v)))
 (define retained m) (define g (make-generic (quote g))) (add-method! g m)
 (class-redefinition c (make-class (list <method>)
  (quote ((x #:init-value 2) (y #:init-value 3))) #:metaclass <redefinable-class>))
 (list (eq? m retained) (eq? (class-of m) c) (slot-ref m (quote x))
  (slot-ref m (quote y)) (g 42) (eq? (method-generic-function m) g)
  (eq? m (car (generic-function-methods g))))', '(#t #t 1 3 42 #t #t)')
}

fn test_native_slot_layout_migration_preserves_name_and_canonical_definition() {
	mut vm := new()
	native_migration_expect(mut vm, '(define c (make-class (list <slot>)
 (quote ((x #:init-value 1))) #:metaclass <redefinable-class>))
 (define s (make c #:name (quote field) #:init-value 9)) (define retained s)
 (class-redefinition c (make-class (list <slot>)
  (quote ((x #:init-value 2) (y #:init-value 3))) #:metaclass <redefinable-class>))
 (list (eq? retained s) (eq? (class-of s) c) (slot-ref s (quote x))
  (slot-ref s (quote y)) (slot-definition-name s))', '(#t #t 1 3 field)')
}

fn test_native_metaclass_layout_migration_preserves_own_instance_layout_and_slots() {
	mut vm := new()
	native_migration_expect(mut vm, '(define meta (make-class (list <class>)
 (quote ((x #:init-value 1))) #:metaclass <redefinable-class>))
 (define c (make-class (quote ()) (quote ((value #:init-value 42))) #:metaclass meta))
 (define object (make c)) (define retained c)
 (define definition (class-slot-definition c (quote value)))
 (class-redefinition meta (make-class (list <class>)
  (quote ((x #:init-value 2) (y #:init-value 3))) #:metaclass <redefinable-class>))
 (list (eq? c retained) (eq? (class-of c) meta) (slot-ref c (quote x))
  (slot-ref c (quote y)) (eq? (class-of object) c) (slot-ref object (quote value))
  (eq? definition (class-slot-definition c (quote value)))
  (eq? c (car (class-precedence-list c))))', '(#t #t 1 3 #t 42 #t #t)')
}

fn test_native_generic_layout_migration_preserves_methods_and_backlinks() {
	mut vm := new()
	native_migration_expect(mut vm, '(define c (make-class (list <generic>)
 (quote ((x #:init-value 1))) #:metaclass <redefinable-class>))
 (define g (make c)) (define retained g)
 (add-method! g (method ((v <integer>)) v))
 (define m (car (generic-function-methods g)))
 (class-redefinition c (make-class (list <generic>)
  (quote ((x #:init-value 2) (y #:init-value 3))) #:metaclass <redefinable-class>))
 (list (eq? g retained) (eq? (class-of g) c) (slot-ref g (quote x))
  (slot-ref g (quote y)) (length (generic-function-methods g))
  (eq? (method-generic-function m) g) (eq? m (car (generic-function-methods g)))
  (g 42))', '(#t #t 1 3 1 #t #t 42)')
}

fn test_native_selected_method_and_generic_calls_migrate_before_application() {
	mut vm := new()
	native_migration_expect(mut vm, '(define updates 0)
 (define c (make-class (list <method>) (quote ()) #:metaclass <redefinable-class>))
 (define-method (update-instance-for-different-class (old <method>) (new <method>))
  (set! updates (+ updates 1)) new)
 (define m (make c #:specializers (list <integer>) #:procedure (lambda (v) updates)))
 (define g (make-generic (quote g))) (add-method! g m)
 (class-redefinition c (make-class (list <method>) (quote ((added #:init-value 3)))
  #:metaclass <redefinable-class>))
 (list (g 42) updates (slot-ref m (quote added)))', '(1 1 3)')
	native_migration_expect(mut vm, '(define gc (make-class (list <generic>)
 (quote ()) #:metaclass <redefinable-class>))
 (define-method (update-instance-for-different-class (old <generic>) (new <generic>))
  (set! updates (+ updates 1)) new)
 (define h (make gc)) (add-method! h (method ((v <integer>)) updates))
 (class-redefinition gc (make-class (list <generic>) (quote ((added #:init-value 4)))
  #:metaclass <redefinable-class>))
 (list (h 42) updates (slot-ref h (quote added)))', '(2 2 4)')
}

fn test_native_canonical_slot_migration_keeps_escaped_raw_accessors_attached() {
	mut vm := new()
	native_migration_expect(mut vm, '(define c (make-class (list <slot>)
 (quote ((x #:init-value 1))) #:metaclass <redefinable-class>))
 (define holder (make-class (quote ())
  (list (list (quote value) #:class c #:init-value 7))))
 (define s (class-slot-definition holder (quote value)))
 (define raw (slot-ref s (quote slot-ref/raw))) (define object (make holder))
 (class-redefinition c (make-class (list <slot>)
  (quote ((y #:init-value 3) (x #:init-value 2))) #:metaclass <redefinable-class>))
 (slot-ref s (quote y)) (slot-set! s (quote init-value) 12)
 (list (eq? s (class-slot-definition holder (quote value))) (raw object)
  (slot-ref (make holder) (quote value)) (slot-ref s (quote x)))', '(#t 7 12 1)')
}

fn native_migration_setup(family string) string {
	creation := match family {
		'<method>' { '(make c #:specializers (list <integer>) #:procedure (lambda (v) v))' }
		'<slot>' { '(make c #:name (quote value))' }
		'<class>' { '(make-class (quote ()) (quote ((value #:init-value 42))) #:metaclass c)' }
		else { '(make c)' }
	}
	return '(define c (make-class (list ${family}) (quote ((x #:init-value 1)))
 #:metaclass <redefinable-class>)) (define object ${creation})'
}

fn test_native_layout_continuation_escape_replay_and_stale_target_are_safe() {
	for family in ['<method>', '<slot>', '<class>', '<generic>'] {
		mut vm := new()
		vm.eval(native_migration_setup(family)) or { panic(err) }
		vm.eval('(define saved #f) (define escape #f) (define updates 0)
 (define-method (update-instance-for-different-class (old <object>) (new <object>))
  (set! updates (+ updates 1)) new)
 (class-redefinition c (make-class (list ${family})
  (list (list (quote added) #:init-thunk
    (lambda () (call/cc (lambda (k) (set! saved k) (escape (quote paused))))))
   (quote (x #:init-value 2))) #:metaclass <redefinable-class>))') or { panic(err) }
		native_migration_expect(mut vm, '(call/cc (lambda (out) (set! escape out)
 (slot-ref object (quote added))))', 'paused')
		object := vm.lookup('object') or { panic(err) }
		if object.goops_layout().migrating || vm.active.len != 0 {
			panic('escaped native migration retained its guard')
		}
		for value in [7, 8] { native_migration_expect(mut vm, '(saved ${value})', '${value}') }
		native_migration_expect(mut vm, '(list (slot-ref object (quote x))
 (slot-ref object (quote added)) updates)', '(1 8 1)')
		vm.eval('(class-redefinition c (make-class (list ${family})
 (quote ((latest #:init-value 42))) #:metaclass <redefinable-class>))') or { panic(err) }
		if _ := vm.eval('(saved 9)') {
			panic('accepted a stale native migration continuation')
		} else {
			if !err.msg().contains('class changed') { panic(err) }
		}
		native_migration_expect(mut vm, '(slot-ref object (quote latest))', '42')
		if object.goops_layout().migrating || vm.active.len != 0 {
			panic('stale continuation retained native state')
		}
	}
}

fn test_native_layout_control_failure_rolls_back_and_reuses_the_vm() {
	for family in ['<method>', '<slot>', '<class>', '<generic>'] {
		mut vm := new()
		vm.eval(native_migration_setup(family)) or { panic(err) }
		vm.eval('(define fail? #t)
 (class-redefinition c (make-class (list ${family})
  (list (quote (x #:init-value 2))
   (list (quote added) #:init-thunk (lambda () (if fail? (let loop () (loop)) 9))))
  #:metaclass <redefinable-class>))') or { panic(err) }
		object := vm.lookup('object') or { panic(err) }
		before := object.goops_layout()
		vm.options = Options{ ...vm.options, max_steps: 1000 }
		if _ := vm.eval('(slot-ref object (quote added))') {
			panic('unbounded initializer ignored the step budget')
		} else {
			if err !is EvalError || !err.msg().contains('step limit') { panic(err) }
		}
		after := object.goops_layout()
		if after.migrating || after.version != before.version || voidptr(after.class) != voidptr(before.class)
			|| vm.active.len != 0 {
			panic('failed native initialization changed the live layout')
		}
		vm.options = Options{ ...vm.options, max_steps: 5000000 }
		native_migration_expect(mut vm, '(set! fail? #f)
 (list (slot-ref object (quote added)) (slot-ref object (quote x)))', '(9 1)')
	}
}

fn test_native_metadata_migration_copies_dispatch_fields_and_retains_registration_effects() {
	mut vm := new()
	native_migration_expect(mut vm, '(define c (make-class (list <extended-generic>)
 (quote ((x #:init-value 1))) #:metaclass <redefinable-class>))
 (define-method (parent (v <number>)) 1)
 (define g (make c #:extends (list parent))) (define child (make-extended-generic g))
 (define old-child-list (slot-ref g (quote extended-by))) (define added #f)
 (class-redefinition c (make-class (list <extended-generic>)
  (list (quote (x #:init-value 2))
   (list (quote added) #:init-thunk
    (lambda () (set! added (method ((v <integer>)) 2)) (add-method! g added) 3)))
  #:metaclass <redefinable-class>))
 (list (slot-ref g (quote added)) (g 42) (parent 42) (child 42)
  (eq? g (car (slot-ref child (quote extends))))
  (eq? child (car (slot-ref g (quote extended-by))))
  (eq? g (car (slot-ref parent (quote extended-by))))
  (length (slot-ref g (quote methods))) (length (generic-function-methods g))
  (eq? g (method-generic-function added))
  (if (memq added (class-direct-methods <integer>)) #t #f))', '(3 1 1 1 #t #t #t 0 1 #t #t)')
}

fn test_native_current_layout_calls_remain_bounded_after_all_four_migrations() {
	mut region := arena.new()
	region.push()
	mut vm := new_with_options(Options{ max_steps: 10000000 }) or { panic(err) }
	for index, family in ['<method>', '<slot>', '<class>', '<generic>'] {
		vm.eval(native_migration_setup(family)) or { panic(err) }
		vm.eval('(define o${index} object)
 (class-redefinition c (make-class (list ${family})
  (quote ((added #:init-value 2) (x #:init-value 3))) #:metaclass <redefinable-class>))
 (slot-ref object (quote added))') or { panic(err) }
	}
	vm.eval('(define (run n acc) (if (= n 0) acc
 (begin (class-of o0) (class-of o1) (class-of o2) (class-of o3)
  (run (- n 1) (+ acc (slot-ref o0 (quote x)) (slot-ref o1 (quote x))
   (slot-ref o2 (quote x)) (slot-ref o3 (quote x))))))) (run 50 0)') or { panic(err) }
	vm.options = Options{ ...vm.options, max_frames: 8 }
	run := vm.lookup('run') or { panic(err) }
	args := [integer(50000), integer(0)]
	before := region.used()
	answer := vm.call(run, args) or { panic(err) }
	delta := region.used() - before
	if answer.whole() != 200000 { panic('incorrect native metadata tail loop') }
	if delta > 65536 { panic('native metadata loop allocated ${delta} bytes') }
	region.pop()
	region.free()
}

fn test_native_migration_initializers_can_change_native_policy_before_selection() {
	mut vm := new()
	native_migration_expect(mut vm, '(define c (make-class (list <method>) (quote ())
 #:metaclass <redefinable-class>))
 (define m (make c #:specializers (list <string>) #:procedure (lambda (v) 42)))
 (define g (make-generic (quote g))) (add-method! g m)
 (class-redefinition c (make-class (list <method>)
  (list (list (quote policy) #:allocation #:virtual #:init-value 0
   #:slot-ref (lambda (object) 0)
   #:slot-set! (lambda (object value) (slot-set! object (quote specializers) (list <integer>)))))
  #:metaclass <redefinable-class>))
 (list (g 7) (eq? (car (method-specializers m)) <integer>))', '(42 #t)')
	for family in ['<class>', '<generic>'] {
		mut other := new()
		other.eval(native_migration_setup(family)) or { panic(err) }
		native_migration_expect(mut other, '(class-redefinition c (make-class (list ${family})
 (list (quote (x #:init-value 2))
  (list (quote rename) #:allocation #:virtual #:init-value 0
   #:slot-ref (lambda (object) 0)
   #:slot-set! (lambda (object value) (slot-set! object (quote name) (quote renamed)))))
 #:metaclass <redefinable-class>))
 (list (slot-ref object (quote x)) (slot-ref object (quote name)))', '(1 renamed)')
	}
}

fn test_native_hook_supplied_method_migrates_without_repeating_applicability_effects() {
	mut vm := new()
	native_migration_expect(mut vm, '(define calls 0) (define updates 0)
 (define-class <external-dispatch> (<generic>))
 (define c (make-class (list <method>) (quote ()) #:metaclass <redefinable-class>))
 (define m (make c #:specializers (list <integer>) #:procedure (lambda (v) updates)))
 (define-method (compute-applicable-methods (g <external-dispatch>) args)
  (set! calls (+ calls 1)) (list m))
 (define-method (update-instance-for-different-class (old <method>) (new <method>))
  (set! updates (+ updates 1)) new)
 (define g (make <external-dispatch>))
 (class-redefinition c (make-class (list <method>) (quote ((added #:init-value 3)))
  #:metaclass <redefinable-class>))
 (list (g 7) (g 8) calls updates)', '(1 1 1 1)')
	native_migration_expect(mut vm, '(slot-set! m (quote procedure) (lambda (v) 42))
 (list (g 9) calls)', '(42 2)')
}

fn test_native_prepared_copy_dynamic_extent_survives_escape_and_multishot_reentry() {
	mut vm := new()
	vm.eval('(define c (make-class (list <generic>) (quote ()) #:metaclass <redefinable-class>))
 (define object (make c)) (define prepared #f) (define saved #f) (define escape #f)
 (class-redefinition c (make-class (list <generic>)
  (list (list (quote pause) #:allocation #:virtual #:init-value 0
   #:slot-ref (lambda (object) 0)
   #:slot-set! (lambda (copy value)
    (set! prepared copy)
    (slot-set! copy (quote name)
      (call/cc (lambda (k) (set! saved k) (escape (quote paused))))))))
  #:metaclass <redefinable-class>))') or { panic(err) }
	native_migration_expect(mut vm, '(call/cc (lambda (out) (set! escape out)
 (class-of object)))', 'paused')
	prepared := vm.lookup('prepared') or { panic(err) }
	if prepared.goops_copy_flag() { panic('escaped prepared copy retained its staging flag') }
	vm.eval('(saved 7)') or { panic(err) }
	native_migration_expect(mut vm, '(slot-ref object (quote name))', '7')
	if prepared.goops_copy_flag() { panic('committed copy retained its staging flag') }
	vm.eval('(saved 8)') or { panic(err) }
	native_migration_expect(mut vm, '(slot-ref object (quote name))', '7')
	if prepared.goops_copy_flag() { panic('replayed copy retained its staging flag') }
}

fn test_native_migration_host_cancellation_restores_each_family() {
	for family in ['<method>', '<slot>', '<class>', '<generic>'] {
		mut vm := new()
		mut background := context.background()
		mut ctx, cancel := context.with_cancel(mut background)
		defer { cancel() }
		vm.register('stop-native-migration', fn [cancel] (mut _vm VM, _args []Value) !Value {
			cancel()
			return integer(9)
		}) or { panic(err) }
		vm.eval(native_migration_setup(family)) or { panic(err) }
		vm.eval('(class-redefinition c (make-class (list ${family})
 (list (quote (x #:init-value 2))
  (list (quote added) #:init-thunk (lambda () (stop-native-migration))))
 #:metaclass <redefinable-class>))') or { panic(err) }
		if _ := vm.with_context(mut ctx, fn (mut vm VM) !Value {
			return vm.eval('(class-of object)')
		}) {
			panic('native migration ignored cancellation')
		} else {
			if err !is CancellationRequest { panic(err) }
		}
		object := vm.lookup('object') or { panic(err) }
		if object.goops_layout().migrating || vm.active.len != 0 {
			panic('cancellation retained native migration state')
		}
		native_migration_expect(mut vm, '(list (slot-ref object (quote x))
 (slot-ref object (quote added)))', '(1 9)')
	}
}

fn test_native_migration_and_allocation_reject_unsafe_borrowed_owners() {
	for family in ['<method>', '<slot>', '<class>', '<generic>'] {
		mut vm := new()
		vm.eval(native_migration_setup(family)) or { panic(err) }
		vm.eval('(class-redefinition c (make-class (list ${family})
 (quote ((x #:init-value 2) (added #:init-value 3))) #:metaclass <redefinable-class>))') or { panic(err) }
		object := vm.lookup('object') or { panic(err) }
		before := object.goops_layout()
		mut child := arena.new()
		child.push()
		if _ := vm.eval('(slot-ref object (quote added))') {
			panic('migrated an ancestor-owned native object from a child arena')
		} else {
			if !err.msg().contains('arena boundary') { panic(err) }
		}
		if object.goops_layout().migrating || object.goops_layout().version != before.version {
			panic('owner rejection changed the native layout')
		}
		child.pop()
		child.free()
		native_migration_expect(mut vm, '(slot-ref object (quote added))', '3')
		mut temporary := arena.new()
		temporary.push()
		class_value := vm.eval('(make-class (list ${family}) (quote ()))') or { panic(err) }
		temporary.pop()
		make := vm.lookup('make') or { panic(err) }
		if _ := vm.call(make, [class_value]) {
			panic('published a parent-owned instance of a child-arena class')
		} else {
			if !err.msg().contains('arena boundary') { panic(err) }
		}
		temporary.free()
		native_migration_expect(mut vm, '(slot-ref object (quote x))', '1')
	}
}

fn test_native_method_migration_copies_public_procedure_before_initializer_effect() {
	mut vm := new()
	native_migration_expect(mut vm, '(define c (make-class (list <method>)
 (quote ((x #:init-value 1))) #:metaclass <redefinable-class>))
 (define object (make c #:specializers (list <integer>) #:procedure (lambda (v) 1)))
 (class-redefinition c (make-class (list <method>)
  (list (quote (x #:init-value 2))
   (list (quote policy) #:allocation #:virtual #:init-value 0
    #:slot-ref (lambda (o) 0) #:slot-set! (lambda (copy value)
     (slot-set! copy (quote specializers) (list <number>))
     (slot-set! object (quote procedure) (lambda (v) 42)))))
  #:metaclass <redefinable-class>))
 (class-of object)
 (list (map class-name (method-specializers object)) ((method-procedure object) 7))',
		'((<number>) 1)')
}

fn test_native_generic_migration_copies_empty_dispatch_list_and_new_procedure() {
	mut vm := new()
	native_migration_expect(mut vm, '(define c (make-class (list <generic>)
 (quote ((x #:init-value 1))) #:metaclass <redefinable-class>))
 (define object (make c)) (define added #f)
 (class-redefinition c (make-class (list <generic>)
  (list (quote (x #:init-value 2))
   (list (quote policy) #:allocation #:virtual #:init-value 0
    #:slot-ref (lambda (o) 0) #:slot-set! (lambda (copy value)
     (slot-set! copy (quote procedure) (lambda (v) 42))
     (set! added (make <method> #:specializers (list <integer>) #:procedure (lambda (v) 2)))
     (add-method! object added)))) #:metaclass <redefinable-class>))
 (class-of object)
 (list (length (generic-function-methods object)) ((slot-ref object (quote procedure)) 7)
  (eq? (method-generic-function added) object)
  (if (memq added (class-direct-methods <integer>)) #t #f))', '(0 42 #t #t)')
}

fn test_native_generic_migration_does_not_retarget_shared_method_backlinks() {
	mut vm := new()
	native_migration_expect(mut vm, '(define c (make-class (list <generic>)
 (quote ((x #:init-value 1))) #:metaclass <redefinable-class>))
 (define object (make c)) (define other (make-generic (quote other)))
 (define m (method ((v <integer>)) v)) (add-method! object m) (add-method! other m)
 (class-redefinition c (make-class (list <generic>)
  (quote ((x #:init-value 2) (added #:init-value 3))) #:metaclass <redefinable-class>))
 (class-of object)
 (list (eq? (method-generic-function m) other)
  (eq? m (car (generic-function-methods object)))
  (eq? m (car (generic-function-methods other))))', '(#t #t #t)')
}

fn test_native_metaclass_migration_retains_reentrant_own_class_redefinition() {
	mut vm := new()
	native_migration_expect(mut vm, '(define meta (make-class (list <redefinable-class>)
 (quote ((x #:init-value 1))) #:metaclass <redefinable-class>))
 (define c (make-class (quote ()) (quote ((value #:init-value 42))) #:metaclass meta))
 (define object (make c)) (define once #t)
 (class-redefinition meta (make-class (list <redefinable-class>)
  (list (quote (x #:init-value 2))
   (list (quote added) #:init-thunk (lambda ()
    (if once (begin (set! once #f)
     (class-redefinition c (make-class (quote ())
      (quote ((value #:init-value 99) (new #:init-value 100))) #:metaclass meta)))) 3)))
  #:metaclass <redefinable-class>))
 (class-of c)
 (list (eq? (class-of c) meta) (slot-ref c (quote x)) (slot-ref c (quote added))
  (slot-ref object (quote value)) (slot-ref object (quote new))
  (slot-ref (make c) (quote value)))', '(#t 2 3 42 100 99)')
	c := vm.lookup('c') or { panic(err) }
	if c.goops_class_pointer().meta_migrating || vm.active.len != 0 {
		panic('reentrant class redefinition retained a migration registration')
	}
}

fn test_native_class_snapshot_keeps_derived_arena_dependencies_weak() {
	mut owner := arena.new()
	owner.push()
	mut vm := new()
	vm.eval('(define meta (make-class (list <class>) (quote ((x #:init-value 1)))
 #:metaclass <redefinable-class>))
 (define c (make-class (quote ()) (quote ()) #:metaclass meta))') or { panic(err) }
	mut child := arena.new()
	child.push()
	vm.eval('(let ((derived (make-class (list c) (quote ())))
 (g (make-generic (quote temporary))))
 (add-method! g (make <method> #:specializers (list c) #:procedure (lambda (v) 1)))
 (list derived g))') or { panic(err) }
	child.pop()
	// The child remains alive during migration and all positive API checks.
	native_migration_expect(mut vm, '(class-redefinition meta (make-class (list <class>)
 (quote ((x #:init-value 2) (added #:init-value 3))) #:metaclass <redefinable-class>))
 (list (slot-ref c (quote added)) (length (class-direct-subclasses c))
  (length (class-direct-methods c)))', '(3 1 1)')
	class := (vm.lookup('c') or { panic(err) }).goops_class_pointer()
	if isnil(class.direct_subclasses) || isnil(class.direct_methods)
		|| goops_public_reference_values(class.direct_subclasses).len != 1
		|| goops_public_reference_values(class.direct_methods).len != 1 {
		panic('native class snapshot did not retain live weak dependencies')
	}
	child.free()
	// Only the registry's public filtered query runs after child teardown.
	// No expired child Value is retained or dereferenced by this fixture.
	native_migration_expect(mut vm, '(list (length (class-direct-subclasses c))
 (length (class-direct-methods c)) (slot-ref c (quote x)))', '(0 0 1)')
	owner.pop()
	owner.free()
}

fn test_native_class_public_method_snapshot_keeps_explicit_registration_effects() {
	mut vm := new()
	native_migration_expect(mut vm, '(define meta (make-class (list <class>)
 (quote ((x #:init-value 1))) #:metaclass <redefinable-class>))
 (define c (make-class (quote ()) (quote ()) #:metaclass meta))
 (define g (make-generic (quote g))) (define m #f)
 (class-redefinition meta (make-class (list <class>)
  (list (quote (x #:init-value 2)) (list (quote added) #:init-thunk (lambda ()
   (set! m (make <method> #:specializers (list c) #:procedure (lambda (v) 42)))
   (add-method! g m) 3))) #:metaclass <redefinable-class>))
 (class-of c)
 (define copied (list (slot-ref c (quote added)) (length (class-direct-methods c))
  (eq? (method-generic-function m) g) (eq? m (car (generic-function-methods g)))))
 (add-method! g m)
 (list copied (length (class-direct-methods c)) (g (make c)))', '((3 0 #t #t) 1 42)')
}

fn test_native_class_failed_copy_keeps_public_metadata_and_private_dependencies() {
	mut vm := new()
	vm.eval('(define meta (make-class (list <class>) (quote ((x #:init-value 1)))
 #:metaclass <redefinable-class>))
 (define c (make-class (quote ()) (quote ()) #:metaclass meta))
 (define derived (make-class (list c) (quote ())))
 (define g (make-generic (quote g)))
 (define m (make <method> #:specializers (list c) #:procedure (lambda (v) 42)))
 (add-method! g m) (define fail-copy #t)
 (class-redefinition meta (make-class (list <class>)
  (list (quote (x #:init-value 2))
   (list (quote policy) #:allocation #:virtual #:init-value 0
    #:slot-ref (lambda (o) 0) #:slot-set! (lambda (copy value)
     (slot-set! copy (quote direct-methods) (quote ()))
     (slot-set! copy (quote direct-subclasses) (quote ()))
     (if fail-copy (car 0)))))
  #:metaclass <redefinable-class>))') or { panic(err) }
	c := (vm.lookup('c') or { panic(err) }).goops_class_pointer()
	methods := c.direct_methods
	subclasses := c.direct_subclasses
	version := c.meta_layout_version
	if _ := vm.eval('(class-of c)') {
		panic('failed metadata copy committed')
	} else {
		if !err.msg().contains('pair') { panic(err) }
	}
	if c.meta_layout_version != version || c.meta_migrating || vm.active.len != 0
		|| voidptr(c.direct_methods) != voidptr(methods)
		|| voidptr(c.direct_subclasses) != voidptr(subclasses)
		|| goops_public_reference_values(c.direct_methods).len != 1
		|| goops_public_reference_values(c.direct_subclasses).len != 1 {
		panic('failed metadata copy changed the source public view')
	}
	native_migration_expect(mut vm, '(set! fail-copy #f) (class-of c)
 (list (length (class-direct-methods c)) (length (class-direct-subclasses c))
  (slot-ref c (quote x)) (g (make c)))', '(0 0 1 42)')
	if vm.goops_direct_methods(c).len != 1 || vm.goops_direct_subclasses(c).len != 1 {
		panic('copied public views removed private dependencies')
	}
}

fn test_native_class_previous_view_stays_independent_of_later_publication() {
	mut vm := new()
	native_migration_expect(mut vm, '(define meta (make-class (list <class>)
 (quote ((x #:init-value 1))) #:metaclass <redefinable-class>))
 (define c (make-class (quote ()) (quote ()) #:metaclass meta))
 (define g (make-generic (quote g))) (define h (make-generic (quote h)))
 (define m (make <method> #:specializers (list c) #:procedure (lambda (v) 42)))
 (add-method! g m) (define previous #f)
 (define-method (update-instance-for-different-class (old <class>) (new <class>))
  (set! previous old) new)
 (class-redefinition meta (make-class (list <class>)
  (quote ((x #:init-value 2) (added #:init-value 3))) #:metaclass <redefinable-class>))
 (class-of c)
 (add-method! h (make <method> #:specializers (list c) #:procedure (lambda (v) 99)))
 (slot-set! c (quote x) 9)
 (list (eq? previous c) (length (class-direct-methods previous))
  (length (class-direct-methods c)) (eq? m (car (class-direct-methods previous)))
  (slot-ref previous (quote x)) (slot-exists? previous (quote added))
  (slot-ref c (quote added)))', '(#f 1 2 #t 1 #t 3)')
}

fn test_native_allocated_copies_are_the_old_views_and_keep_their_owners() {
	for family in ['<method>', '<slot>', '<class>', '<generic>'] {
		mut owner := arena.new()
		owner.push()
		mut vm := new()
		vm.eval('(define allocating-meta (make-class (list <redefinable-class>) (quote ())))') or { panic(err) }
		vm.eval(native_migration_setup(family).replace('#:metaclass <redefinable-class>', '#:metaclass allocating-meta')) or { panic(err) }
		object := vm.lookup('object') or { panic(err) }
		physical_owner := object.goops_layout().allocation_owner
		vm.eval('(define prepared #f) (define previous #f)
 (define-method (allocate-instance (class allocating-meta) args)
  (let ((copy (next-method))) (set! prepared copy) copy))
 (define-method (update-instance-for-different-class (old <object>) (new <object>))
  (set! previous old) new)
 (define d (make-class (list ${family})
  (quote ((x #:init-value 2) (y #:init-value 3))) #:metaclass allocating-meta))') or { panic(err) }
		native_migration_expect(mut vm, '(change-class object d) (slot-ref object (quote y))
 (slot-set! prepared (quote x) 9)
 (list (eq? prepared previous) (slot-ref object (quote x))
  (slot-ref prepared (quote x)) (slot-exists? prepared (quote y))
  (slot-ref object (quote y)))', '(#t 1 9 #f 3)')
		copy := vm.lookup('prepared') or { panic(err) }
		if physical_owner == unsafe { nil } || object.goops_layout().allocation_owner != physical_owner
			|| copy.goops_layout().allocation_owner != physical_owner || object.goops_layout().migrating
			|| copy.goops_layout().migrating || copy.goops_copy_flag() || vm.active.len != 0 {
			panic('native copy exchange changed a physical owner or retained dynamic state')
		}
		owner.pop()
		owner.free()
	}
}

fn test_native_prepared_generic_children_use_public_views_and_invalidate_cache() {
	mut vm := new()
	native_migration_expect(mut vm, "(define allocating-meta (make-class (list <redefinable-class>) '()))
(define c (make-class (list <extended-generic>) '() #:metaclass allocating-meta))
(define object (make c #:extends '()))
(define child (make-extended-generic object))
(add-method! object (method ((v <number>)) 1))
(add-method! child (method ((v <integer>)) 3))
(define (selected g) ((method-procedure (car (compute-applicable-methods g (list 7)))) 7))
(define prepared #f) (define snapshots '())
(define-method (allocate-instance (class allocating-meta) args)
  (let ((copy (next-method))) (set! prepared copy) copy))
(define d (make-class (list <extended-generic>)
  (list (list 'policy #:allocation #:virtual #:init-value 0
    #:slot-ref (lambda (o) 0) #:slot-set! (lambda (copy value)
      (set! snapshots (list (selected copy)))
      (slot-set! copy 'extended-by '())
      (set! snapshots (append snapshots (list (selected copy))))
      (slot-set! copy 'extended-by (list child))
      (set! snapshots (append snapshots (list (selected copy)))))))
  #:metaclass allocating-meta))
(change-class object d)
(define before (list snapshots (selected object) (selected prepared) (prepared 3/2)))
(add-method! child (method ((v <fraction>)) 6))
(define after-child-edit (prepared 3/2))
(slot-set! prepared 'extended-by '())
(append before (list after-child-edit (selected prepared) (selected object)))
", '((3 1 3) 3 3 1 6 1 3)')
}

fn test_native_method_copy_fields_and_explicit_installation_are_independent() {
	mut vm := new()
	native_migration_expect(mut vm, "(define meta (make-class (list <redefinable-class>) '()))
(define c (make-class (list <method>) '((x #:init-value 1)) #:metaclass meta))
(define object (make c #:specializers (list <number>) #:procedure (lambda (v) 1)))
(define h (make-generic 'h)) (define prepared #f) (define previous #f) (define warm #f)
(define-method (allocate-instance (class meta) args)
  (let ((copy (next-method)))
    (initialize copy (list #:specializers (list <integer>) #:procedure (lambda (v) 99)))
    (add-method! h copy)
    (set! warm (h 7)) (set! prepared copy) copy))
(define-method (update-instance-for-different-class (old <object>) (new <object>))
  (set! previous old) new)
(define d (make-class (list <method>) '((x #:init-value 2) (y #:init-value 3)) #:metaclass meta))
(change-class object d)
(list warm (h 7) (h 2.5) ((method-procedure prepared) 7) ((method-procedure object) 7) (eq? prepared previous)
 (method-generic-function prepared) (eq? prepared (car (generic-function-methods h))))
", '(99 99 1 1 1 #t #f #t)')
}

fn test_native_method_previous_view_adopts_after_the_update_hook() {
	mut vm := new()
	native_migration_expect(mut vm, '(define allocating-meta (make-class (list <redefinable-class>) (quote ())))
(define c (make-class (list <method>) (quote ((x #:init-value 1))) #:metaclass allocating-meta))
(define object (make c #:specializers (list <integer>) #:procedure (lambda (v) v)))
(define prepared #f) (define previous #f)
(define-method (allocate-instance (class allocating-meta) args)
 (let ((copy (next-method))) (set! prepared copy) copy))
(define-method (update-instance-for-different-class (old <object>) (new <object>))
 (set! previous old) new)
(class-redefinition c (make-class (list <method>) (quote ((x #:init-value 2) (y #:init-value 3))) #:metaclass allocating-meta))
(define observed (slot-ref object (quote y)))
(define old prepared)
(define same (eq? old previous))
(define current-class (eq? (class-of old) c))
(slot-set! old (quote x) 9)
(list observed same current-class (slot-ref old (quote y))
 (slot-ref old (quote x)) (slot-ref object (quote x)))
', '(3 #t #t 3 9 1)')
}

fn test_native_slot_previous_view_adopts_after_the_update_hook() {
	mut vm := new()
	native_migration_expect(mut vm, '(define allocating-meta (make-class (list <redefinable-class>) (quote ())))
(define c (make-class (list <slot>) (quote ((x #:init-value 1))) #:metaclass allocating-meta))
(define object (make c #:name (quote value)))
(define prepared #f) (define previous #f)
(define-method (allocate-instance (class allocating-meta) args)
 (let ((copy (next-method))) (set! prepared copy) copy))
(define-method (update-instance-for-different-class (old <object>) (new <object>))
 (set! previous old) new)
(class-redefinition c (make-class (list <slot>) (quote ((x #:init-value 2) (y #:init-value 3))) #:metaclass allocating-meta))
(define observed (slot-ref object (quote y)))
(define old prepared)
(define same (eq? old previous))
(define current-class (eq? (class-of old) c))
(slot-set! old (quote x) 9)
(list observed same current-class (slot-ref old (quote y))
 (slot-ref old (quote x)) (slot-ref object (quote x)))
', '(3 #t #t 3 9 1)')
}

fn test_native_class_previous_view_adopts_after_the_update_hook() {
	mut vm := new()
	native_migration_expect(mut vm, '(define allocating-meta (make-class (list <redefinable-class>) (quote ())))
(define c (make-class (list <class>) (quote ((x #:init-value 1))) #:metaclass allocating-meta))
(define object (make-class (quote ()) (quote ((value #:init-value 42))) #:metaclass c))
(define prepared #f) (define previous #f)
(define-method (allocate-instance (class allocating-meta) args)
 (let ((copy (next-method))) (set! prepared copy) copy))
(define-method (update-instance-for-different-class (old <object>) (new <object>))
 (set! previous old) new)
(class-redefinition c (make-class (list <class>) (quote ((x #:init-value 2) (y #:init-value 3))) #:metaclass allocating-meta))
(define observed (slot-ref object (quote y)))
(define old prepared)
(define same (eq? old previous))
(define current-class (eq? (class-of old) c))
(slot-set! old (quote x) 9)
(list observed same current-class (slot-ref old (quote y))
 (slot-ref old (quote x)) (slot-ref object (quote x)))
', '(3 #t #t 3 9 1)')
	canonical := (vm.lookup('object') or { panic(err) }).goops_class_pointer()
	definition := (vm.eval('(class-slot-definition object (quote value))') or { panic(err) }).goops_slot_pointer()
	index := goops_slot_index(canonical, 'value')
	if index < 0 || voidptr(definition.class) != voidptr(canonical)
		|| voidptr(definition.slot) != unsafe { voidptr(&canonical.slots[index]) } {
		panic('adopting the copied class view retargeted another class canonical definition')
	}
}

fn test_native_generic_previous_view_adopts_after_the_update_hook() {
	mut vm := new()
	native_migration_expect(mut vm, '(define allocating-meta (make-class (list <redefinable-class>) (quote ())))
(define c (make-class (list <generic>) (quote ((x #:init-value 1))) #:metaclass allocating-meta))
(define object (make c))
(define prepared #f) (define previous #f)
(define-method (allocate-instance (class allocating-meta) args)
 (let ((copy (next-method))) (set! prepared copy) copy))
(define-method (update-instance-for-different-class (old <object>) (new <object>))
 (set! previous old) new)
(class-redefinition c (make-class (list <generic>) (quote ((x #:init-value 2) (y #:init-value 3))) #:metaclass allocating-meta))
(define observed (slot-ref object (quote y)))
(define old prepared)
(define same (eq? old previous))
(define current-class (eq? (class-of old) c))
(slot-set! old (quote x) 9)
(list observed same current-class (slot-ref old (quote y))
 (slot-ref old (quote x)) (slot-ref object (quote x)))
', '(3 #t #t 3 9 1)')
}

fn test_native_previous_class_view_stays_historical_inside_the_update_hook() {
	mut vm := new()
	native_migration_expect(mut vm, '(define allocating-meta (make-class (list <redefinable-class>) (quote ())))
(define c (make-class (list <class>) (quote ((x #:init-value 1))) #:metaclass allocating-meta))
(define object (make-class (quote ()) (quote ((value #:init-value 42))) #:metaclass c))
(define prepared #f) (define previous #f) (define inspected #f) (define seen #f)
(define-method (allocate-instance (class allocating-meta) args)
 (let ((copy (next-method))) (set! prepared copy) copy))
(define-method (update-instance-for-different-class (old <object>) (new <object>))
 (if (not inspected) (begin (set! inspected #t) (set! previous old)
   (set! seen (list (eq? (class-of old) c) (slot-exists? old (quote y)))))) new)
(class-redefinition c (make-class (list <class>) (quote ((x #:init-value 2) (y #:init-value 3))) #:metaclass allocating-meta))
(define observed (slot-ref object (quote y)))
(list observed seen (eq? (class-of previous) c))
', '(3 (#f #f) #t)')
}
