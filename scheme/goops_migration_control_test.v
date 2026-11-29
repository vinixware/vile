module scheme

import arena
import context

fn migration_text(mut vm VM, source string) string {
	return write(vm.eval(source) or { panic('${source}: ${err.msg()}') }) or { panic(err) }
}

fn assert_migration_idle(vm &VM, name string) {
	object := vm.lookup(name) or { panic(err) }.goops_instance_pointer()
	assert !object.migrating
	assert isnil(object.class.live_class)
	assert vm.active.len == 0
}

fn test_goops_lazy_migration_skips_intermediate_versions_and_preserves_unbound_slots() {
	mut vm := new()
	vm.eval('(define initialized 0)
 (define a (make-class (quote ()) (quote ((x #:init-value 1) unbound))
   #:name (quote a) #:metaclass <redefinable-class>))
 (define object (make a)) (slot-set! object (quote x) 9)
 (class-redefinition a (make-class (quote ())
   (list (list (quote unused) #:init-thunk (lambda () (set! initialized 100) 2)))
   #:metaclass <redefinable-class>))
 (class-redefinition a (make-class (quote ())
   (list (list (quote added) #:init-thunk (lambda () (set! initialized (+ initialized 1)) 3))
         (quote (x #:init-value 4)) (quote unbound)) #:metaclass <redefinable-class>))') or { panic(err) }
	object := vm.lookup('object') or { panic(err) }.goops_instance_pointer()
	assert object.layout_version != object.class.version
	assert migration_text(mut vm, '(list object object) initialized') == '0'
	assert object.layout_version != object.class.version
	assert migration_text(mut vm, '(list (slot-exists? object (quote added))
   (slot-ref object (quote x)) (slot-ref object (quote added))
   (slot-bound? object (quote unbound)) initialized)') == '(#t 9 3 #f 1)'
	assert_migration_idle(vm, 'object')
}

fn test_goops_migration_hooks_observe_old_layout_then_committed_identity_on_the_same_machine() {
	mut vm := new()
	assert migration_text(mut vm, '(define tracked
   (make-class (list <redefinable-class>) (quote ()) #:name (quote tracked)))
 (define a (make-class (quote ()) (quote ((x #:init-value 1) (gone #:init-value 3)))
   #:name (quote a) #:metaclass tracked))
 (define object (make a)) (slot-set! object (quote x) 10)
 (define observed (quote ()))
 (define-method (change-class (instance <object>) (target tracked))
   (set! observed (cons (list (quote before) (eq? (class-of instance) a)
     (slot-exists? instance (quote added)) (slot-ref instance (quote x))) observed))
   (let ((result (next-method)))
     (set! observed (cons (list (quote after) (eq? (class-of instance) a)
       (slot-ref instance (quote added)) (slot-ref instance (quote x))) observed)) result))
 (define-method (update-instance-for-different-class (previous <object>) (current <object>))
   (set! observed (cons (list (quote update) (eq? (class-of previous) a)
     (eq? (class-of current) a) (slot-ref previous (quote gone))
     (slot-ref current (quote added))) observed)) current)
 (class-redefinition a (make-class (quote ()) (quote ((added #:init-value 2) (x #:init-value 9)))
   #:name (quote a) #:metaclass tracked))
 (list (slot-ref object (quote added)) (reverse observed))') ==
		'(2 ((before #f #f 10) (update #f #t 3 2) (after #t 2 10)))'
	assert_migration_idle(vm, 'object')
}

fn test_goops_migration_initializer_escape_and_multishot_replay_never_swap_old_storage_back() {
	mut vm := new()
	vm.eval('(define a (make-class (quote ()) (quote ((x #:init-value 1)))
   #:name (quote a) #:metaclass <redefinable-class>))
 (define object (make a)) (define saved #f) (define escape #f) (define updates 0)
 (define-method (update-instance-for-different-class (old <object>) (new <object>))
   (set! updates (+ updates 1)) new)
 (class-redefinition a (make-class (quote ())
   (list (list (quote added) #:init-thunk
     (lambda () (call/cc (lambda (k) (set! saved k) (escape (quote escaped))))))
     (quote (x #:init-value 2))) #:name (quote a) #:metaclass <redefinable-class>))') or { panic(err) }
	assert migration_text(mut vm, '(call/cc (lambda (out) (set! escape out)
   (slot-ref object (quote added))))') == 'escaped'
	assert_migration_idle(vm, 'object')
	object := vm.lookup('object') or { panic(err) }.goops_instance_pointer()
	assert object.layout_version != object.class.version
	gc_collect()
	assert migration_text(mut vm, '(saved 7)') == '7'
	assert_migration_idle(vm, 'object')
	assert migration_text(mut vm, '(list (slot-ref object (quote x)) updates)') == '(1 1)'
	assert migration_text(mut vm, '(saved 8)') == '8'
	assert_migration_idle(vm, 'object')
	assert migration_text(mut vm, '(list (slot-ref object (quote x))
   (slot-ref object (quote added)) updates)') == '(1 8 1)'
}

fn test_goops_migration_errors_before_and_after_commit_leave_a_reusable_vm() {
	mut vm := new()
	vm.eval('(define fail #t)
 (define a (make-class (quote ()) (quote ((x #:init-value 1))) #:metaclass <redefinable-class>))
 (define object (make a))
 (class-redefinition a (make-class (quote ())
   (list (list (quote added) #:init-thunk (lambda () (if fail (car 0) 42))))
   #:metaclass <redefinable-class>))') or { panic(err) }
	if _ := vm.eval('(class-of object)') {
		panic('migration initializer failure was ignored')
	} else {
		assert err is EvalError
	}
	assert_migration_idle(vm, 'object')
	assert migration_text(mut vm, '(set! fail #f) (slot-ref object (quote added))') == '42'
	vm.eval('(define-method (update-instance-for-different-class (old <object>) (new <object>)) (car 0))
 (class-redefinition a (make-class (quote ()) (quote ((added #:init-value 9) (more #:init-value 3)))
   #:metaclass <redefinable-class>))') or { panic(err) }
	if _ := vm.eval('(slot-ref object (quote more))') {
		panic('migration update failure was ignored')
	} else {
		assert err is EvalError
	}
	assert_migration_idle(vm, 'object')
	assert migration_text(mut vm, '(list (slot-ref object (quote added))
   (slot-ref object (quote more)))') == '(42 3)'
}

fn test_goops_migration_cancellation_and_step_limits_restore_the_layout_guard() {
	mut vm := new()
	mut background := context.background()
	mut ctx, cancel := context.with_cancel(mut background)
	defer { cancel() }
	vm.register('stop-migration', fn [cancel] (mut _vm VM, _args []Value) !Value {
		cancel()
		return integer(7)
	}) or { panic(err) }
	vm.eval('(define a (make-class (quote ()) (quote ()) #:metaclass <redefinable-class>))
 (define object (make a))
 (class-redefinition a (make-class (quote ())
   (list (list (quote added) #:init-thunk (lambda () (stop-migration))))
   #:metaclass <redefinable-class>))') or { panic(err) }
	if _ := vm.with_context(mut ctx, fn (mut vm VM) !Value { return vm.eval('(class-of object)') }) {
		panic('migration ignored host cancellation')
	} else {
		assert err is CancellationRequest
	}
	assert_migration_idle(vm, 'object')
	assert isnil(vm.system.evaluation)
	assert migration_text(mut vm, '(slot-ref object (quote added))') == '7'
	vm.eval('(define slow #t)
 (class-redefinition a (make-class (quote ())
   (list (list (quote added) #:init-value 0)
         (list (quote limited) #:init-thunk (lambda () (if slow (let loop () (loop)) 42))))
   #:metaclass <redefinable-class>))') or { panic(err) }
	previous := vm.options
	vm.options = Options{ ...previous, max_steps: 5000 }
	if _ := vm.eval('(class-of object)') {
		panic('migration ignored the step limit')
	} else {
		assert err is EvalError
		assert err.msg().contains('step limit')
	}
	assert_migration_idle(vm, 'object')
	vm.options = previous
	assert migration_text(mut vm, '(set! slow #f) (list (slot-ref object (quote added))
   (slot-ref object (quote limited)))') == '(7 42)'
}

fn test_goops_migration_rejects_cross_arena_mutation_without_dangling_layouts() {
	mut vm := new()
	vm.eval('(define a (make-class (quote ()) (quote ((x #:init-value 1))) #:metaclass <redefinable-class>))
 (define object (make a))
 (class-redefinition a (make-class (quote ()) (quote ((x #:init-value 2) (added #:init-value 3)))
   #:metaclass <redefinable-class>))') or { panic(err) }
	mut temporary := arena.new()
	temporary.push()
	if _ := vm.eval('(class-of object)') {
		panic('borrowed arena mutated a persistent instance')
	} else {
		assert err is EvalError
		assert err.msg().contains('arena boundary')
	}
	temporary.pop()
	temporary.free()
	assert_migration_idle(vm, 'object')
	assert migration_text(mut vm, '(slot-ref object (quote added))') == '3'
}

fn test_goops_suspended_migration_rejects_a_changed_target_and_can_restart() {
	mut vm := new()
	vm.eval('(define a (make-class (quote ()) (quote ()) #:metaclass <redefinable-class>))
 (define object (make a)) (define saved #f) (define escape #f)
 (class-redefinition a (make-class (quote ())
   (list (list (quote added) #:init-thunk
     (lambda () (call/cc (lambda (k) (set! saved k) (escape 0))))))
   #:metaclass <redefinable-class>))') or { panic(err) }
	assert migration_text(mut vm, '(call/cc (lambda (out) (set! escape out) (class-of object)))') == '0'
	vm.eval('(class-redefinition a (make-class (quote ()) (quote ((latest #:init-value 42)))
   #:metaclass <redefinable-class>))') or { panic(err) }
	if _ := vm.eval('(saved 7)') {
		panic('resumed migration into a superseded target layout')
	} else {
		assert err is EvalError
		assert err.msg().contains('class changed')
	}
	assert_migration_idle(vm, 'object')
	assert migration_text(mut vm, '(slot-ref object (quote latest))') == '42'
}

fn migration_native_before(mut vm VM, _args []Value) !Value {
	vm.eval('(set! observed (cons (list (quote before)
   (eq? (class-of object) a) (slot-exists? object (quote added))
   (slot-ref object (quote x))) observed))
 (slot-set! object (quote x) 77)')!
	return integer(7)
}

fn migration_native_after(mut vm VM, _args []Value) !Value {
	vm.eval('(set! observed (cons (list (quote after) (eq? (class-of object) a)
   (slot-ref object (quote added)) (slot-ref object (quote x))) observed))
 (slot-set! object (quote added) 8)')!
	return unspecified()
}

fn test_goops_native_reentry_reads_and_mutates_the_coherent_active_migration_layout() {
	mut vm := new()
	vm.register('native-before', migration_native_before) or { panic(err) }
	vm.register('native-after', migration_native_after) or { panic(err) }
	assert migration_text(mut vm, '(define observed (quote ()))
 (define a (make-class (quote ()) (quote ((x #:init-value 1))) #:metaclass <redefinable-class>))
 (define object (make a))
 (define-method (update-instance-for-different-class (old <object>) (new <object>))
   (native-after) new)
 (class-redefinition a (make-class (quote ())
   (list (list (quote added) #:init-thunk (lambda () (native-before))) (quote (x #:init-value 2)))
   #:metaclass <redefinable-class>))
 (list (slot-ref object (quote added)) (reverse observed))') ==
		'(8 ((before #f #f 1) (after #t 7 77)))'
	assert_migration_idle(vm, 'object')
}

fn migration_native_redefine(mut vm VM, _args []Value) !Value {
	return vm.eval('(class-redefinition a (make-class (quote ())
   (quote ((latest #:init-value 42) (x #:init-value 0) (added #:init-value 0)))
   #:metaclass <redefinable-class>))
 (set! observed (list (eq? (class-of object) a)
   (slot-exists? object (quote latest)) (slot-ref object (quote added))))
 (slot-set! object (quote x) 99)')
}

fn test_goops_redefinition_from_native_update_hook_pins_storage_until_the_outer_scope_exits() {
	mut vm := new()
	vm.register('native-redefine', migration_native_redefine) or { panic(err) }
	assert migration_text(mut vm, '(define observed #f) (define once #t) (define updates 0)
 (define a (make-class (quote ()) (quote ((x #:init-value 1))) #:metaclass <redefinable-class>))
 (define object (make a))
 (define-method (update-instance-for-different-class (old <object>) (new <object>))
   (set! updates (+ updates 1))
   (if once (begin (set! once #f) (native-redefine))) new)
 (class-redefinition a (make-class (quote ()) (quote ((added #:init-value 7) (x #:init-value 0)))
   #:metaclass <redefinable-class>))
 (list (slot-ref object (quote added)) (slot-ref object (quote x))
   (slot-ref object (quote latest)) observed updates)') == '(7 99 42 (#f #f 7) 2)'
	assert_migration_idle(vm, 'object')
}

fn test_goops_custom_migration_that_does_not_update_reports_a_typed_error_without_retrying_forever() {
	mut vm := new()
	vm.eval('(define tracked (make-class (list <redefinable-class>) (quote ())))
 (define a (make-class (quote ()) (quote ()) #:metaclass tracked))
 (define object (make a))
 (define-method (change-class (object <object>) (target tracked)) object)
 (class-redefinition a (make-class (quote ()) (quote ((added #:init-value 42))) #:metaclass tracked))') or { panic(err) }
	if _ := vm.eval('(class-of object)') {
		panic('ignored an obsolete instance left by change-class')
	} else {
		assert err is EvalError
		assert err.msg().contains('did not update')
	}
	assert_migration_idle(vm, 'object')
	assert migration_text(mut vm, '(define-method (change-class (object <object>) (target tracked)) (next-method))
 (slot-ref object (quote added))') == '42'
}

fn test_goops_redefinition_preflights_live_descendants_in_other_arenas() {
	mut vm := new()
	vm.eval('(define a (make-class (quote ()) (quote ((x #:init-value 1))) #:metaclass <redefinable-class>))
 (define fresh (make-class (quote ()) (quote ((added #:init-value 42))) #:metaclass <redefinable-class>))') or { panic(err) }
	class := vm.lookup('a') or { panic(err) }.goops_class_pointer()
	version := class.version
	mut temporary := arena.new()
	temporary.push()
	child := vm.eval('(make-class (list a) (quote ()))') or { panic(err) }
	if child.tag != .goops_class { panic('missing temporary subclass') }
	temporary.pop()
	if _ := vm.eval('(class-redefinition a fresh)') {
		panic('redefined a persistent class with a live foreign-arena descendant')
	} else {
		assert err is EvalError
		assert err.msg().contains('arena boundary')
	}
	assert class.version == version
	temporary.free()
	assert migration_text(mut vm, '(class-redefinition a fresh)
   (slot-ref (make a) (quote added))') == '42'
	assert vm.active.len == 0
}

fn test_goops_virtual_slot_migration_callbacks_capture_and_resume_on_the_same_machine() {
	mut vm := new()
	vm.eval('(define old-cell (list 12)) (define new-cell (list 99))
 (define saved #f) (define seen #f)
 (define a (make-class (quote ())
   (list (list (quote value) #:allocation #:virtual
     #:slot-ref (lambda (o)
       (set! seen (class-of o))
       (call/cc (lambda (k) (set! saved k) (car old-cell))))
     #:slot-set! (lambda (o value) (set-car! old-cell value))))
   #:metaclass <redefinable-class>))
 (define object (make a))
 (class-redefinition a (make-class (quote ())
   (list (quote (added #:init-value 3))
         (list (quote value) #:allocation #:virtual
           #:slot-ref (lambda (o) (car new-cell))
           #:slot-set! (lambda (o value) (set-car! new-cell value))))
   #:metaclass <redefinable-class>))') or { panic(err) }
	assert migration_text(mut vm, '(slot-ref object (quote value))') == '12'
	assert migration_text(mut vm, '(list (eq? seen a) (slot-ref object (quote added)))') == '(#f 3)'
	assert migration_text(mut vm, '(saved 88)') == '88'
	assert_migration_idle(vm, 'object')
	assert migration_text(mut vm, '(list (car old-cell) (car new-cell)
   (slot-ref object (quote value)) (slot-ref object (quote added)))') == '(12 88 88 3)'
}

fn test_goops_migration_rejects_multiple_initializer_values_before_committing() {
	mut vm := new()
	vm.eval('(define fail #t)
 (define a (make-class (quote ()) (quote ((x #:init-value 1))) #:metaclass <redefinable-class>))
 (define object (make a))
 (class-redefinition a (make-class (quote ())
   (list (list (quote added) #:init-thunk (lambda () (if fail (values 1 2) 42))))
   #:metaclass <redefinable-class>))') or { panic(err) }
	if _ := vm.eval('(slot-ref object (quote added))') {
		panic('migration accepted multiple initializer values')
	} else {
		assert err is EvalError
		assert err.msg().contains('one value')
	}
	assert_migration_idle(vm, 'object')
	object := vm.lookup('object') or { panic(err) }.goops_instance_pointer()
	assert object.layout_version != object.class.version
	assert migration_text(mut vm, '(set! fail #f) (slot-ref object (quote added))') == '42'
}

fn test_goops_descendant_constructor_failure_preserves_valid_layouts_and_can_be_retried() {
	mut vm := new()
	vm.eval('(define tracked (make-class (list <redefinable-class>) (quote ())))
 (define fail-child #f)
 (define-method (initialize (class tracked) args)
   (if (and fail-child (eq? (get-keyword #:name args #f) (quote b)))
       (car 0) (next-method)))
 (define a (make-class (quote ()) (quote ((x #:init-value 1))) #:name (quote a) #:metaclass tracked))
 (define b (make-class (list a) (quote ((own #:init-value 3))) #:name (quote b)))
 (define retained b) (define object (make b))
 (set! fail-child #t)') or { panic(err) }
	if _ := vm.eval('(class-redefinition a (make-class (quote ())
   (quote ((added #:init-value 2))) #:name (quote a) #:metaclass tracked))') {
		panic('descendant constructor failure was ignored')
	} else {
		assert err is EvalError
	}
	assert_migration_idle(vm, 'object')
	// As with ordinary Scheme effects, the completed parent redefinition is
	// retained. The unchanged child still owns its valid previous field layout.
	assert migration_text(mut vm, '(list (if (class-slot-definition a (quote added)) #t #f)
   (slot-exists? object (quote added)) (slot-ref object (quote x)))') == '(#t #f 1)'
	assert migration_text(mut vm, '(set! fail-child #f)
 (class-redefinition a (make-class (quote ())
   (quote ((added #:init-value 2) (latest #:init-value 4))) #:name (quote a) #:metaclass tracked))
 (list (eq? retained b) (slot-ref object (quote added))
   (slot-ref object (quote own)) (slot-ref object (quote latest)))') == '(#t 2 3 4)'
}
