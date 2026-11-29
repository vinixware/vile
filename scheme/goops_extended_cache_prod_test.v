module scheme

import arena
import context

fn method_cache_expect(mut vm VM, source string, expected string) {
	value := vm.eval(source) or { panic('${source}: ${err}') }
	actual := write(value) or { panic(err) }
	if actual != expected { panic('expected ${expected}, got ${actual}: ${source}') }
}

fn test_extended_cache_observes_grandparents_graph_edits_and_method_mutation() {
	mut vm := new()
	method_cache_expect(mut vm, '(define-method (grand (x <number>)) 1)
 (define middle (make-extended-generic grand))
 (define leaf (make-extended-generic middle))
 (list (leaf 42) (leaf 1/2))', '(1 1)')
	method_cache_expect(mut vm, '(define-method (grand (x <number>)) 2) (leaf 42)', '2')
	method_cache_expect(mut vm, '(define-method (alternate (x <number>)) 3)
 (slot-set! middle (quote extends) (list alternate)) (leaf 42)', '3')
	method_cache_expect(mut vm, '(define method (car (generic-function-methods alternate)))
 (slot-set! method (quote procedure) (lambda (x) 4)) (leaf 42)', '4')
	method_cache_expect(mut vm, '(slot-set! method (quote specializers) (list <string>))
 (leaf "x")', '4')
	if _ := vm.eval('(leaf 42)') {
		panic('used obsolete specializer metadata')
	} else {
		if !err.msg().contains('no applicable') { panic(err) }
	}
	method_cache_expect(mut vm, '(define-method (alternate (x <integer>)) 5)
 (list (leaf 42) (leaf "x"))', '(5 4)')
	value := vm.eval_alt('leaf(42)') or { panic(err) }
	if value.whole() != 5 { panic('Vile dispatch ignored transitive cache invalidation') }
}

fn test_extended_cache_rejects_warm_cycles_and_deduplicates_shared_parents() {
	mut vm := new()
	method_cache_expect(mut vm, '(define a (make-extended-generic (list)))
 (define-method (a (x <number>)) 1)
 (define b (make-extended-generic a))
 (define c (make-extended-generic a))
 (define leaf (make-extended-generic (list b c)))
 (list (leaf 42) (length (generic-function-methods leaf)))', '(1 1)')
	vm.eval('(slot-set! a (quote extends) (list leaf))') or { panic(err) }
	for source in ['(leaf 42)', '(find-method leaf (list 42))', '(generic-function-methods leaf)'] {
		if _ := vm.eval(source) {
			panic('accepted a warm cyclic method graph')
		} else {
			if !err.msg().contains('cyclic extended generic') { panic(err) }
		}
	}
	method_cache_expect(mut vm, '(slot-set! a (quote extends) (list))
 (define-method (a (x <number>)) 2)
 (list (leaf 42) (length (generic-function-methods leaf)))', '(2 1)')
}

fn test_extended_cache_detaches_escaped_next_lists_before_reentrant_replacement() {
	mut vm := new()
	vm.register('replace-parent', fn (mut vm VM, _args []Value) !Value {
		vm.eval('(define-method (parent (x <number>)) (list (quote new)))')!
		leaf := vm.lookup('leaf')!
		half := vm.eval('1/2')!
		return vm.call(leaf, [half])
	}) or { panic(err) }
	method_cache_expect(mut vm, '(define-method (parent (x <number>)) (list (quote old)))
 (define middle (make-extended-generic parent))
 (define leaf (make-extended-generic middle)) (define saved #f)
 (define-method (leaf (x <integer>))
  (set! saved next-method) (replace-parent) (cons (quote leaf) (next-method)))
 (define first (leaf 42))
 (list first (saved) (leaf 43))', '((leaf old) (old) (leaf new))')
}

fn test_extended_cache_observes_class_redefinition_with_a_retained_instance() {
	mut vm := new()
	method_cache_expect(mut vm, '(define c (make-class (quote ())
  (quote ((x #:init-value 1))) #:metaclass <redefinable-class>))
 (define object (make c))
 (define-method (parent (x c)) (slot-ref x (quote x)))
 (define leaf (make-extended-generic parent)) (leaf object)', '1')
	method_cache_expect(mut vm, '(class-redefinition c (make-class (quote ())
  (quote ((x #:init-value 2) (added #:init-value 3))) #:metaclass <redefinable-class>))
 (list (leaf object) (slot-ref object (quote added)))', '(1 3)')
}

fn test_extended_cache_cold_and_warm_borrowed_tail_calls_do_not_retain_child_storage() {
	mut owner := arena.new()
	owner.push()
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 0 }) or { panic(err) }
	vm.eval('(define-method (parent (x <integer>)) x)
 (define middle (make-extended-generic parent))
 (define leaf (make-extended-generic middle))
 (define (cache-loop n acc)
  (if (= n 0) acc (cache-loop (- n 1) (+ acc (leaf 1)))))') or { panic(err) }
	vm.options = Options{ ...vm.options, max_frames: 6 }
	loop := vm.lookup('cache-loop') or { panic(err) }
	leaf := vm.lookup('leaf') or { panic(err) }
	generic := vm.checked_goops_generic(leaf) or { panic(err) }
	owner.pop()
	for warmed in [false, true] {
		if warmed {
			owner.push()
			vm.call(loop, [integer(100), integer(0)]) or { panic(err) }
			owner.pop()
			if generic.extends_generations.len == 0 || !owner.owns(generic.effective_methods.data) {
				panic('owner did not retain its own method cache')
			}
		}
		mut child := arena.new()
		child.push()
		before := child.used()
		value := vm.call(loop, [integer(50000), integer(0)]) or { panic(err) }
		delta := child.used() - before
		if value.whole() != 50000 || delta > 65536 {
			panic('borrowed tail dispatch allocated ${delta} bytes')
		}
		if !warmed && generic.extends_generations.len != 0 {
			panic('borrowed entry published a child cache')
		}
		if warmed && child.owns(generic.effective_methods.data) {
			panic('owner retained borrowed scratch')
		}
		child.pop()
		child.free()
	}
	owner.push()
	value := vm.call(loop, [integer(100), integer(0)]) or { panic(err) }
	owner.pop()
	owner.free()
	if value.whole() != 100 { panic('cache did not survive borrowed arena destruction') }
}

fn test_extended_cache_rejects_temporary_parent_edges_before_publication() {
	mut vm := new()
	method_cache_expect(mut vm, '(define-method (parent (x <integer>)) x)
 (define leaf (make-extended-generic parent)) (leaf 42)', '42')
	mut temporary := arena.new()
	temporary.push()
	borrowed := vm.eval('(make-extended-generic (list))') or { panic(err) }
	temporary.pop()
	setter := vm.lookup('slot-set!') or { panic(err) }
	leaf := vm.lookup('leaf') or { panic(err) }
	if _ := vm.call(setter, [leaf, text_value(.symbol, 'extends'), list([borrowed])]) {
		panic('retained a temporary generic parent')
	}
	temporary.free()
	method_cache_expect(mut vm, '(leaf 42)', '42')
}

fn test_extended_cache_cancellation_releases_borrowed_entry_state_and_allows_reuse() {
	mut owner := arena.new()
	owner.push()
	mut vm := new()
	mut background := context.background()
	mut ctx, cancel := context.with_cancel(mut background)
	vm.register('stop-dispatch', fn [cancel] (mut _vm VM, _args []Value) !Value {
		cancel()
		return integer(1)
	}) or { panic(err) }
	vm.eval('(define-method (parent (x <integer>)) (stop-dispatch))
 (define leaf (make-extended-generic parent))') or { panic(err) }
	leaf := vm.lookup('leaf') or { panic(err) }
	generic := vm.checked_goops_generic(leaf) or { panic(err) }
	owner.pop()
	mut child := arena.new()
	child.push()
	if _ := vm.with_context(mut ctx, fn [leaf] (mut vm VM) !Value {
		return vm.call(leaf, [integer(42)])
	}) {
		panic('extended dispatch ignored cancellation')
	} else {
		if err !is CancellationRequest { panic(err) }
	}
	if vm.active.len != 0 || generic.extends_generations.len != 0 {
		panic('cancelled borrowed dispatch published entry state')
	}
	child.pop()
	child.free()
	owner.push()
	value := vm.call(leaf, [integer(42)]) or { panic(err) }
	cancel()
	owner.pop()
	owner.free()
	if value.whole() != 1 { panic('extended dispatch did not recover after cancellation') }
}

fn test_extended_cache_continuation_replay_keeps_next_snapshot_after_invalidation() {
	mut vm := new()
	method_cache_expect(mut vm, '(define saved #f) (define escape #f)
 (define-method (parent (x <number>)) (list (quote old)))
 (define leaf (make-extended-generic parent))
 (define-method (leaf (x <integer>))
  (call/cc (lambda (k) (set! saved k) (escape (quote paused))))
  (cons (quote leaf) (next-method)))
 (call/cc (lambda (out) (set! escape out) (leaf 42)))', 'paused')
	method_cache_expect(mut vm, '(define-method (parent (x <number>)) (list (quote new)))
 (leaf 1/2)', '(new)')
	for value in [1, 2] {
		method_cache_expect(mut vm, '(saved ${value})', '(leaf old)')
	}
	method_cache_expect(mut vm, '(leaf 1/2)', '(new)')
}
