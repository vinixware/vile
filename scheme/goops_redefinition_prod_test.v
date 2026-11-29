module scheme

import arena

// Keep setup and verification outside assertions so -prod executes the oracle.
fn test_goops_production_redefinition_in_vile_mode_preserves_class_and_instance_identity() {
	mut vm := new()
	vm.eval('(define base (make-class (quote ()) (quote ()) #:metaclass <redefinable-class>))') or { panic(err) }
	value := vm.eval_alt('define-class(local_class, (base,), (x, #:init-value, 1))
 retained := local_class
 object := make(local_class)
 define-class(local_class, (base,), (added, #:init-value, 2), (x, #:init-value, 3))
 list(eq?(retained, local_class), eq?(class-of(object), retained),
      slot-ref(object, quote(x)), slot-ref(object, quote(added)))') or { panic(err) }
	actual := write(value) or { panic(err) }
	if actual != '(#t #t 1 2)' { panic('wrong Vile class migration: ${actual}') }
}

fn test_goops_production_current_layout_calls_keep_bounded_arena_usage_after_redefinition() {
	mut region := arena.new()
	region.push()
	mut vm := new_with_options(Options{ max_steps: 5000000 }) or { panic(err) }
	vm.eval('(define get-x (make-accessor))
 (define a (make-class (quote ())
   (list (list (quote x) #:init-value 2 #:accessor get-x)) #:metaclass <redefinable-class>))
 (define object (make a))
 (class-redefinition a (make-class (quote ())
   (list (quote (added #:init-value 3)) (list (quote x) #:init-value 5 #:accessor get-x))
   #:metaclass <redefinable-class>))
 (get-x object)
 (define (run n acc)
   (if (= n 0) acc (begin (class-of object) (run (- n 1) (+ acc (get-x object))))))
 (run 50 0)') or { panic(err) }
	vm.options = Options{ ...vm.options, max_frames: 6 }
	run := vm.lookup('run') or { panic(err) }
	args := [integer(50000), integer(0)]
	before := region.used()
	answer := vm.call(run, args) or { panic(err) }
	delta := region.used() - before
	if answer.whole() != 100000 { panic('wrong current-layout loop result') }
	if delta > 65536 { panic('current-layout calls allocated ${delta} bytes') }
	region.pop()
	region.free()
}

fn test_goops_production_initializer_replay_and_stale_target_rejection() {
	mut vm := new()
	vm.eval('(define a (make-class (quote ()) (quote ((x #:init-value 1))) #:metaclass <redefinable-class>))
 (define object (make a)) (define saved #f) (define escape #f) (define updates 0)
 (define-method (update-instance-for-different-class (old <object>) (new <object>))
   (set! updates (+ updates 1)) new)
 (class-redefinition a (make-class (quote ())
   (list (list (quote added) #:init-thunk
     (lambda () (call/cc (lambda (k) (set! saved k) (escape (quote escaped))))))
     (quote (x #:init-value 0))) #:metaclass <redefinable-class>))') or { panic(err) }
	left := vm.eval('(call/cc (lambda (out) (set! escape out) (slot-ref object (quote added))))') or { panic(err) }
	if (write(left) or { panic(err) }) != 'escaped' { panic('initializer did not escape') }
	saved := vm.lookup('saved') or { panic(err) }
	for value in [7, 8] {
		answer := vm.call(saved, [integer(value)]) or { panic(err) }
		if answer.whole() != value { panic('wrong initializer continuation result') }
		object := vm.lookup('object') or { panic(err) }.goops_instance_pointer()
		if object.migrating || object.layout_version != object.class.version {
			panic('initializer replay left an obsolete or active instance')
		}
	}
	values := vm.eval('(list (slot-ref object (quote x)) (slot-ref object (quote added)) updates)') or { panic(err) }
	if (write(values) or { panic(err) }) != '(1 8 1)' {
		panic('initializer replay replaced current storage')
	}
	vm.eval('(class-redefinition a (make-class (quote ()) (quote ((latest #:init-value 42)))
   #:metaclass <redefinable-class>))') or { panic(err) }
	if _ := vm.call(saved, [integer(9)]) {
		panic('accepted a stale migration continuation')
	} else {
		if err !is EvalError || !err.msg().contains('class changed') { panic(err) }
	}
	answer := vm.eval('(slot-ref object (quote latest))') or { panic(err) }
	if answer.whole() != 42 || vm.active.len != 0 { panic('stale migration left an unusable VM') }
}
