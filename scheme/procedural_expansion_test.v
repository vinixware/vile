module scheme

fn expansion_text(mut vm VM, source string) string {
	return write(vm.eval(source) or { panic('${source}: ${err}') }) or { panic(err) }
}

fn test_procedural_transformers_are_evaluated_and_called_for_lists_and_identifiers() {
	mut vm := new()
	assert expansion_text(mut vm, '(define-syntax answer (lambda (stx) (syntax 42))) (answer)') == '42'
	assert expansion_text(mut vm, 'answer') == '42'
	assert expansion_text(mut vm, '(define-syntax identity (lambda (stx) (syntax-case stx () ((_ x) (syntax x))))) (identity (+ 20 22))') == '42'
	assert expansion_text(mut vm, '(define transformer (lambda (stx) (syntax 9))) (define-syntax nine transformer) (nine)') == '9'
}

fn test_procedural_transformers_keep_definition_and_use_site_lexical_bindings() {
	mut vm := new()
	assert expansion_text(mut vm, '(let ((x 40))
 (let-syntax ((m (lambda (stx) (syntax (+ x 2)))))
  (let ((x 100) (+ (lambda (a b) 0))) (m))))') == '42'
	assert expansion_text(mut vm, '(define-syntax keep
 (lambda (stx) (syntax-case stx () ((_ x) (syntax x)))))
 (let ((x 42)) (keep x))') == '42'
	assert expansion_text(mut vm, '(define-syntax bind (lambda (stx)
 (syntax-case stx () ((_ id expr) (syntax (let ((id 42)) expr))))))
 (bind x x)') == '42'
}

fn test_procedural_transformer_introduced_temporary_does_not_capture_input() {
	mut vm := new()
	assert expansion_text(mut vm, '(define-syntax choose
 (lambda (stx) (syntax-case stx () ((_ a b) (syntax (let ((temp a)) (if temp temp b)))))))
 (let ((temp 42)) (choose #f temp))') == '42'
	assert expansion_text(mut vm, '(define-syntax once
 (lambda (stx) (syntax-case stx () ((_ x) (syntax (let ((temp x)) (+ temp temp)))))))
 (define count 0) (list (once (begin (set! count (+ count 1)) 21)) count)') == '(42 1)'
}

fn test_procedural_transformer_datum_to_syntax_can_explicitly_capture_use_site_names() {
	mut vm := new()
	assert expansion_text(mut vm, "(define-syntax capture (lambda (stx)
 (syntax-case stx () ((k) (datum->syntax (syntax k) 'x)))))
 (let ((x 42)) (capture))") == '42'
	assert expansion_text(mut vm, '(define-syntax make-def (lambda (stx)
 (syntax-case stx () ((k name) (syntax (define name 42))))))
 (make-def result) result') == '42'
	assert expansion_text(mut vm, '(define-syntax make-local (lambda (stx)
 (syntax-case stx () ((_ name) (syntax (define name 42))))))
 ((lambda () (make-local result) result))') == '42'
}

fn test_procedural_transformer_closures_keep_compile_time_state_between_calls() {
	mut vm := new()
	assert expansion_text(mut vm, '(define-syntax next
 (let ((n 0)) (lambda (stx) (set! n (+ n 1)) n)))
 (list (next) (next) (next))') == '(1 2 3)'
	gc_collect()
	assert expansion_text(mut vm, '(next)') == '4'
}

fn test_procedural_and_syntax_rules_transformers_compose_with_shared_hygiene() {
	mut vm := new()
	assert expansion_text(mut vm, '(define-syntax legacy (syntax-rules () ((_ x) (+ x x))))
 (define-syntax modern (lambda (stx) (syntax-case stx () ((_ x) (syntax (legacy x))))))
 (modern 21)') == '42'
	assert expansion_text(mut vm, '(define-syntax via-old (syntax-rules () ((_ x) (modern x)))) (via-old 21)') == '42'
	assert expansion_text(mut vm, '(letrec-syntax
 ((a (lambda (stx) (syntax (b)))) (b (lambda (stx) (syntax 42)))) (a))') == '42'
}

fn test_procedural_transformer_cyclic_data_remains_data_and_shared_output_is_preserved() {
	mut vm := new()
	assert expansion_text(mut vm, '(define-syntax quoted (lambda (stx)
 (syntax-case stx () ((_ datum) (syntax (quote datum))))))
 (list? (quoted #1=(1 . #1#)))') == '#f'
	assert expansion_text(mut vm, '(define-syntax vector-data (lambda (stx) (syntax #(1 2 3)))) (vector-data)') == '#(1 2 3)'
}

fn test_procedural_transformer_errors_are_reported_and_vm_recovers() {
	for source in [
		'(define-syntax bad 42)',
		"(define-syntax bad (lambda (x) 'raw)) (bad)",
		'(define-syntax bad (lambda (x) (values 1 2))) (bad)',
		'(define-syntax bad (lambda (x y) (syntax 42))) (bad)',
		'(let ((runtime 1)) (let-syntax ((bad runtime)) (bad)))',
		'(define-syntax bad (lambda (x) (syntax (bad)))) (bad)',
	] {
		mut vm := new_with_options(Options{ max_expansions: 32 }) or { panic(err) }
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err is EvalError, source
		}
		assert vm.active.len == 0
		assert expansion_text(mut vm, '(+ 20 22)') == '42'
	}
}

fn test_procedural_and_legacy_identity_macros_keep_labelled_literal_identity() {
	for declaration in [
		'(define-syntax pass (lambda (stx) (syntax-case stx () ((_ x) (syntax x)))))',
		'(define-syntax pass (syntax-rules () ((_ x) x)))',
	] {
		mut vm := new()
		assert expansion_text(mut vm, declaration + " (let ((out (list '#1=(7 . #1#) (pass '#1#)))) (eq? (car out) (cadr out)))") == '#t'
	}
}

fn test_procedural_transformer_continuation_transfer_can_abort_nested_compilation() {
	mut vm := new()
	assert expansion_text(mut vm, '(define destination #f)
 (define-syntax jump-once
  (let ((jumped #f))
   (lambda (stx) (if jumped (syntax 0) (begin (set! jumped #t) (destination 42))))))
 (define result (call/cc (lambda (k) (set! destination k) 0)))
 (+ result (jump-once))') == '42'
	assert vm.active.len == 0
	assert expansion_text(mut vm, '(+ 20 22)') == '42'
}

fn test_procedural_transformer_preserves_captured_identifier_source_location() {
	mut vm := new()
	vm.eval('(define-syntax pass (lambda (stx) (syntax-case stx () ((_ x) (syntax x)))))') or { panic(err) }
	if _ := vm.eval('(pass\n  unbound-captured)') {
		assert false
	} else {
		assert err is EvalError
		assert err.line == 2 && err.column == 3, err.msg()
	}
}

fn test_procedural_expansion_saved_refs_ignore_older_same_mark_shadowing_scopes() {
	mut vm := new()
	assert expansion_text(mut vm, '(define outer-id #f) (define inner-id #f)
 (define-syntax save-outer (lambda (stx) (syntax-case stx () ((_ x) (begin (set! outer-id (syntax x)) (syntax 0))))))
 (define-syntax save-inner (lambda (stx) (syntax-case stx () ((_ x) (begin (set! inner-id (syntax x)) (syntax 0))))))
 (define-syntax together (lambda (stx) (list (syntax list) outer-id inner-id)))
 (define-syntax nest (lambda (stx)
  (syntax (let ((x 10)) (save-outer x) (let ((x 20)) (save-inner x) (together))))))
 (nest)') == '(10 20)'
}

fn test_procedural_expansion_records_keep_introduced_helpers_and_exported_names() {
	mut vm := new()
	assert expansion_text(mut vm, '(define-syntax make-reader (lambda (stx)
 (syntax-case stx () ((_ getter) (syntax (begin
  (define-record-type cell (make-cell value) cell? (value cell-value))
  (define (getter) (cell-value (make-cell 42)))))))))
 (make-reader first-reader) (make-reader second-reader)
 (list (first-reader) (second-reader))') == '(42 42)'
}

fn test_procedural_expansion_r6_record_shorthand_helper_keys_use_the_same_marks() {
	mut vm := new()
	assert expansion_text(mut vm, '(define-syntax make-reader (lambda (stx)
 (syntax-case stx () ((_ getter) (syntax (begin
  (define-record-type cell (fields value))
  (define (getter) (cell-value (make-cell 42)))))))))
 (make-reader reader) (reader)') == '42'
}

fn test_procedural_origin_context_accepts_new_marked_bindings_without_caller_shadowing() {
	mut vm := new()
	assert expansion_text(mut vm, "
 (define-syntax manufacture (lambda (stx)
  (syntax-case stx () ((_ anchor) (datum->syntax (syntax anchor) 'x)))))
 (define-syntax emit (lambda (stx)
  (syntax (let ((x 42)) (manufacture anchor)))))
 (let ((x 99)) (emit))") == '42'
	assert expansion_text(mut vm, '
 (define-syntax id (lambda (stx) (syntax-case stx () ((_ x) (syntax x)))))
 (define-syntax nested (lambda (stx)
  (syntax (let ((x 42)) (id (manufacture anchor))))))
 (let ((x 99)) (nested))') == '42'
}

fn test_procedural_identity_composition_still_publishes_source_definition_names() {
	mut vm := new()
	assert expansion_text(mut vm, '
 (define-syntax id (lambda (stx) (syntax-case stx () ((_ x) (syntax x)))))
 (define-syntax make-def (lambda (stx)
  (syntax-case stx () ((_ name) (syntax (id (define name 42)))))))
 (make-def answer) answer') == '42'
	assert expansion_text(mut vm, '((lambda () (make-def local-answer) local-answer))') == '42'
}

fn test_procedural_phase_transfer_through_reader_backed_native_eval_preserves_control_type() {
	mut vm := new()
	vm.register('read-and-compile', fn (mut vm VM, _args []Value) !Value {
		return vm.eval('(begin
   (define-syntax jump (lambda (stx) (phase-escape 42)))
   (lambda () (jump)))')
	}) or { panic(err) }
	assert expansion_text(mut vm, "
 (define phase-escape #f)
 (call/cc (lambda (k) (set! phase-escape k)
  (read-and-compile) (error 'unreachable)))") == '42'
	assert vm.active.len == 0
	assert expansion_text(mut vm, '(+ 20 22)') == '42'
}
