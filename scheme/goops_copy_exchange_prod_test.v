module scheme

import arena

fn copy_exchange_expect(mut vm VM, source string, expected string) {
	value := vm.eval(source) or { panic(err) }
	actual := write(value) or { panic(err) }
	if actual != expected { panic('expected ${expected}, got ${actual}') }
}

fn copy_exchange_setup(mut vm VM) {
	vm.eval('(define meta (make-class (list <redefinable-class>) (quote ())))
 (define a (make-class (quote ()) (quote ((x #:init-value 1))) #:metaclass meta))
 (define b (make-class (quote ()) (quote ((x #:init-value 2) (y #:init-value 3))) #:metaclass meta))
 (define object (make a)) (define prepared #f) (define previous #f)
 (define-method (allocate-instance (class meta) args)
  (let ((copy (next-method))) (set! prepared copy) copy))
 (define-method (update-instance-for-different-class (old <object>) (new <object>))
  (set! previous old) new)') or { panic(err) }
}

fn test_allocated_copy_becomes_the_independent_old_view() {
	mut vm := new()
	copy_exchange_setup(mut vm)
	copy_exchange_expect(mut vm, '(change-class object b)
 (define observations (list (eq? prepared previous) (eq? (class-of prepared) a)
  (slot-exists? prepared (quote y)) (slot-ref object (quote y))))
 (slot-set! prepared (quote x) 9)
 (append observations (list (slot-ref object (quote x))))', '(#t #t #f 3 1)')
}

fn test_copy_exchange_preserves_physical_owners_in_an_arena_and_vile_mode() {
	mut owner := arena.new()
	owner.push()
	mut vm := new()
	copy_exchange_setup(mut vm)
	object := (vm.lookup('object') or { panic(err) }).goops_instance_pointer()
	before_owner := object.physical_owner()
	before_fields := object.fields
	value := vm.eval_alt('change-class(object, b)
 observed := list(eq?(prepared, previous), eq?(class-of(prepared), a),
                  slot-exists?(prepared, quote(y)), slot-ref(object, quote(y)))
 slot-set!(prepared, quote(x), 9)
 list(observed, slot-ref(object, quote(x)))') or { panic(err) }
	if (write(value) or { panic(err) }) != '((#t #t #f 3) 1)' {
		panic('wrong Vile exchange result')
	}
	copy := (vm.lookup('prepared') or { panic(err) }).goops_instance_pointer()
	if before_owner == unsafe { nil } || object.physical_owner() != before_owner
		|| copy.physical_owner() != before_owner || !owner.owns(voidptr(object))
		|| !owner.owns(voidptr(copy)) || voidptr(copy.fields) != voidptr(before_fields)
		|| voidptr(object.fields) == voidptr(copy.fields) || object.field_count != 2
		|| copy.field_count != 1 || object.migrating || copy.migrating || vm.active.len != 0 {
		panic('logical exchange changed physical ownership or shared field storage')
	}
	owner.pop()
	owner.free()
}

fn test_foreign_domain_copy_is_rejected_before_publication_while_live() {
	mut vm := new()
	vm.eval('(define meta (make-class (list <redefinable-class>) (quote ())))
 (define a (make-class (quote ()) (quote ((x #:init-value 1))) #:metaclass meta))
 (define b (make-class (quote ()) (quote ((x #:init-value 2) (y #:init-value 3))) #:metaclass meta))
 (define object (make a))') or { panic(err) }
	object := (vm.lookup('object') or { panic(err) }).goops_instance_pointer()
	old_class := object.class
	old_fields := object.fields
	old_owner := object.physical_owner()
	mut child := arena.new()
	child.push()
	foreign := vm.eval('(allocate-instance b (quote ()))') or { panic(err) }
	child.pop()
	vm.define('foreign', foreign) or { panic(err) }
	vm.eval('(define-method (allocate-instance (class meta) args) foreign)') or { panic(err) }
	if _ := vm.eval('(change-class object b)') {
		panic('foreign allocation domain was published')
	} else {
		if !err.msg().contains('arena boundary') { panic(err) }
	}
	if voidptr(object.class) != voidptr(old_class) || voidptr(object.fields) != voidptr(old_fields)
		|| object.physical_owner() != old_owner || object.migrating || vm.active.len != 0 {
		panic('rejected copy changed the original allocation')
	}
	copy := foreign.goops_instance_pointer()
	if copy.physical_owner() == old_owner || !child.owns(voidptr(copy))
		|| !vm.goops_unbound(unsafe { copy.fields[0] }) {
		panic('rejected live foreign copy was mutated')
	}
	vm.define('foreign', boolean(false)) or { panic(err) }
	vm.eval('(define-method (allocate-instance (class meta) args) (next-method))') or { panic(err) }
	child.free()
	copy_exchange_expect(mut vm, '(change-class object b)
 (list (slot-ref object (quote x)) (slot-ref object (quote y)))', '(1 3)')
}

fn test_initializer_replay_writes_current_layout_without_aliasing_the_old_copy() {
	mut vm := new()
	vm.eval('(define meta (make-class (list <redefinable-class>) (quote ())))
 (define a (make-class (quote ()) (quote ((x #:init-value 1))) #:metaclass meta))
 (define object (make a)) (define prepared #f) (define previous #f)
 (define saved #f) (define escape #f) (define updates 0)
 (define-method (allocate-instance (class meta) args)
  (let ((copy (next-method))) (set! prepared copy) copy))
 (define-method (update-instance-for-different-class (old <object>) (new <object>))
  (set! previous old) (set! updates (+ updates 1)) new)
 (class-redefinition a (make-class (quote ())
  (list (list (quote added) #:init-thunk
   (lambda () (call/cc (lambda (k) (set! saved k) (escape (quote paused))))))
   (quote (x #:init-value 2))) #:metaclass meta))') or { panic(err) }
	copy_exchange_expect(mut vm, '(call/cc (lambda (out) (set! escape out)
 (slot-ref object (quote added))))', 'paused')
	copy_exchange_expect(mut vm, '(saved 7)', '7')
	copy_exchange_expect(mut vm, '(define old-view prepared) (slot-set! old-view (quote x) 9)
 (list (eq? old-view previous) (slot-ref object (quote x)))', '(#t 1)')
	copy_exchange_expect(mut vm, '(saved 8)', '8')
	copy_exchange_expect(mut vm, '(list (slot-ref object (quote x)) (slot-ref object (quote added))
 (slot-ref old-view (quote x)) updates)', '(1 8 9 1)')
	vm.eval('(class-redefinition a (make-class (quote ()) (quote ((latest #:init-value 42)))
 #:metaclass meta))') or { panic(err) }
	if _ := vm.eval('(saved 99)') {
		panic('stale copy continuation was accepted')
	} else {
		if !err.msg().contains('class changed') { panic(err) }
	}
	copy_exchange_expect(mut vm, '(list (slot-ref object (quote latest))
 (slot-ref old-view (quote x)))', '(42 9)')
	if vm.active.len != 0 { panic('exchange continuation retained an evaluator') }
}

fn test_suspended_allocator_rejects_changed_source_or_target_before_binding() {
	for changed in ['a', 'b'] {
		mut vm := new()
		vm.eval('(define meta (make-class (list <redefinable-class>) (quote ())))
 (define a (make-class (quote ()) (quote ((x #:init-value 1))) #:metaclass meta))
 (define b (make-class (quote ()) (quote ((x #:init-value 2) (y #:init-value 3))) #:metaclass meta))
 (define object (make a)) (define saved #f) (define escape #f) (define pause #t)
 (define-method (allocate-instance (class meta) args)
  (let ((copy (next-method)))
   (if pause (call/cc (lambda (k) (set! saved k) (escape (quote paused))))) copy))') or { panic(err) }
		object := (vm.lookup('object') or { panic(err) }).goops_instance_pointer()
		fields := object.fields
		owner := object.physical_owner()
		copy_exchange_expect(mut vm, '(call/cc (lambda (out) (set! escape out)
 (change-class object b)))', 'paused')
		vm.eval('(class-redefinition ${changed} (make-class (quote ())
 (quote ((x #:init-value 99) (y #:init-value 3) (newest #:init-value 42)))
 #:metaclass meta)) (set! pause #f)') or { panic(err) }
		if _ := vm.eval('(saved 7)') {
			panic('allocator continuation accepted a changed class')
		} else {
			if !err.msg().contains('class changed') { panic(err) }
		}
		if voidptr(object.fields) != voidptr(fields) || object.field_count != 1
			|| object.physical_owner() != owner || object.migrating || vm.active.len != 0 {
			panic('rejected allocator continuation published storage or changed ownership')
		}
		vm.eval('(define-method (allocate-instance (class meta) args) (next-method))') or { panic(err) }
		expected := if changed == 'b' { '(1 3 #t)' } else { '(1 3 #f)' }
		copy_exchange_expect(mut vm, '(change-class object b)
 (list (slot-ref object (quote x)) (slot-ref object (quote y))
  (slot-exists? object (quote newest)))', expected)
	}
}
