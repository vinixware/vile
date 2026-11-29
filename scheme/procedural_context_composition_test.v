module scheme

// Independent source51 context-composition oracles. Authored, not executed here.
fn review_composed_context(source string) string {
	mut vm := new_with_options(Options{ max_steps: 1000000, max_frames: 24, max_expansions: 128 }) or { panic(err.msg()) }
	return write(vm.eval(source) or { panic('${source}: ${err.msg()}') }) or { panic(err.msg()) }
}

fn test_independent_procedural_identity_preserves_previously_introduced_global_reference() {
	assert review_composed_context('
 (define helper (lambda (n) (+ n 10)))
 (define-syntax id
  (lambda (stx) (syntax-case stx () ((_ e) (syntax e)))))
 (define-syntax wrap
  (lambda (stx)
   (syntax-case stx () ((_ e) (syntax (id (helper e)))))))
 (let ((helper (lambda (n) (+ n 100)))) (wrap 1))') == '11'
}

fn test_independent_procedural_identity_preserves_previously_introduced_lexical_reference() {
	assert review_composed_context('
 (define-syntax id
  (lambda (stx) (syntax-case stx () ((_ e) (syntax e)))))
 (let ((helper (lambda (n) (+ n 10))))
  (let-syntax ((wrap
    (lambda (stx)
     (syntax-case stx () ((_ e) (syntax (id (helper e))))))))
   (let ((helper (lambda (n) (+ n 100)))) (wrap 1))))') == '11'
}

fn test_independent_procedural_identity_preserves_legacy_introduced_reference() {
	assert review_composed_context('
 (define helper (lambda (n) (+ n 10)))
 (define-syntax id
  (lambda (stx) (syntax-case stx () ((_ e) (syntax e)))))
 (define-syntax wrap (syntax-rules () ((_ e) (id (helper e)))))
 (let ((helper (lambda (n) (+ n 100)))) (wrap 1))') == '11'
}

fn test_independent_datum_to_syntax_uses_original_context_of_rehydrated_introduced_anchor() {
	assert review_composed_context("
 (define-syntax manufacture
  (lambda (stx)
   (syntax-case stx ()
    ((_ template) (datum->syntax (syntax template) 'helper)))))
 (let ((helper 10))
  (let-syntax ((emit (lambda (stx) (syntax (manufacture anchor)))))
   (let ((helper 20)) (emit))))") == '10'
}

fn test_independent_datum_to_syntax_keeps_original_context_through_repeated_identity_macros() {
	assert review_composed_context("
 (define-syntax id
  (lambda (stx) (syntax-case stx () ((_ e) (syntax e)))))
 (define-syntax manufacture
  (lambda (stx)
   (syntax-case stx ()
    ((_ template) (datum->syntax (syntax template) 'helper)))))
 (let ((helper 10))
  (let-syntax ((emit
    (lambda (stx) (syntax (id (id (manufacture anchor)))))))
   (let ((helper 20)) (emit))))") == '10'
}
