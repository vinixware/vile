module scheme

import arena
import context

fn applicability_expect(mut vm VM, source string, expected string) {
	value := vm.eval(source) or { panic('${source}: ${err}') }
	actual := write(value) or { panic(err) }
	if actual != expected { panic('expected ${expected}, got ${actual}: ${source}') }
}

fn test_custom_generic_normal_calls_use_applicability_on_dependency_and_type_misses() {
	mut vm := new()
	applicability_expect(mut vm, '(define-class <tracked> (<generic>))
 (define calls 0) (define apply-calls 0) (define methods-calls 0)
 (define-method (compute-applicable-methods (g <tracked>) args)
  (set! calls (+ calls 1)) (class-name (class-of g)) (next-method))
 (define-method (apply-generic (g <tracked>) args)
  (set! apply-calls (+ apply-calls 1)) (next-method))
 (define-method (apply-methods (g <tracked>) methods args)
  (set! methods-calls (+ methods-calls 1)) (next-method))
 (define g (make <tracked>))
 (add-method! g (method ((x <number>)) (+ x 1)))
 (list (g 1) (g 2) calls apply-calls methods-calls)', '(2 3 1 0 0)')
	applicability_expect(mut vm, '(list (g 1/2) calls)', '(3/2 2)')
	applicability_expect(mut vm, '(add-method! g (method ((x <integer>)) (+ x 10)))
 (list (g 1) calls)', '(11 3)')
	applicability_expect(mut vm, '(define-class <unrelated> ())
 (define-method (unrelated (x <unrelated>)) x)
 (list (g 2) calls)', '(12 3)')
	applicability_expect(mut vm, '(list (apply-generic g (list 2))
 calls apply-calls methods-calls)', '(12 4 1 1)')
	applicability_expect(mut vm, '(let ((compute-applicable-methods (lambda args #f)))
 (list (g 1.5) calls))', '(2.5 5)')
}

fn test_custom_applicability_order_controls_selection_and_next_method() {
	mut vm := new()
	applicability_expect(mut vm, '(define-class <tracked> (<generic>))
 (define calls 0)
 (define-method (compute-applicable-methods (g <tracked>) args)
  (set! calls (+ calls 1)) (reverse (next-method)))
 (define g (make <tracked>))
 (add-method! g (method ((x <integer>)) (list (quote integer))))
 (add-method! g (method ((x <number>)) (cons (quote number) (next-method))))
 (list (g 1) (g 2) calls
  (map (lambda (m) (map class-name (method-specializers m)))
       (%compute-applicable-methods g (list 1))))',
		'((number integer) (number integer) 1 ((<integer>) (<number>)))')
}

fn test_applicability_method_metadata_and_ancestor_graph_changes_invalidate_hits() {
	mut vm := new()
	applicability_expect(mut vm, '(define-class <tracked> (<extended-generic>))
 (define calls 0)
 (define-method (compute-applicable-methods (g <tracked>) args)
  (set! calls (+ calls 1)) (next-method))
 (define-method (parent (x <integer>)) 1)
 (define middle (make-extended-generic parent))
 (define g (make <tracked> #:extends (list middle)))
 (define chosen (car (generic-function-methods parent)))
 (list (g 42) (g 43) calls)', '(1 1 1)')
	applicability_expect(mut vm, '(slot-set! chosen (quote procedure) (lambda (x) 2))
 (list (g 42) calls)', '(2 2)')
	applicability_expect(mut vm, '(slot-set! chosen (quote specializers) (list <string>))
 (list (g "x") calls)', '(2 3)')
	if _ := vm.eval('(g 42)') {
		panic('used a cached method with obsolete specializers')
	} else {
		if !err.msg().contains('no applicable') { panic(err) }
	}
	applicability_expect(mut vm, '(define-method (alternate (x <integer>)) 3)
 (slot-set! middle (quote extends) (list alternate))
 (list (g 42) calls)', '(3 5)')
	applicability_expect(mut vm, '(define-method (alternate (x <integer>)) 4)
 (list (g 42) calls)', '(4 6)')
}

fn test_applicability_reentry_cannot_publish_an_obsolete_outer_result() {
	mut vm := new()
	vm.register('replace-inside-applicability', fn (mut vm VM, _args []Value) !Value {
		vm.eval('(add-method! g (method ((x <integer>)) 2))')!
		g := vm.lookup('g')!
		return vm.call(g, [integer(7)])
	}) or { panic(err) }
	applicability_expect(mut vm, '(define-class <tracked> (<generic>))
 (define calls 0) (define busy #f) (define observed #f)
 (define-method (compute-applicable-methods (g <tracked>) args)
  (set! calls (+ calls 1))
  (let ((methods (next-method)))
   (if (not busy) (begin (set! busy #t)
    (set! observed (replace-inside-applicability)) (set! busy #f)))
   methods))
 (define g (make <tracked>))
 (add-method! g (method ((x <integer>)) 1))
 (define first (g 42))
 (list first observed (g 43) calls)', '(1 2 2 2)')
}

fn test_applicability_continuation_replay_honors_result_without_restoring_stale_cache() {
	mut vm := new()
	applicability_expect(mut vm, '(define-class <tracked> (<generic>))
 (define calls 0) (define capture? #t) (define saved #f) (define escape #f)
 (define-method (compute-applicable-methods (g <tracked>) args)
  (set! calls (+ calls 1))
  (let ((methods (next-method)))
   (if capture? (begin (set! capture? #f)
    (call/cc (lambda (k) (set! saved k) (escape (quote paused))))))
   methods))
 (define g (make <tracked>))
 (add-method! g (method ((x <integer>)) 1))
 (call/cc (lambda (out) (set! escape out) (g 42)))', 'paused')
	applicability_expect(mut vm, '(add-method! g (method ((x <integer>)) 2))
 (list (g 43) calls)', '(2 2)')
	for value in [1, 2] { applicability_expect(mut vm, '(saved ${value})', '1') }
	applicability_expect(mut vm, '(list (g 44) calls)', '(2 2)')
}

fn test_applicability_root_hook_replacement_invalidates_prior_type_entries() {
	mut vm := new()
	applicability_expect(mut vm, '(define-class <tracked> (<generic>))
 (define calls 0) (define replacements 0)
 (define-method (compute-applicable-methods (g <tracked>) args)
  (set! calls (+ calls 1)) (next-method))
 (define original compute-applicable-methods)
 (define g (make <tracked>))
 (add-method! g (method ((x <integer>)) x))
 (list (g 1) calls)', '(1 1)')
	applicability_expect(mut vm, '(define compute-applicable-methods original)
 (set! compute-effective-method compute-effective-method)
 (list (g 10) calls replacements)', '(10 1 0)')
	applicability_expect(mut vm, '(set! compute-applicable-methods
 (lambda (g args) (set! replacements (+ replacements 1)) (original g args)))
 (list (g 2) (g 3) calls replacements)', '(2 3 2 1)')
	applicability_expect(mut vm, '(set! compute-applicable-methods original)
 (list (g 4) calls replacements)', '(4 3 1)')
}

fn test_applicability_optional_rest_and_both_frontends_share_type_entries() {
	mut vm := new()
	applicability_expect(mut vm, '(define-class <tracked> (<generic>))
 (define calls 0)
 (define-method (compute-applicable-methods (g <tracked>) args)
  (set! calls (+ calls 1)) (next-method))
 (define g (make <tracked>))
 (add-method! g (method* ((x <integer>) #:optional (y 1) #:rest rest)
  (+ x y (apply + rest))))
 (list (g 4) (g 4 5) (g 4 5 6 7) calls)', '(5 9 22 3)')
	value := vm.eval_alt('g(5,7)') or { panic(err) }
	if value.whole() != 12 { panic('Vile frontend ignored custom applicability') }
	applicability_expect(mut vm, 'calls', '3')
}

fn test_applicability_borrowed_cold_tail_calls_keep_bounded_arena_and_owner_cache() {
	mut owner := arena.new()
	owner.push()
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 0 }) or { panic(err) }
	vm.eval('(define-class <tracked> (<generic>)) (define calls 0)
 (define-method (compute-applicable-methods (g <tracked>) args)
  (set! calls (+ calls 1)) (next-method))
 (define g (make <tracked>)) (add-method! g (method ((x <integer>)) x))
 (define (loop n acc) (if (= n 0) acc (loop (- n 1) (+ acc (g 1)))))') or { panic(err) }
	vm.options = Options{ ...vm.options, max_frames: 8 }
	loop := vm.lookup('loop') or { panic(err) }
	owner.pop()
	mut child := arena.new()
	child.push()
	before := child.used()
	value := vm.call(loop, [integer(50000), integer(0)]) or { panic(err) }
	delta := child.used() - before
	if value.whole() != 50000 || delta > 65536 {
		panic('borrowed applicability allocated ${delta} bytes')
	}
	child.pop()
	child.free()
	owner.push()
	applicability_expect(mut vm, 'calls', '1')
	value2 := vm.call(loop, [integer(100), integer(0)]) or { panic(err) }
	applicability_expect(mut vm, 'calls', '2')
	owner.pop()
	owner.free()
	if value2.whole() != 100 { panic('applicability retained freed child storage') }
}

fn test_applicability_class_redefinition_and_explicit_cpl_edits_invalidate_hits() {
	mut vm := new()
	applicability_expect(mut vm, '(define-class <tracked> (<generic>))
 (define-class a ()) (define-class b ()) (define calls 0)
 (define c (make-class (list a) (quote ((x #:init-value 1)))
  #:metaclass <redefinable-class>))
 (define object (make c))
 (define-method (compute-applicable-methods (g <tracked>) args)
  (set! calls (+ calls 1)) (next-method))
 (define g (make <tracked>))
 (add-method! g (method ((x a)) 1)) (add-method! g (method ((x b)) 2))
 (list (g object) calls)', '(1 1)')
	applicability_expect(mut vm, '(class-redefinition c (make-class (list b)
  (quote ((x #:init-value 2) (added #:init-value 3))) #:metaclass <redefinable-class>))
 (list (g object) (slot-ref object (quote added)) calls)', '(2 3 2)')
	applicability_expect(mut vm, '(slot-set! c (quote cpl) (list c a <object> <top>))
 (list (g object) calls)', '(1 3)')
}

fn test_applicability_borrowed_cancellation_cleans_entry_and_allows_reuse() {
	mut owner := arena.new()
	owner.push()
	mut vm := new()
	mut background := context.background()
	mut ctx, cancel := context.with_cancel(mut background)
	vm.register('stop-applicability-call', fn [cancel] (mut _vm VM, _args []Value) !Value {
		cancel()
		return integer(1)
	}) or { panic(err) }
	vm.eval('(define-class <tracked> (<generic>)) (define calls 0)
 (define-method (compute-applicable-methods (g <tracked>) args)
  (set! calls (+ calls 1)) (next-method))
 (define g (make <tracked>))
 (add-method! g (method ((x <integer>)) (stop-applicability-call)))') or { panic(err) }
	g := vm.lookup('g') or { panic(err) }
	owner.pop()
	mut child := arena.new()
	child.push()
	if _ := vm.with_context(mut ctx, fn [g] (mut vm VM) !Value {
		return vm.call(g, [integer(42)])
	}) {
		panic('custom applicability ignored cancellation')
	} else {
		if err !is CancellationRequest { panic(err) }
	}
	if vm.active.len != 0 { panic('cancelled applicability retained an active entry') }
	child.pop()
	child.free()
	owner.push()
	value := vm.call(g, [integer(42)]) or { panic(err) }
	applicability_expect(mut vm, 'calls', '2')
	owner.pop()
	owner.free()
	if value.whole() != 1 { panic('custom applicability did not recover after cancellation') }
}

fn test_applicability_cache_reuses_method_factory_and_preserves_escaped_ordered_next() {
	mut vm := new()
	applicability_expect(mut vm, '(define-class <tracked> (<generic>))
 (define calls 0) (define factories 0)
 (define-method (compute-applicable-methods (g <tracked>) args)
  (set! calls (+ calls 1)) (next-method))
 (define g (make <tracked>))
 (define m (make <method> #:specializers (list <integer>)
  #:make-procedure (lambda (next) (set! factories (+ factories 1)) (lambda (x) x))))
 (add-method! g m)
 (list (g 1) (g 2) calls factories)', '(1 2 1 1)')
	applicability_expect(mut vm, '(slot-set! m (quote make-procedure)
 (lambda (next) (set! factories (+ factories 10)) (lambda (x) (+ x 1))))
 (list (g 3) calls factories)', '(4 2 11)')
	applicability_expect(mut vm, '(define saved #f)
 (define-method (compute-applicable-methods (g <tracked>) args) (reverse (next-method)))
 (slot-set! g (quote methods) (list))
 (add-method! g (method ((x <integer>)) (list (quote old))))
 (add-method! g (method ((x <number>))
  (set! saved next-method) (cons (quote number) (next-method))))
 (g 1)
 (add-method! g (method ((x <integer>)) (list (quote new))))
 (list (saved) (g 2))', '((old) (number new))')
}

fn test_applicability_temporary_argument_classes_do_not_escape_into_owner_entries() {
	mut owner := arena.new()
	owner.push()
	mut vm := new()
	vm.eval('(define-class <tracked> (<generic>)) (define calls 0)
 (define-method (compute-applicable-methods (g <tracked>) args)
  (set! calls (+ calls 1)) (next-method))
 (define g (make <tracked>))
 (add-method! g (method ((x <top>)) 1))
 (add-method! g (method ((x <integer>)) 2))
 (define (loop object n acc)
  (if (= n 0) acc (loop object (- n 1) (+ acc (g object)))))') or { panic(err) }
	g := vm.lookup('g') or { panic(err) }
	generic := vm.checked_goops_generic(g) or { panic(err) }
	loop := vm.lookup('loop') or { panic(err) }
	vm.call(g, [integer(1)]) or { panic(err) }
	owner.pop()
	mut child := arena.new()
	child.push()
	object := vm.eval('(let ((c (make-class (quote ()) (quote ())))) (make c))') or { panic(err) }
	value := vm.call(loop, [object, integer(100), integer(0)]) or { panic(err) }
	if value.whole() != 100 || generic.applicability_entries.len != 1 {
		panic('temporary argument class entered the owner cache')
	}
	child.pop()
	child.free()
	owner.push()
	applicability_expect(mut vm, '(list (g 2) calls)', '(2 2)')
	owner.pop()
	owner.free()
}

fn test_applicability_custom_generic_root_hook_has_a_finite_self_dispatch_path() {
	mut vm := new()
	applicability_expect(mut vm, '(define-class <tracked> (<generic>))
 (define calls 0) (define replacements 0)
 (define-method (compute-applicable-methods (g <tracked>) args)
  (set! calls (+ calls 1)) (next-method))
 (define original compute-applicable-methods)
 (define g (make <tracked>)) (add-method! g (method ((x <integer>)) x))
 (g 1)
 (define-class <hook-generic> (<generic>))
 (define replacement (make <hook-generic>))
 (add-method! replacement (method ((g <generic>) args)
  (set! replacements (+ replacements 1)) (original g args)))
 (set! compute-applicable-methods replacement)
 (list (g 2) (g 3) calls replacements)', '(2 3 2 1)')
	applicability_expect(mut vm, '(define replacement-method
 (car (generic-function-methods replacement)))
 (slot-set! replacement-method (quote procedure) (lambda (g args) #f))
 (quote configured)', 'configured')
	if _ := vm.eval('(g 4)') {
		panic('ignored root hook method replacement')
	} else {
		if !err.msg().contains('no applicable') { panic(err) }
	}
	applicability_expect(mut vm, '(slot-set! replacement-method (quote procedure)
 (lambda (g args) (original g args)))
 (list (g 5) calls)', '(5 3)')
}

fn test_applicability_ordered_next_preserves_explicit_duplicate_method_positions() {
	mut vm := new()
	applicability_expect(mut vm, '(define-class <tracked> (<generic>))
 (define calls 0) (define second? #f)
 (define-method (compute-applicable-methods (g <tracked>) args)
  (set! calls (+ calls 1)) (let ((methods (next-method))) (append methods methods)))
 (define g (make <tracked>))
 (add-method! g (method ((x <integer>))
  (if second? (list (quote two))
   (begin (set! second? #t) (cons (quote one) (next-method))))))
 (define first (g 1)) (set! second? #f)
 (list first (g 2) calls)', '((one two) (one two) 1)')
}

fn test_applicability_factory_continuation_keeps_its_ordered_next_snapshot() {
	mut vm := new()
	applicability_expect(mut vm, '(define-class <tracked> (<generic>))
 (define calls 0) (define saved #f)
 (define-method (compute-applicable-methods (g <tracked>) args)
  (set! calls (+ calls 1)) (next-method))
 (define g (make <tracked>))
 (add-method! g (method ((x <number>)) (* x 2)))
 (add-method! g (make <method> #:specializers (list <integer>)
  #:make-procedure (lambda (next)
   (let ((offset (call/cc (lambda (k) (set! saved k) 10))))
    (lambda (x) (+ offset (next x)))))))
 (quote configured)', 'configured')
	value := vm.eval('(g 4)') or { panic(err) }
	if value.whole() != 18 { panic('custom applicability lost the method factory') }
	vm.eval('(add-method! g (method ((x <number>)) (* x 3)))') or { panic(err) }
	for offset in [20, 30] {
		resumed := vm.eval('(saved ${offset})') or { panic(err) }
		if resumed.whole() != offset + 8 { panic('factory replay lost its ordered next snapshot') }
	}
	applicability_expect(mut vm, '(list (g 4) calls)', '(22 2)')
}

fn applicability_standard_method_mutation(aliased bool) {
	mut vm := new()
	vm.eval('(define c (make-class (quote ()) (quote ((x #:init-value 1)))))') or { panic(err) }
	if aliased {
		vm.eval('(define alias (ensure-accessor initialize))') or { panic(err) }
	}
	applicability_expect(mut vm, '(define initializer
 (let loop ((methods (generic-function-methods initialize)))
  (if (eq? (car (method-specializers (car methods))) <object>)
   (car methods) (loop (cdr methods)))))
 (slot-set! initializer (quote make-procedure) #f)
 (slot-set! initializer (quote procedure)
  (lambda (object args) (slot-set! object (quote x) 42)))
 (slot-ref (make c) (quote x))', '42')
}

fn test_applicability_standard_constructor_cannot_skip_mutated_initializer_metadata() {
	applicability_standard_method_mutation(false)
}

fn test_applicability_standard_constructor_invalidates_after_method_alias_retargeting() {
	applicability_standard_method_mutation(true)
}

fn test_applicability_root_hook_identity_distinguishes_reused_arena_addresses() {
	mut vm := new()
	vm.eval('(define-class <tracked> (<generic>))
 (define g (make <tracked>))
 (add-method! g (method ((x <number>)) 2))
 (add-method! g (method ((x <integer>)) 1))
 (define integer-method (find-method g (list 42)))
 (define number-method (find-method g (list 1/2)))') or { panic(err) }
	g := vm.lookup('g') or { panic(err) }
	original := vm.lookup('compute-applicable-methods') or { panic(err) }
	mut temporary := arena.new(chunk_size: 1024)
	defer { temporary.free() }
	temporary.push()
	first := procedure_value(&Procedure{
		owner:  vm.owner
		mode:   .native
		name:   'temporary applicability'
		native: fn (mut vm VM, _args []Value) !Value {
			return list([vm.lookup('integer-method')!])
		}
	})
	temporary.pop()
	vm.define('compute-applicable-methods', first) or { panic(err) }
	first_value := vm.call(g, [integer(42)]) or { panic(err) }
	if first_value.whole() != 1 { panic('first temporary hook was ignored') }
	vm.define('compute-applicable-methods', original) or { panic(err) }
	temporary.reset()
	temporary.push()
	second := procedure_value(&Procedure{
		owner:  vm.owner
		mode:   .native
		name:   'temporary applicability'
		native: fn (mut vm VM, _args []Value) !Value {
			return list([vm.lookup('number-method')!])
		}
	})
	temporary.pop()
	if first.pointer() != second.pointer() { panic('arena did not reuse the hook address') }
	vm.define('compute-applicable-methods', second) or { panic(err) }
	second_value := vm.call(g, [integer(42)]) or { panic(err) }
	vm.define('compute-applicable-methods', original) or { panic(err) }
	if second_value.whole() != 2 {
		panic('reused hook address retained result ${second_value.whole()} instead of 2')
	}
	final := vm.call(g, [integer(42)]) or { panic(err) }
	if final.whole() != 1 { panic('original applicability did not recover after arena reuse') }
}
