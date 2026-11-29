module scheme

import arena

fn role_expect(mut vm VM, source string, expected string) {
	value := vm.eval(source) or { panic('${err}: ${source}') }
	text := write(value) or { panic(err) }
	if text != expected { panic('expected ${expected}, got ${text}') }
}

fn test_cross_role_preserves_both_identities_fields_and_dispatch() {
	mut vm := new()
	role_expect(mut vm, "(define-class <plain> () (x #:init-value 19) #:metaclass <redefinable-class>)
(define-class <cm> (<method>) x #:metaclass <redefinable-class>)
(define p (make <plain>)) (define alias p) (define previous #f)
(define identities (make-eq-hashtable)) (hashtable-set! identities p 37)
(define-method (update-instance-for-different-class (old <plain>) (new <cm>))
 (set! previous old))
(change-class p <cm>)
(define g (make-generic))
(slot-set! p 'specializers (list <integer>))
(slot-set! p 'procedure (lambda (x) (+ x 10)))
(add-method! g p)
(list (eq? p alias) (eq? (class-of alias) <cm>) (slot-ref previous 'x)
 (slot-ref p 'x) (eq? p (car (generic-function-methods g))) (g 1)
 (hashtable-ref identities p #f))", '(#t #t 19 19 #t 11 37)')
	role_expect(mut vm, "(slot-set! previous 'x 89)
 (change-class alias <plain>)
 (list (slot-ref alias 'x) (slot-ref previous 'x) (eq? alias p)
       (eq? alias (car (generic-function-methods g))) (g 18)
       (hashtable-ref identities alias #f))", '(19 89 #t #t 28 37)')
	if _ := vm.eval("(g 'cold)") { panic('cold application accepted a non-method') }
	if _ := vm.eval('(method-specializers p)') { panic('method accessor accepted ordinary object') }
	role_expect(mut vm, "(change-class p <cm>)
 (slot-set! p 'specializers (list <integer>))
 (slot-set! p 'procedure (lambda (x) 77))
 (add-method! g p)
 (list (eq? p alias) (g 7) (slot-ref alias 'x))", '(#t 77 19)')
}

fn test_cross_role_applicable_instance_and_method_snapshot() {
	mut vm := new()
	role_expect(mut vm, "(define-class <m> (<method>) note #:metaclass <redefinable-class>)
 (define-class <app> (<applicable-struct>) note)
 (define m (make <m> #:specializers (list <number>) #:procedure (lambda (x) (+ 5 x))))
 (slot-set! m 'note 100)
 (define g (make-generic))
 (add-method! g m)
 (define-method (g (x <integer>)) (lambda () (next-method x)))
 (define next (g 12))
 (change-class m <app>)
 (slot-set! m 'procedure (lambda (x) (* 3 x)))
 (list (next) (procedure? m) (m 7) (slot-ref m 'note) (is-a? m <method>))", '(17 #t 21 100 #f)')
	value := vm.eval_alt('m(4)') or { panic(err) }
	if value.whole() != 12 { panic('Vile did not call the migrated instance') }
}

fn test_cross_role_redefinition_lazily_preserves_captured_identity() {
	mut vm := new()
	role_expect(mut vm, "(define-class <row> () (n #:init-value 4) #:metaclass <redefinable-class>)
 (define r (make <row>)) (define alias (lambda () r))
 (define-class <row> (<method>) n #:metaclass <redefinable-class>)
 (is-a? r <method>)", '#t')
	role_expect(mut vm, "(slot-set! r 'specializers (list <number>))
 (slot-set! r 'procedure (lambda (x) (+ x 8)))
 (define g (make-generic)) (add-method! g r)
 (list (g 42) (eq? r (alias)) (eq? r (car (generic-function-methods g))))", '(50 #t #t)')
	role_expect(mut vm, "(define-class <row> () n #:metaclass <redefinable-class>)
 (list (is-a? r <method>) (eq? (class-of r) <row>) (slot-ref (alias) 'n))", '(#f #t 4)')
}

fn test_cross_role_borrow_rejection_leaves_original_references_valid() {
	mut root := arena.new()
	root.push()
	mut vm := new()
	role_expect(mut vm, "(define-class <p> () (x #:init-value 8))
 (define-class <m> (<method>)) (define p (make <p>)) (slot-ref p 'x)", '8')
	mut child := arena.new()
	child.push()
	if _ := vm.eval('(change-class p <m>)') { panic('borrowed arena changed ancestor object') }
	child.pop()
	child.free()
	role_expect(mut vm, "(list (eq? (class-of p) <p>) (slot-ref p 'x))", '(#t 8)')
	object := vm.lookup('p')!
	physical_owner := v_arena_current()
	for class_name in ['<m>', '<p>'] {
		vm.eval('(change-class p ${class_name})')!
		if object.goops_layout().allocation_owner != physical_owner {
			panic('changing role lost the physical arena owner')
		}
	}
	root.pop()
	root.free()
}

fn test_native_clones_keep_source_bindings_and_construct_independent_classes() {
	mut vm := new()
	role_expect(mut vm, "(define m (method ((x <integer>)) (+ x 100)))
 (define g (make-generic)) (add-method! g m)
 (define cm (shallow-clone m)) (define cg (shallow-clone g))
 (define dm (deep-clone m))
 (list (eq? m cm) (eq? g (method-generic-function cm)) ((method-procedure cm) 1)
   (eq? g cg) (eq? m (car (generic-function-methods cg))) (cg 12)
   (eq? g (method-generic-function m)) (eq? g (method-generic-function dm))
   ((method-procedure dm) 0))", '(#f #t 101 #f #t 112 #t #f 100)')
	role_expect(mut vm, "(define-class <widget> () (value #:accessor get-value #:init-value 8))
 (define desc (class-slot-definition <widget> 'value))
 (define new-slot (shallow-clone desc))
 (define other (shallow-clone <widget>))
 (define old (make <widget>)) (define new (make other))
 (slot-set! new 'value 21)
 (list (eq? desc new-slot) (slot-definition-name new-slot)
   (eq? other <widget>) (eq? (car (class-precedence-list other)) other)
   (eq? desc (class-slot-definition other 'value)) (eq? (class-of new) other)
   (get-value old) (get-value new))", '(#f value #f #t #f #t 8 21)')
}

fn test_previous_cross_role_view_and_current_slots_survive_initializer_replay() {
	mut vm := new()
	role_expect(mut vm, "(define-class <base> () (x #:init-value 3))
 (define resume #f) (define old #f)
 (define-class <meta-method> (<method>) x
   (late #:init-form (call/cc (lambda (k) (set! resume k) 8))))
 (define o (make <base>))
 (define-method (update-instance-for-different-class (before <base>) (after <meta-method>))
   (set! old before))
 (change-class o <meta-method>)
 (list (slot-ref o 'late) (eq? <base> (class-of old)) (slot-ref old 'x))", '(8 #t 3)')
	vm.eval('(resume 21)') or { panic(err) }
	role_expect(mut vm, "(slot-set! o 'x 12)
 (list (slot-ref o 'late) (slot-ref old 'x) (slot-ref o 'x)
       (eq? <meta-method> (class-of o)))", '(21 3 12 #t)')
}

fn test_cross_role_exchange_releases_inline_roots_and_detaches_previous_view() {
	mut vm := new()
	role_expect(mut vm, "(define-class <p> () v)
 (define-class <m> (<method>))
 (define old #f)
 (define-method (update-instance-for-different-class (before <p>) (new <m>))
  (set! old before))
 (define p (make <p>)) (slot-set! p 'v (vector 19)) #t", '#t')
	value := vm.lookup('p') or { panic(err) }
	before := value.goops_instance_pointer()
	fields := before.fields
	if before.field_count != 1 || unsafe { fields[0] }.tag != .vector { panic('invalid original field') }
	role_expect(mut vm, "(change-class p <m>) (slot-ref old 'v)", '#(19)')
	previous := vm.lookup('old') or { panic(err) }
	if value.kind() != .goops_method || previous.kind() != .goops_instance
		|| eqv(value, previous) { panic('lost public identity or role') }
	if unsafe { fields[0] }.tag != .unspecified || !isnil(before.fields)
		|| voidptr(previous.goops_instance_pointer().fields) == voidptr(fields) {
		panic('previous view retained source storage')
	}
}

fn test_cross_role_previous_view_is_historical_inside_update_then_adopts() {
	mut vm := new()
	role_expect(mut vm, "(define meta (make-class (list <redefinable-class>) '()))
 (define a (make-class '() '((x #:init-value 4)) #:metaclass meta))
 (define r (make a)) (define seen #f) (define old #f)
 (define-method (update-instance-for-different-class (before <object>) (after <object>))
   (set! old before)
   (set! seen (list (eq? (class-of before) a) (is-a? before <method>))))
 (class-redefinition a (make-class (list <method>) '((x)) #:metaclass meta))
 (define current (class-of r)) (define previous old)
 (list (eq? current a) seen (eq? (class-of previous) a)
       (is-a? previous <method>) (slot-ref previous 'x))", '(#t (#f #f) #t #t 4)')
}

fn test_method_expression_can_change_class_while_retaining_its_identity() {
	mut vm := new()
	role_expect(mut vm, "(define m (method ((x <integer>)) (+ x 7)))
 (define alias m)
 (define-class <plain> () (text #:init-value 31))
 (change-class m <plain>)
 (list (eq? m alias) (eq? <plain> (class-of m)) (slot-ref alias 'text))", '(#t #t 31)')
}
