module scheme

fn extended_text(mut vm VM, source string) string {
	return write(vm.eval(source) or { panic('${source}: ${err.msg()}') }) or { panic(err) }
}

fn test_extended_generic_calls_inherited_methods_and_observes_parent_updates() {
	mut vm := new()
	assert extended_text(mut vm, '(define-method (parent (x <number>)) (quote old))
 (define extended (make-extended-generic (list parent) (quote extended)))
 (extended 42)') == 'old'
	assert extended_text(mut vm, '(define-method (parent (x <number>)) (quote new))
 (extended 42)') == 'new'
	assert extended_text(mut vm, '(define-method (extended (x <integer>)) (quote local))
 (list (extended 42) (extended 1/2) (parent 42))') == '(local new local)'
	alt := vm.eval_alt('extended(42)') or { panic(err) }
	assert write(alt) or { panic(err) } == 'local'
}

fn test_extended_generic_next_method_uses_the_same_inherited_snapshot() {
	mut vm := new()
	assert extended_text(mut vm, '(define-method (parent (x <number>)) (list (quote old)))
 (define extended (make-extended-generic (list parent)))
 (define saved #f)
 (define-method (extended (x <integer>))
   (set! saved next-method)
   (cons (quote integer) (next-method)))
 (extended 42)') == '(integer old)'
	assert extended_text(mut vm, '(define-method (parent (x <number>)) (list (quote new)))
 (list (saved) (extended 42) (extended 1/2))') == '((old) (integer new) (new))'
}

fn test_extended_generic_next_method_forwards_replacement_arguments() {
	mut vm := new()
	assert extended_text(mut vm, '(define-method (parent (x <number>)) x)
 (define extended (make-extended-generic (list parent)))
 (define-method (extended (x <integer>)) (next-method (+ x 1/2)))
 (extended 4)') == '9/2'
}

fn test_extended_generic_equal_specializers_have_one_consistent_order() {
	mut vm := new()
	assert extended_text(mut vm, '(define-method (left (x <number>)) (list (quote left)))
 (define-method (right (x <number>)) (cons (quote right) (next-method)))
 (define extended (make-extended-generic (list left right)))
 (define-method (extended (x <integer>)) (cons (quote local) (next-method)))
 (extended 42)') == '(local right left)'
	assert extended_text(mut vm, '(define args (list 42))
 (define selected (find-method extended args))
 (define sorted (sort-applicable-methods extended
                  (compute-applicable-methods extended args) args))
 (list (eq? selected (car sorted))
       (length (generic-function-methods extended))
       (apply-generic extended args))') == '(#t 3 (local right left))'
}

fn test_extended_generic_diamond_visits_shared_parent_methods_once() {
	mut vm := new()
	assert extended_text(mut vm, '(define-method (parent (x <number>)) (list (quote parent)))
 (define left (make-extended-generic (list parent)))
 (define right (make-extended-generic (list parent)))
 (define diamond (make-extended-generic (list left right)))
 (define-method (diamond (x <integer>)) (cons (quote leaf) (next-method)))
 (list (diamond 42)
       (length (compute-applicable-methods diamond (list 42)))
       (length (generic-function-methods diamond)))') == '((leaf parent) 2 2)'
}

fn test_extended_generic_cycles_fail_without_poisoning_later_calls() {
	mut vm := new()
	vm.eval('(define a (make-extended-generic (list)))
 (define b (make-extended-generic (list a)))
 (slot-set! a (quote extends) (list b))') or { panic(err) }
	for source in ['(a 42)', '(compute-applicable-methods a (list 42))', '(generic-function-methods a)'] {
		if _ := vm.eval(source) {
			panic('accepted cyclic generic graph: ${source}')
		} else {
			assert err.msg().contains('cyclic extended generic'), err.msg()
		}
	}
	assert extended_text(mut vm, '(slot-set! a (quote extends) (list))
 (define-method (a (x <number>)) x)
 (b 42)') == '42'
}

fn test_extended_generic_dispatch_preserves_the_initiating_generic_for_hooks() {
	mut vm := new()
	assert extended_text(mut vm, '(define-method (parent (x <integer>)) (next-method))
 (define extended (make-extended-generic (list parent)))
 (define-method (no-next-method (g <extended-generic>) args)
   (list (eq? g extended) args))
 (extended 42)') == '(#t (42))'
}

fn extended_graph_node(mut vm VM, parents []Value) Value {
	value := goops_new_generic(mut vm, boolean(false))
	mut generic := vm.checked_goops_generic(value) or { panic(err) }
	generic.type_class = vm.goops_protocol_class('<extended-generic>')
	generic.extends = parents
	vm.goops_register_extended(value) or { panic(err) }
	return value
}

fn test_extended_generic_deep_graph_uses_bounded_native_stack() {
	mut vm := new()
	vm.eval('(define-method (parent (x <integer>)) x)') or { panic(err) }
	mut last := vm.lookup('parent') or { panic(err) }
	for _ in 0 .. 4096 {
		last = extended_graph_node(mut vm, [last])
	}
	result := vm.call(last, [integer(42)]) or { panic(err) }
	assert result.as_integer() or { panic(err) } == 42
}

fn test_extended_generic_layered_diamonds_do_not_repeat_shared_subgraphs() {
	mut vm := new()
	vm.eval('(define-method (parent (x <integer>)) x)') or { panic(err) }
	parent := vm.lookup('parent') or { panic(err) }
	mut left := parent
	mut right := parent
	for _ in 0 .. 24 {
		parents := [left, right]
		left = extended_graph_node(mut vm, parents)
		right = extended_graph_node(mut vm, parents)
	}
	generic := vm.checked_goops_generic(left) or { panic(err) }
	view := vm.goops_all_methods(generic) or { panic(err) }
	assert view.values.len == 1
	view.release()
	result := vm.call(left, [integer(42)]) or { panic(err) }
	assert result.as_integer() or { panic(err) } == 42
}
