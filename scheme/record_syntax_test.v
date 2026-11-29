module scheme

fn record_syntax_eval(mut vm VM, source string) Value {
	return vm.eval(source) or { panic('${source}: ${err}') }
}

fn test_record_definition_targets_are_discovered_through_begin_and_macros() {
	mut vm := new()
	assert record_syntax_eval(mut vm, '(let ()
	 (define (get) (point-x (make-point 42)))
	 0 (begin (define-record-type point (make-point x) point? (x point-x)))
	 (get))').whole() == 42
	assert record_syntax_eval(mut vm, '(define-syntax record-def
	 (syntax-rules () ((_ name constructor predicate getter setter)
	  (define-record-type name (constructor x) predicate (x getter setter)))))
	 (let () (define (get) (field (make 42)))
	 (record-def type make type? field set-field!) (get))').whole() == 42
	assert record_syntax_eval(mut vm, '(define-syntax wrap
	 (syntax-rules () ((_ . args) (record-def . args))))
	 (let () (wrap type make type? field set-field!) (field (make 42)))').whole() == 42
	assert record_syntax_eval(mut vm, '(record-def public-type public-make public? public-field public-set!)
	 (public-field (public-make 42))').whole() == 42
	assert record_syntax_eval(mut vm, '(let () (define-record-type empty (make-empty) empty?))').tag == .unspecified
}

fn test_record_macros_keep_private_bindings_and_definition_site_keywords() {
	mut vm := new()
	assert record_syntax_eval(mut vm, '(define-syntax make-reader
	 (syntax-rules () ((_ exported)
	  (begin
	   (define-record-type private (make-private x) private? (x private-x))
	   (define (exported n) (private-x (make-private n)))))))
	 (let ((private-x 1) (make-private 2) (private? 3) (define-record-type 4))
	  (let () (make-reader get) (get 42)))').whole() == 42
	assert record_syntax_eval(mut vm, '(make-reader global-reader) (global-reader 42)').whole() == 42
	for name in ['private', 'private-x', 'make-private', 'private?'] {
		if _ := vm.lookup(name) {
			assert false, name
		}
	}
	assert record_syntax_eval(mut vm, '(define-syntax two-types
	 (syntax-rules () ((_ a b)
	  (begin (make-reader a) (make-reader b)))))
	 (let () (two-types a b) (+ (a 20) (b 22)))').whole() == 42
}

fn test_record_field_tags_survive_macro_ellipsis_reordering_and_use_site_bindings() {
	mut vm := new()
	assert record_syntax_eval(mut vm, '(define-syntax reordered
	 (syntax-rules () ((_ name ctor pred (field getter) ...)
	  (define-record-type name (ctor field ...) pred (field getter) ...))))
	 (let ((x 99) (y 98))
	  (reordered point make-point point? (x get-x) (y get-y))
	  (+ (get-x (make-point 20 22)) (get-y (make-point 20 22))))').whole() == 42
	assert record_syntax_eval(mut vm, '(define-syntax container
	 (syntax-rules () ((_ name ctor pred getter)
	  (define-record-type name (ctor value) pred (value getter)))))
	 (define-syntax forward
	 (syntax-rules () ((_ name ctor pred getter) (container name ctor pred getter))))
	 (let ((value 99)) (forward cell make-cell cell? cell-value) (cell-value (make-cell 42)))').whole() == 42
}

fn test_record_definitions_obey_body_scope_early_read_and_duplicate_binding_rules() {
	mut vm := new()
	for source in [
		'(let () (define early (make-point 42)) (define-record-type point (make-point x) point? (x point-x)) early)',
		'(let () (define make-point +) (define-record-type point (make-point x) point? (x point-x)))',
		'(let () (define-record-type point (make-point x) point? (x point-x)) (define point-x +))',
		'(let () (define-record-type point (make-point) point?) (define-record-type point (make-second) second?))',
		'(let () (define-record-type point (make-point) point?) (define define-record-type +))',
	] {
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err.msg() != ''
		}
	}
	assert record_syntax_eval(mut vm, '(define x 99)
	 (let () (define (early) x) (define-record-type point (make-point x) point? (x point-x)) (early))').whole() == 99
	assert record_syntax_eval(mut vm, '(let ((define-record-type +)) (define-record-type 20 22))').whole() == 42
	assert record_syntax_eval(mut vm, '(define define-record-type +) (define-record-type 20 22)').whole() == 42
}

fn test_record_definition_syntax_rejects_malformed_and_conflicting_declarations() {
	for source in [
		'(define-record-type)',
		'(define-record-type point make-point point?)',
		'(define-record-type point () point?)',
		'(define-record-type 42 (make-point) point?)',
		'(define-record-type point (42) point?)',
		'(define-record-type point (make-point) 42)',
		'(define-record-type point (make-point x) point?)',
		'(define-record-type point (make-point x x) point? (x get-x))',
		'(define-record-type point (make-point) point? x)',
		'(define-record-type point (make-point) point? (x))',
		'(define-record-type point (make-point) point? (x get-x set-x! extra))',
		'(define-record-type point (make-point) point? (42 get-x))',
		'(define-record-type point (make-point) point? (x 42))',
		'(define-record-type point (make-point) point? (x get-x 42))',
		'(define-record-type point (make-point) point? (x get-x) (x get-other))',
		'(define-record-type point (make-point) point? (x get-x get-x))',
		'(define-record-type point (make-point) point? (x get-x) (y get-x))',
		'(define-record-type point (make-point) point? (x get-x set-x!) (y set-x!))',
		'(define-record-type point (point) point?)',
		'(define-record-type point (make-point) make-point)',
		'(define-record-type point (make-point . x) point?)',
		'(define-record-type point (make-point) point? (x get-x . set-x!))',
		'(define-record-type point (make-point) point? . rest)',
		'(if #t (define-record-type point (make-point) point?) 0)',
		'(list (define-record-type point (make-point) point?))',
		'(force (delay (begin (define-record-type point (make-point) point?) 42)))',
	] {
		mut vm := new()
		vm.define('untouched', integer(42)) or { panic(err) }
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err is EvalError
		}
		assert vm.lookup('untouched') or { panic(err) }.whole() == 42
		if _ := vm.lookup('make-point') {
			assert false, source
		}
	}
	mut vm := new()
	assert record_syntax_eval(mut vm, '(if #f (define-record-type point (make-point) point?) 42)').whole() == 42
}

fn test_records_are_available_in_combined_report_and_null_environments() {
	mut vm := new()
	record_syntax_eval(mut vm, '(define define-record-type +)')
	for environment in ['(scheme-report-environment 5)', '(null-environment 5)'] {
		assert record_syntax_eval(mut vm, "(eval '(let ()
		 (define-record-type point (make-point x) point? (x point-x))
		 (point-x (make-point 42))) ${environment})").whole() == 42
	}
	if _ := vm.eval("(eval '(define-record-type point (make-point) point?) (scheme-report-environment 5))") {
		assert false
	} else {
		assert err.msg().contains('does not permit global definitions')
	}
}
