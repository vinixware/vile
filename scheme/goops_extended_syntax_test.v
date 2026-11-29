module scheme

import arena

fn extended_syntax_expect(mut vm VM, source string, expected string) {
	value := vm.eval(source) or { panic('${source}: ${err}') }
	actual := write(value) or { panic(err) }
	if actual != expected { panic('expected ${expected}, got ${actual}: ${source}') }
}

fn test_goops_extended_definition_names_and_evaluates_parents_once() {
	mut vm := new()
	extended_syntax_expect(mut vm, '(define calls 0)
 (define-method (left (x <number>)) (+ x 1))
 (define-method (right (x <integer>)) (+ 2 (next-method)))
 (define-extended-generic joined (begin (set! calls (+ calls 1)) (list left right)))
 (list (generic-function-name joined) (joined 5) calls)', '(joined 8 1)')
	extended_syntax_expect(mut vm, '(define-method (left (x <number>)) (+ x 10))
 (joined 5)', '17')
	extended_syntax_expect(mut vm, '(let ((p left) (make-extended-generic #f))
 (define-extended-generic local p) (local 4))', '14')
}

fn test_goops_extended_constructor_single_parent_and_inherited_setters_match_guile() {
	mut vm := new()
	extended_syntax_expect(mut vm, '(define cell 0)
 (define-accessor parent)
 (add-method! parent (method ((x <number>)) (+ x 1)))
 (add-method! (setter parent) (method ((x <number>) v) (set! cell (+ x v))))
 (define-extended-generic inherited parent)
 ((setter inherited) 2 3)
 (list (class-name (class-of inherited)) (inherited 4) cell
   (generic-function-name (setter inherited)))',
		'(<extended-generic-with-setter> 5 5 setter:inherited)')
	extended_syntax_expect(mut vm, '(define unnamed (make-extended-generic parent))
 (list (generic-function-name unnamed) (generic-function-name (setter unnamed)))',
		'(cache-miss cache-miss)')
}

fn test_goops_extended_bulk_definitions_follow_independent_prefix_oracles() {
	mut vm := new()
	// Guile 3.0.11 exports this form but its macro fails expansion. These
	// expected results specify the intended name/prefix cross-product directly.
	extended_syntax_expect(mut vm, '(define-method (a:get (x <number>)) (+ x 1))
 (define-method (b:get (x <integer>)) (+ 2 (next-method)))
 (define-method (a:put (x <number>)) (+ x 3))
 (define-method (b:put (x <integer>)) (+ 4 (next-method)))
 (define-extended-generics (get put) #:prefix (a: b:))
 (list (get 5) (put 5) (generic-function-name get) (generic-function-name put))',
		'(8 12 get put)')
	extended_syntax_expect(mut vm, '(define-extended-generics (empty) #:prefix ())
 (define-extended-generics () #:prefix ())
 (list (generic-function-name empty) (generic-function-methods empty))', '(empty ())')
}

fn test_goops_extended_bulk_names_retain_lexical_scope_and_shadowing() {
	mut vm := new()
	extended_syntax_expect(mut vm, '(define-method (left (x <number>)) (+ x 1))
 (define-method (right (x <integer>)) (+ 2 (next-method)))
 (let ((a:get left) (b:get right) (list #f) (make-extended-generic #f))
  (define-extended-generics (get) #:prefix (a: b:))
  (get 5))', '8')
	extended_syntax_expect(mut vm, '(let ((define-extended-generic +) (define-extended-generics +))
 (list (define-extended-generic 20 22) (define-extended-generics 20 22)))', '(42 42)')
}

fn test_goops_extended_bulk_manufactured_identifiers_preserve_macro_definition_context() {
	mut vm := new()
	extended_syntax_expect(mut vm, '(define-method (a:get (x <number>)) (+ x 1))
 (define-method (b:get (x <integer>)) (+ 2 (next-method)))
 (define-syntax build (syntax-rules () ((_ value)
  (let () (define-extended-generics (get) #:prefix (a: b:)) (get value)))))
 (let ((a:get #f) (b:get #f) (get #f) (list #f) (define-extended-generics #f))
  (build 5))', '8')
}

fn test_goops_extended_definitions_export_and_import_through_r7_libraries() {
	mut vm := new()
	extended_syntax_expect(mut vm, '(define-library (extended syntax demo)
 (export get)
 (import (scheme base) (prefix (vile goops) g:))
 (begin
  (g:define-method (a:get (x g:<number>)) (+ x 1))
  (g:define-method (b:get (x g:<integer>)) (+ 2 (next-method)))
  (g:define-extended-generics (get) #:prefix (a: b:))))
 (import (prefix (extended syntax demo) demo:)) (demo:get 5)', '8')
	extended_syntax_expect(mut vm, '(import (prefix (vile goops) g:))
 (g:define-extended-generic imported demo:get) (imported 5)', '8')
}

fn test_goops_extended_definition_constructors_keep_continuations_on_the_current_machine() {
	mut vm := new()
	extended_syntax_expect(mut vm, '(define saved #f) (define calls 0)
 (define-method (parent (x <number>)) (+ x 1))
 (define-method (initialize (g <extended-generic>) args)
  (set! calls (+ calls 1)) (next-method)
  (slot-set! g (quote extends) (get-keyword #:extends args (quote ())))
  (call/cc (lambda (k) (set! saved k) g)))
 (define-extended-generic extended parent)
 (list (extended 4) calls)', '(5 1)')
	extended_syntax_expect(mut vm, '(saved extended)', '(5 1)')
}

fn test_goops_extended_definition_vile_forms_use_the_same_bindings() {
	mut vm := new()
	result := vm.eval_alt('number_cls := class-of(1)
 define-method((a:get, (x, number_cls)), x + 1)
 define-method((b:get, (x, number_cls)), 2 + next-method())
 define-extended-generic(single, list(a:get, b:get))
 define-extended-generics((get,), #:prefix, (a:, b:))
 list(single(5), get(5))') or { panic(err) }
	if (write(result) or { panic(err) }) != '(8 8)' { panic('wrong extended Vile syntax result') }
}

fn test_goops_extended_definition_errors_leave_the_vm_usable() {
	mut vm := new()
	for source in ['(define-extended-generic)', '(define-extended-generic 3 (quote ()))',
		'(define-extended-generic x)', '(define-extended-generic x 42)', '(define-extended-generics)',
		'(define-extended-generics (x) #:wrong (a:))', '(define-extended-generics (3) #:prefix (a:))',
		'(define-extended-generics (x) #:prefix (3))', '(define-extended-generics x #:prefix (a:))',
		'(define-extended-generics (x) #:prefix a:)', '(list (define-extended-generic x (quote ())))',
		'(list (define-extended-generics (x) #:prefix ()))'] {
		if _ := vm.eval(source) { panic('accepted invalid extended definition: ${source}') }
	}
	extended_syntax_expect(mut vm, '(define-method (ok (x <integer>)) (+ x 1))
 (define-extended-generic valid ok) (valid 41)', '42')
}

// Compare the declaration with its existing public constructor path. Extended
// dispatch currently allocates scratch method arrays; syntax must add no
// steady-call overhead while both paths keep a bounded evaluator frame count.
fn test_goops_extended_definition_preserves_existing_tail_and_allocation_behavior() {
	mut region := arena.new()
	region.push()
	mut vm := new_with_options(Options{ max_steps: 5000000 }) or { panic(err) }
	vm.eval('(define-method (parent (n <integer>) acc)
  (if (= n 0) acc (extended (- n 1) (+ acc 1))))
 (define-method (direct-parent (n <integer>) acc)
  (if (= n 0) acc (direct (- n 1) (+ acc 1))))
 (define-extended-generic extended parent)
 (define direct (make-extended-generic (list direct-parent)))
 (extended 50 0) (direct 50 0)') or { panic(err) }
	vm.options = Options{ ...vm.options, max_frames: 6 }
	extended := vm.lookup('extended') or { panic(err) }
	direct := vm.lookup('direct') or { panic(err) }
	args := [integer(10000), integer(0)]
	before_direct := region.used()
	direct_result := vm.call(direct, args) or { panic(err) }
	control := region.used() - before_direct
	before := region.used()
	result := vm.call(extended, args) or { panic(err) }
	delta := region.used() - before
	if result.whole() != 10000 || direct_result.whole() != 10000 || delta > control + 65536 {
		panic('extended/direct result/allocation: ${result.whole()}, ${delta}, ${control}')
	}
	region.pop()
	region.free()
}
