module scheme

import arena

fn test_long_lived_goops_metadata_rejects_short_lived_class_and_slot_references() {
	mut vm := new()
	vm.eval("(define parent (make-class '() '((x)))) (define slot (class-slot-definition parent 'x))
 (define getter (compute-getter-method parent slot))
 (define installed (make <method> #:specializers (cons parent <top>) #:procedure (lambda args 42)))
 (define g (make-generic 'g)) (add-method! g installed)
 (define before (list (class-direct-supers parent) (class-precedence-list parent)
   (class-direct-slots parent) (slot-ref parent 'redefined) (method-specializers installed)))") or { panic(err) }
	mut short := arena.new()
	short.push()
	child := vm.eval("(make-class '() '((y)))") or { panic(err) }
	short.pop()
	for body in [
		"(make-class (list child) '())",
		"(make-class '() (list (class-slot-definition child 'y)))",
		"(slot-set! parent 'direct-supers (list <object> child))",
		"(slot-set! parent 'cpl (list parent child))",
		"(slot-set! parent 'redefined child)",
		"(make <method> #:specializers (list child))",
		"(make <method> #:specializers (cons parent child))",
		"(method ((x child)) x)",
		"(slot-set! installed 'specializers (list parent child))",
		"(slot-set! installed 'specializers (cons parent child))",
		"(compute-getter-method child slot)",
		"(compute-setter-method parent (class-slot-definition child 'y))",
		"(slot-set! getter 'slot-definition (class-slot-definition child 'y))",
		"(slot-set! parent 'direct-slots (list slot (class-slot-definition child 'y)))",
	] {
		operation := vm.eval('(lambda (child) ' + body + ')') or { panic(err) }
		if _ := vm.call(operation, [child]) {
			panic('metadata publication accepted a shorter-lived reference in ${body}')
		} else {
			if !err.msg().contains('arena boundary') { panic('${body}: ${err}') }
		}
	}
	short.free()
	result := vm.eval("(and (equal? before
 (list (class-direct-supers parent) (class-precedence-list parent)
       (class-direct-slots parent) (slot-ref parent 'redefined) (method-specializers installed)))
 (eq? (slot-ref getter 'slot-definition) slot) (= (g (make parent)) 42))") or { panic(err) }
	if !result.is_true() { panic('failed publication changed existing metadata or dispatch') }
}

fn test_method_specializers_copy_the_borrowed_list_spine_and_keep_class_identity() {
	mut vm := new()
	proc := vm.eval("(lambda (classes) (make <method> #:specializers classes))") or { panic(err) }
	top := vm.lookup('<top>') or { panic(err) }
	integer_class := vm.lookup('<integer>') or { panic(err) }
	mut child := arena.new()
	child.push()
	input := cons(integer_class, top)
	child.pop()
	method := vm.call(proc, [input]) or { panic(err) }
	child.free()
	read := vm.lookup('method-specializers') or { panic(err) }
	tuple := vm.call(read, [method]) or { panic(err) }
	if tuple.tag != .pair || !eqv(tuple.pair_pointer().car, integer_class)
		|| !eqv(tuple.pair_pointer().cdr, top) {
		panic('method lost its valid specializers when the input list expired')
	}
}

fn test_goops_class_and_method_references_keep_valid_owners_and_weak_backlinks() {
	mut root := arena.new()
	root.push()
	mut vm := new()
	parent := vm.eval("(make-class '() '((x)))") or { panic(err) }
	edit := vm.eval("(lambda (parent)
 (let* ((local (make-class (list parent) '()))
        (m (make <method> #:specializers (cons local parent)))
        (d (class-slot-definition parent 'x))
        (getter (compute-getter-method local d)))
   (slot-set! local 'redefined parent)
   (slot-set! m 'specializers (cons parent local))
   (and (eq? parent (car (class-direct-supers local)))
        (memq parent (class-precedence-list local))
        (eq? (slot-ref local 'redefined) parent)
        (eq? local (car (method-specializers getter)))
        (eq? parent (car (method-specializers m)))
        (eq? local (cdr (method-specializers m))))))") or { panic(err) }
	root.pop()
	mut child := arena.new()
	child.push()
	value := vm.call(edit, [parent]) or { panic(err) }
	if !value.is_true() { panic('valid current-arena or VM-root reference lost its identity') }
	child.pop()
	root.push()
	subclasses := vm.lookup('class-direct-subclasses') or { panic(err) }
	live := vm.call(subclasses, [parent]) or { panic(err) }
	if (live.list_length() or { panic(err) }) != 1 { panic('live weak subclass was hidden') }
	root.pop()
	child.free()
	root.push()
	after := vm.call(subclasses, [parent]) or { panic(err) }
	if (after.list_length() or { panic(err) }) != 0 { panic('expired weak subclass remained visible') }
	root.pop()
	root.free()
}

fn test_inherited_class_slot_cell_respects_the_destination_arena() {
	mut root := arena.new()
	root.push()
	mut vm := new()
	holder := vm.eval("(define holder (make-class '() '((x #:allocation #:class #:init-value 11))))
 (class-slot-definition holder 'x)") or { panic(err) }
	owned_cell := holder.goops_slot_pointer().slot.shared
	compute := vm.lookup('compute-get-n-set') or { panic(err) }
	make_child := vm.eval("(lambda () (let ((base (make-class '() '((x #:allocation #:class #:init-value 71)))))
 (make-class (list base) '())))") or { panic(err) }
	valid := vm.eval("(lambda () (let* ((derived (make-class (list holder) '()))
 (local (make-class '() '((x #:allocation #:class #:init-value 32))))
 (access (compute-get-n-set derived (class-slot-definition local 'x))))
 (let ((obj (make local)))
  ((cadr access) obj 19)
  (class-slot-ref holder 'x))))") or { panic(err) }
	root.pop()

	mut child := arena.new()
	child.push()
	borrowed := vm.call(make_child, []) or { panic(err) }
	inherited := vm.call(valid, []) or { panic(err) }
	if inherited.as_integer() or { panic(err) } != 19 { panic('inherited writes did not reach the VM-root cell') }
	child.pop()

	root.push()
	if _ := vm.call(compute, [borrowed, holder]) {
		panic('root slot accepted a shared cell from the child arena')
	} else {
		if !err.msg().contains('arena boundary') { panic(err) }
	}
	if voidptr(holder.goops_slot_pointer().slot.shared) != voidptr(owned_cell) {
		panic('failed inheritance replaced the original shared cell')
	}
	child.free()
	result := vm.eval("(slot-ref (make holder) 'x)") or { panic(err) }
	if result.as_integer() or { panic(err) } != 19 { panic('failed inheritance changed the root slot') }
	root.pop()
	root.free()
}
