module scheme

import arena
import reader

// Independent end-to-end procedural expansion tests. Authored, not run here.
fn review_expansion_vm() &VM {
	return new_with_options(Options{ max_steps: 1000000, max_frames: 24, max_expansions: 128 }) or { panic(err.msg()) }
}

fn review_expansion_text(mut vm VM, source string) string {
	return write(vm.eval(source) or { panic('${source}: ${err.msg()}') }) or { panic(err.msg()) }
}

fn test_independent_expansion_introduced_temporary_does_not_capture_use_site_names() {
	mut vm := review_expansion_vm()
	assert review_expansion_text(mut vm, '
 (define-syntax swap!
  (lambda (stx)
   (syntax-case stx ()
    ((_ a b) (syntax (let ((tmp a)) (set! a b) (set! b tmp)))))))
 (let ((tmp 99) (a 1) (b 2))
  (swap! a b) (list tmp a b))') == '(99 2 1)'
}

fn test_independent_expansion_definition_site_global_and_lexical_bindings_survive_shadowing() {
	mut vm := review_expansion_vm()
	vm.eval('(define helper (lambda (n) (+ n 10)))') or { panic(err.msg()) }
	assert review_expansion_text(mut vm, '
 (define-syntax use-helper
  (lambda (stx) (syntax-case stx () ((_ x) (syntax (helper x))))))
 (let ((helper (lambda (n) (+ n 100)))) (use-helper 1))') == '11'
	assert review_expansion_text(mut vm, '(set! helper (lambda (n) (+ n 20))) (use-helper 1)') == '21'
	assert review_expansion_text(mut vm, '
 (let ((answer 42))
  (let-syntax ((get (lambda (stx) (syntax answer))))
   (let ((answer 99)) (get))))') == '42'
}

fn test_independent_expansion_datum_to_syntax_can_deliberately_capture_use_site_binding() {
	mut vm := review_expansion_vm()
	assert review_expansion_text(mut vm, "
 (define-syntax bind-it
  (lambda (stx)
   (syntax-case stx ()
    ((keyword value body)
     (let ((name (datum->syntax (syntax keyword) 'it)))
      (list (syntax let) (list (list name (syntax value))) (syntax body)))))))
 (let ((it 100)) (bind-it 42 (+ it 1)))") == '43'
}

fn test_independent_expansion_bound_equal_identifiers_with_distinct_free_bindings_capture_together() {
	mut vm := review_expansion_vm()
	assert review_expansion_text(mut vm, '
 (define-syntax distinct-contexts
  (lambda (stx)
   (let ((left (syntax x))
         (right (let ((x 99)) (syntax x))))
    (list (syntax let) (list (list left 42)) right))))
 (distinct-contexts)') == '42'
}

fn test_independent_expansion_duplicate_bound_equal_aliases_are_rejected_before_slot_assignment() {
	for form in ['let', 'lambda'] {
		mut vm := review_expansion_vm()
		body := if form == 'let' {
			'(list (syntax let) (list (list a 1) (list b 2)) a)'
		} else {
			'(list (syntax lambda) (list a b) a)'
		}
		vm.eval('(define-syntax bad-duplicate (lambda (stx) (let ((a (syntax x)) (b (let ((x 99)) (syntax x)))) ' + body + ')))') or { panic(err.msg()) }
		if _ := vm.eval('(bad-duplicate)') {
			assert false, form
		} else {
			assert err is EvalError
			assert err.msg().contains('duplicate'), err.msg()
		}
		assert vm.active.len == 0
		assert review_expansion_text(mut vm, '(+ 20 22)') == '42'
	}
}

fn test_independent_expansion_repeated_captured_expression_runs_each_time_and_composes_with_legacy() {
	mut vm := review_expansion_vm()
	assert review_expansion_text(mut vm, '
 (define-syntax twice
  (lambda (stx) (syntax-case stx () ((_ e) (syntax (list e e))))))
 (define-syntax legacy (syntax-rules () ((_ e) (twice e))))
 (define n 0)
 (define out (legacy (begin (set! n (+ n 1)) n)))
 (list out n)') == '((1 2) 2)'
	assert review_expansion_text(mut vm, '
 (define-syntax old-id (syntax-rules () ((_ e) e)))
 (define-syntax new-to-old
  (lambda (stx) (syntax-case stx () ((_ e) (syntax (old-id e))))))
 (let ((e 42)) (new-to-old e))') == '42'
}

fn test_independent_expansion_local_recursive_transformer_and_empty_input_repetitions() {
	mut vm := review_expansion_vm()
	assert review_expansion_text(mut vm, "
 (letrec-syntax
  ((walk (lambda (stx)
    (syntax-case stx ()
     ((_ ()) (syntax '()))
     ((_ (a rest ...)) (syntax (cons a (walk (rest ...)))))))))
  (walk (1 2 3)))") == '(1 2 3)'
	assert review_expansion_text(mut vm, '
 (define-syntax as-list
  (lambda (stx) (syntax-case stx () ((_ x ...) (syntax (list x ...))))))
 (list (as-list) (as-list 1 2))') == '(() (1 2))'
}

fn test_independent_expansion_compile_time_closure_state_survives_gc_and_later_compilation() {
	mut vm := review_expansion_vm()
	vm.eval('
 (define-syntax serial
  (let ((n 0))
   (lambda (stx)
    (set! n (+ n 1))
    (syntax-case stx () ((keyword) (datum->syntax (syntax keyword) n))))))') or { panic(err.msg()) }
	assert review_expansion_text(mut vm, '(list (serial) (serial))') == '(1 2)'
	gc_collect()
	assert review_expansion_text(mut vm, '(serial)') == '3'
}

fn test_independent_expansion_r7_library_export_keeps_private_definition_site_helper() {
	mut vm := review_expansion_vm()
	assert review_expansion_text(mut vm, '
 (define-library (review procedural)
  (export apply-private)
  (import (scheme base) (vile syntax-case))
  (begin
   (define hidden (lambda (n) (+ n 70)))
   (define-syntax apply-private
    (lambda (stx) (syntax-case stx () ((_ n) (syntax (hidden n))))))))
 (import (prefix (review procedural) r:))
 (let ((hidden (lambda (n) (+ n 1000)))) (r:apply-private 4))') == '74'
	gc_collect()
	assert review_expansion_text(mut vm, '(r:apply-private 5)') == '75'
}

fn test_independent_expansion_identifier_transformer_and_ordinary_lexical_shadowing() {
	mut vm := review_expansion_vm()
	assert review_expansion_text(mut vm, '
 (define-syntax answer (lambda (stx) (syntax 42)))
 (list answer (answer) (let ((answer 7)) answer))') == '(42 42 7)'
}

fn test_independent_expansion_errors_unwind_phase_calls_and_vm_remains_usable() {
	for declaration in [
		'(define-syntax bad 42)',
		'(define-syntax bad (lambda (a b) (syntax 42)))',
		"(define-syntax bad (lambda (stx) 'unwrapped))",
		'(define-syntax bad (lambda (stx) (values (syntax 1) (syntax 2))))',
		"(define-syntax bad (lambda (stx) (error 'bad)))",
		'(define-syntax bad (lambda (stx) (syntax (bad))))',
	] {
		mut vm := review_expansion_vm()
		if _ := vm.eval(declaration + ' (bad)') {
			assert false, declaration
		} else {
			assert err is EvalError, err.msg()
		}
		assert vm.active.len == 0
		assert review_expansion_text(mut vm, '(let-syntax ((ok (lambda (stx) (syntax 42)))) (ok))') == '42'
	}
	mut vm := review_expansion_vm()
	if _ := vm.eval('(let ((runtime-only 7)) (let-syntax ((bad (lambda (stx) (+ runtime-only 1)))) (bad)))') {
		assert false
	} else {
		assert err.msg().contains('runtime lexical'), err.msg()
	}
	assert vm.active.len == 0
}

fn test_independent_expansion_foreign_identifier_owner_is_not_rebound_into_current_vm() {
	mut foreign_vm := review_expansion_vm()
	foreign := foreign_vm.eval('(syntax +)') or { panic(err.msg()) }
	mut vm := review_expansion_vm()
	vm.register('foreign-syntax', fn [foreign] (mut _vm VM, args []Value) !Value {
		check_arity('foreign-syntax', args.len, 0, 0)!
		return foreign
	}) or { panic(err.msg()) }
	vm.eval('(define-syntax bad (lambda (stx) (foreign-syntax)))') or { panic(err.msg()) }
	if _ := vm.eval('(bad)') {
		assert false
	} else {
		assert err.msg().contains('another VM'), err.msg()
	}
	assert vm.active.len == 0
	assert review_expansion_text(mut vm, '(+ 20 22)') == '42'
}

// Binder keys and actual private labels must occupy disjoint namespaces, even
// when a perfectly valid external raw name resembles a numeric label suffix.
fn test_independent_expansion_actual_alias_cannot_impersonate_another_capture_key() {
	mut vm := review_expansion_vm()
	mut code := vm.new_code(reader.read_all('') or { panic(err.msg()) }, 17, unsafe { nil }, '')
	mut builder := Builder{ code: code, function: &Function{ code: code } }
	data := &SyntaxObjectData{
		owner: vm.owner
		tree:  &SyntaxTree{
			nodes:       [SyntaxTreeNode{ kind: .symbol, car: 0 },
				SyntaxTreeNode{ kind: .symbol, car: 1 }]
			identifiers: [
				SyntaxIdentifier{ name: 'x', raw_name: 'x', binding: SyntaxBinding{ kind: .global, name: 'x', unbound: true } },
				SyntaxIdentifier{ name: 'x/17.1', raw_name: 'x/17.1', binding: SyntaxBinding{ kind: .global, name: 'x/17.1', unbound: true } },
			]
		}
	}
	first := wrapped_syntax(data, 0) or { panic(err.msg()) }
	second := wrapped_syntax(data, 1) or { panic(err.msg()) }
	mut origin_storage := arena.new(chunk_size: 1024)
	origin_storage.push()
	origins := SyntaxInputOrigins{ storage: origin_storage }
	origin_storage.pop()
	defer { origin_storage.free() }
	root := builder.hydrate_procedural_output(vector([first, second]), data, &origins, reader.no_node) or { panic(err.msg()) }
	a := code.name(code.vector_at(root, 0) or { panic(err.msg()) }) or { panic(err.msg()) }
	b := code.name(code.vector_at(root, 1) or { panic(err.msg()) }) or { panic(err.msg()) }
	assert code.binding_key(a) != code.binding_key(b)
	function := &Function{ code: code, params: 2 }
	mut scope := &Scope{ function: function }
	assert scope.declare(a) != scope.declare(b)
	assert function.slot_count == 2
}

fn test_independent_expansion_generated_legacy_template_keeps_distinct_free_bindings() {
	mut vm := review_expansion_vm()
	assert review_expansion_text(mut vm, "
 (define phase-saved #f)
 (let ((x 10))
  (let-syntax
   ((remember (begin (set! phase-saved (syntax x)) (lambda (stx) (syntax 0)))))
   (let ((x 20))
    (let-syntax
     ((combine
       (lambda (stx)
        (let ((a phase-saved) (b (syntax x)))
         (list (syntax let-syntax)
          (list (list (syntax m)
           (list (syntax syntax-rules) '()
            (list (list (syntax _)) (list (syntax list) a b)))))
          (list (syntax m)))))))
     (combine)))))") == '(10 20)'
}

fn test_independent_expansion_private_globals_keep_distinct_mark_identity_after_code_gc() {
	mut vm := review_expansion_vm()
	vm.eval('
 (define-syntax def-secret
  (lambda (stx)
   (syntax-case stx ()
    ((_ name value)
     (syntax (begin (define hidden value) (define (name) hidden)))))))
 (def-secret first-secret 1)') or { panic(err.msg()) }
	gc_collect()
	vm.eval('(def-secret second-secret 2)') or { panic(err.msg()) }
	gc_collect()
	vm.eval('(def-secret third-secret 3)') or { panic(err.msg()) }
	assert review_expansion_text(mut vm, '(list (first-secret) (second-secret) (third-secret))') == '(1 2 3)'
}

fn test_independent_expansion_captured_failure_keeps_original_argument_source_position() {
	mut vm := review_expansion_vm()
	vm.eval('(define-syntax pass (lambda (stx) (syntax-case stx () ((_ x) (syntax x)))))') or { panic(err.msg()) }
	if _ := vm.eval('(pass\n  (+ 1\n     missing-from-capture))') {
		assert false
	} else {
		assert err is EvalError
		assert err.line == 3 && err.column > 0, err.msg()
		assert err.msg().contains('missing-from-capture') && !err.msg().contains('~h'), err.msg()
	}
	assert vm.active.len == 0
	assert review_expansion_text(mut vm, '(pass 42)') == '42'
}

fn test_independent_expansion_phase_continuation_transfer_unwinds_compiler_and_eval() {
	mut vm := review_expansion_vm()
	assert review_expansion_text(mut vm, "
 (define phase-escape #f)
 (call/cc
  (lambda (k)
   (set! phase-escape k)
   (eval '(begin
            (define-syntax jump (lambda (stx) (phase-escape 42)))
            (jump)
            (error 'unreachable))
         (interaction-environment))))") == '42'
	assert vm.active.len == 0
	gc_collect()
	assert review_expansion_text(mut vm, '(+ 20 22)') == '42'
}

fn test_independent_expansion_legacy_alias_transport_preserves_import_mutability_metadata() {
	mut vm := review_expansion_vm()
	mut code := vm.new_code(reader.read_all('') or { panic(err.msg()) }, 18, unsafe { nil }, '')
	mut builder := Builder{ code: code, function: &Function{ code: code } }
	read_space := &Namespace{ writable: false }
	write_space := &Namespace{ writable: true }
	read_binding := SyntaxBinding{ kind: .global, name: 'x', namespace: read_space, global_slot: 42, assignable: false }
	write_binding := SyntaxBinding{ kind: .global, name: 'x', namespace: write_space, global_slot: 42, assignable: true }
	assert same_syntax_binding(read_binding, write_binding)
	mut state := SyntaxExpansion{ origin: reader.no_node }
	first := builder.template_record_identifier(SyntaxIdentifier{ name: 'first-x', raw_name: 'x', binding: read_binding }, 0, mut state) or { panic(err.msg()) }
	code.syntax_symbol(first, 'x', reader.no_node) or { panic(err.msg()) }
	second := builder.template_record_identifier(SyntaxIdentifier{ name: 'second-x', raw_name: 'x', binding: write_binding }, 0, mut state) or { panic(err.msg()) }
	assert first != second
	assert !builder.resolve_binding(first).assignable
	assert builder.resolve_binding(second).assignable
	assert voidptr(builder.resolve_binding(first).namespace) == voidptr(read_space)
	assert voidptr(builder.resolve_binding(second).namespace) == voidptr(write_space)
}

fn test_independent_expansion_generated_case_binder_captures_bound_equal_distinct_alias() {
	mut vm := review_expansion_vm()
	assert review_expansion_text(mut vm, "
 (define-syntax make-case
  (lambda (stx)
   (let ((a (syntax x)) (b (let ((x 99)) (syntax x))))
    (list (syntax syntax-case) (list (syntax quote) (list 42)) '()
     (list (list a) (list (syntax syntax->datum) (list (syntax syntax) b)))))))
 (make-case)") == '42'
}

fn test_independent_expansion_generated_case_duplicate_bound_equal_variables_are_rejected() {
	mut vm := review_expansion_vm()
	vm.eval("
 (define-syntax duplicate-case
  (lambda (stx)
   (let ((a (syntax x)) (b (let ((x 99)) (syntax x))))
    (list (syntax syntax-case) (list (syntax quote) (list 1 2)) '()
     (list (list a b) 42)))))") or { panic(err.msg()) }
	if _ := vm.eval('(duplicate-case)') {
		assert false
	} else {
		assert err is EvalError
		assert err.msg().contains('duplicate'), err.msg()
	}
	assert vm.active.len == 0
}

fn test_independent_expansion_phase_transfer_during_body_preparation_is_not_a_runtime_fault() {
	mut vm := review_expansion_vm()
	assert review_expansion_text(mut vm, "
 (define phase-escape #f)
 (call/cc
  (lambda (k)
   (set! phase-escape k)
   (eval '(begin
            (define-syntax jump (lambda (stx) (phase-escape 42)))
            (lambda () (jump)))
         (interaction-environment))
   (error 'unreachable)))") == '42'
	assert vm.active.len == 0
	assert review_expansion_text(mut vm, '(+ 20 22)') == '42'
}
