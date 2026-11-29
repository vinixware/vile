module scheme

import arena

fn extended_direction_expect(mut vm VM, source string, expected string) {
	value := vm.eval(source) or { panic('${source}: ${err}') }
	actual := write(value) or { panic(err) }
	if actual != expected { panic('expected ${expected}, got ${actual}: ${source}') }
}

fn test_extended_child_methods_are_visible_upward_without_leaking_siblings() {
	mut vm := new()
	extended_direction_expect(mut vm, '(define-method (p x) (quote parent))
 (define a (make-extended-generic p)) (define b (make-extended-generic p))
 (define-method (a (x <integer>)) (quote a))
 (define-method (b (x <string>)) (quote b))
 (list (p 42) (p "x") (a 42) (a "x") (b 42) (b "x")
  (length (generic-function-methods p))
  (length (generic-function-methods a)) (length (generic-function-methods b)))',
		'(a b a parent parent b 3 2 2)')
	value := vm.eval_alt('p(42)') or { panic(err) }
	if value.text() != 'a' { panic('Vile parent dispatch did not see its child') }
}

fn test_extended_parent_observes_same_specializer_replacement_and_removal() {
	mut vm := new()
	extended_direction_expect(mut vm, '(define-method (p x) (quote parent))
 (define child (make-extended-generic p))
 (define-method (child (x <integer>)) (quote old))
 (p 42)', 'old')
	extended_direction_expect(mut vm, '(define-method (child (x <integer>)) (quote new))
 (list (p 42) (child 42) (length (generic-function-methods p)))', '(new new 2)')
	extended_direction_expect(mut vm, '(slot-set! child (quote methods) (quote ()))
 (list (p 42) (child 42) (length (generic-function-methods p)))', '(parent parent 1)')
}

fn test_extended_shared_descendants_contribute_each_method_once() {
	mut vm := new()
	extended_direction_expect(mut vm, '(define-method (p x) (list (quote base)))
 (define a (make-extended-generic p)) (define b (make-extended-generic p))
 (define shared (make-extended-generic (list a b)))
 (define-method (shared (x <integer>)) (cons (quote shared) (next-method)))
 (list (p 42) (a 42) (b 42) (shared 42)
  (map (lambda (g) (length (generic-function-methods g))) (list p a b shared)))',
		'((shared base) (shared base) (shared base) (shared base) (2 2 2 2))')
}

fn test_extended_upward_dispatch_keeps_escaped_next_method_snapshots() {
	mut vm := new()
	extended_direction_expect(mut vm, '(define-method (p x) (list (quote old)))
 (define child (make-extended-generic p)) (define saved #f)
 (define-method (child (x <integer>))
  (set! saved next-method) (cons (quote child) (next-method)))
 (define first (p 42)) (define original-next saved)
 (define-method (p x) (list (quote new)))
 (list first (original-next) (p 43))', '((child old) (old) (child new))')
	extended_direction_expect(mut vm, '(slot-set! child (quote methods) (quote ()))
 (list (p 44) (original-next))', '((new) (old))')
}

fn test_extended_relations_reject_shorter_lived_reverse_publication() {
	mut vm := new()
	vm.eval('(define-method (p (x <integer>)) x)') or { panic(err) }
	parent := vm.lookup('p') or { panic(err) }
	constructor := vm.lookup('make-extended-generic') or { panic(err) }
	mut child := arena.new()
	child.push()
	if _ := vm.call(constructor, [parent]) {
		panic('published a temporary extension into a persistent parent')
	}
	child.pop()
	child.free()
	extended_direction_expect(mut vm, '(list (p 42) (length (slot-ref p (quote extended-by))))', '(42 0)')
	mut owner := arena.new()
	owner.push()
	mut local := new()
	extended_direction_expect(mut local, '(define-method (p x) 1)
 (define child (make-extended-generic p))
 (define-method (child (x <integer>)) 2)
 (list (p 42) (child 42))', '(2 2)')
	owner.pop()
	owner.free()
}

fn test_extended_by_metadata_replaces_reverse_edges_without_changing_forward_parents() {
	mut vm := new()
	extended_direction_expect(mut vm, '(define-method (p x) (quote parent))
 (define-method (a (x <integer>)) (quote a))
 (define-method (b (x <string>)) (quote b))
 (slot-set! p (quote extended-by) (list a))
 (list (p 42) (p "x") (length (generic-function-methods a)))', '(a parent 1)')
	extended_direction_expect(mut vm, '(slot-set! p (quote extended-by) (list b))
 (list (p 42) (p "x") (eq? (car (slot-ref p (quote extended-by))) b))', '(parent b #t)')
	extended_direction_expect(mut vm, '(slot-set! p (quote extended-by) (quote ())) (p "x")', 'parent')
}

fn test_extended_reverse_cycles_fail_and_recover_with_separate_walk_contexts() {
	mut vm := new()
	vm.eval('(define-method (a (x <number>)) 1)
 (define-method (b (x <integer>)) 2)
 (slot-set! a (quote extended-by) (list b))
 (slot-set! b (quote extended-by) (list a))') or { panic(err) }
	for source in ['(a 42)', '(generic-function-methods a)'] {
		if _ := vm.eval(source) {
			panic('accepted a reverse extension cycle')
		} else {
			if !err.msg().contains('cyclic extended generic') { panic(err) }
		}
	}
	extended_direction_expect(mut vm, '(slot-set! b (quote extended-by) (quote ()))
 (list (a 42) (b 42) (length (generic-function-methods a)))', '(2 2 2)')
}

fn test_extended_weak_reverse_nodes_are_pruned_after_temporary_graphs_expire() {
	mut vm := new()
	make_generic := vm.lookup('make-generic') or { panic(err) }
	make_extended := vm.lookup('make-extended-generic') or { panic(err) }
	make := vm.lookup('make') or { panic(err) }
	method_class := vm.lookup('<method>') or { panic(err) }
	integer_class := vm.lookup('<integer>') or { panic(err) }
	add_method := vm.lookup('add-method!') or { panic(err) }
	body := vm.eval('(lambda (x) 2)') or { panic(err) }
	for _ in 0 .. 300 {
		mut temporary := arena.new()
		temporary.push()
		parent := vm.call(make_generic, []) or { panic(err) }
		child := vm.call(make_extended, [parent]) or { panic(err) }
		method := vm.call(make, [method_class, keyword('specializers') or { panic(err) },
			list([integer_class]), keyword('procedure') or { panic(err) }, body]) or { panic(err) }
		vm.call(add_method, [child, method]) or { panic(err) }
		value := vm.call(parent, [integer(42)]) or { panic(err) }
		if value.whole() != 2 { panic('temporary reverse dispatch lost its child') }
		temporary.pop()
		temporary.free()
	}
	vm.goops_prune_references()
	if !isnil(vm.goops.extended_edges) { panic('expired reverse edges remain active') }
	mut count := 0
	mut node := vm.goops.free_extended_edges
	for !isnil(node) {
		count++
		if count > 256 { panic('temporary reverse edge storage grew without reuse') }
		node = node.next_global
	}
	if count == 0 { panic('temporary reverse edges were not reclaimed') }
}

fn test_extended_relations_can_use_the_vm_root_owner_from_an_inactive_arena() {
	mut owner := arena.new()
	owner.push()
	mut vm := new()
	vm.eval('(define-method (p x) 1)') or { panic(err) }
	parent := vm.lookup('p') or { panic(err) }
	constructor := vm.lookup('make-extended-generic') or { panic(err) }
	add_method := vm.lookup('add-method!') or { panic(err) }
	owner.pop()
	child := vm.call(constructor, [parent]) or { panic(err) }
	method := vm.eval('(method ((x <integer>)) 3)') or { panic(err) }
	vm.call(add_method, [child, method]) or { panic(err) }
	value := vm.call(parent, [integer(42)]) or { panic(err) }
	owner.push()
	second := vm.call(parent, [integer(43)]) or { panic(err) }
	owner.pop()
	owner.free()
	if value.whole() != 3 || second.whole() != 3 {
		panic('reverse links lost a VM-root lifetime relationship')
	}
}
