module scheme

// Independent late-global identity oracles, researched against R6RS12.4/12.5
// and bounded Guile3.0.11 probes. Not compiled/executed on Vile here.
fn review_late_vm() &VM {
	return new_with_options(Options{ max_steps: 1000000, max_frames: 32, max_expansions: 128 }) or { panic(err.msg()) }
}

fn review_late_text(mut vm VM, source string) string {
	return write(vm.eval(source) or { panic('${source}: ${err.msg()}') }) or { panic(err.msg()) }
}

fn review_late_free(mut vm VM, left Value, right Value) bool {
	predicate := vm.lookup('free-identifier=?') or { panic(err.msg()) }
	return (vm.call(predicate, [left, right]) or { panic(err.msg()) }).is_true()
}

fn test_independent_late_root_variable_updates_saved_ids_and_both_literal_matching_paths() {
	mut vm := review_late_vm()
	vm.eval('(define saved-id (syntax future-token))
 (define old-check (lambda (input)
  (syntax-case input (future-token) (future-token #t) (_ #f))))
 (define-syntax literal-check
  (lambda (stx) (syntax-case stx (future-token)
   ((_ future-token) (syntax #t)) ((_ other) (syntax #f)))))') or { panic(err.msg()) }
	assert review_late_text(mut vm, '(define future-token 42)
  (list (free-identifier=? saved-id (syntax future-token))
        (old-check (syntax future-token)) (old-check saved-id)
        (literal-check future-token)
        (let ((future-token 99)) (literal-check future-token)))') == '(#t #t #t #t #f)'
}

fn test_independent_late_ordinary_introduced_identifier_is_not_blocked_by_positive_marks() {
	mut vm := review_late_vm()
	vm.eval('(define-syntax make-id (lambda (stx) (syntax (syntax future-token))))
 (define saved-introduced (make-id))') or { panic(err.msg()) }
	assert review_late_text(mut vm, '(define future-token 42)
  (list (free-identifier=? saved-introduced (syntax future-token))
        (bound-identifier=? saved-introduced (syntax future-token)))') == '(#t #f)'
}

fn test_independent_late_root_syntax_binding_updates_saved_identifier_and_literal() {
	mut vm := review_late_vm()
	vm.eval('(define saved-id (syntax future-keyword))
 (define-syntax literal-check
  (lambda (stx) (syntax-case stx (future-keyword)
   ((_ future-keyword) (syntax #t)) ((_ other) (syntax #f)))))') or { panic(err.msg()) }
	assert review_late_text(mut vm, '(define-syntax future-keyword (syntax-rules () ((_) 42)))
  (list (free-identifier=? saved-id (syntax future-keyword))
        (literal-check future-keyword))') == '(#t #t)'
}

fn test_independent_late_global_resolution_preserves_earlier_lexical_locations() {
	mut vm := review_late_vm()
	vm.eval('(define saved-root (syntax future-token))
 (define saved-lexical (let ((future-token 1)) (syntax future-token)))') or { panic(err.msg()) }
	assert review_late_text(mut vm, '(define future-token 42)
  (list (free-identifier=? saved-root (syntax future-token))
        (free-identifier=? saved-lexical (syntax future-token))
        (bound-identifier=? saved-lexical (syntax future-token)))') == '(#t #f #t)'
}

fn test_independent_late_global_t_never_captures_marked_generated_temporaries() {
	mut vm := review_late_vm()
	vm.eval("(define temporaries (generate-temporaries '(a b)))
 (define a (car temporaries)) (define b (cadr temporaries))
 (define a-copy (datum->syntax a (syntax->datum a)))") or { panic(err.msg()) }
	assert review_late_text(mut vm, '(define t 99)
  (list (free-identifier=? a a-copy)
        (bound-identifier=? a a-copy)
        (free-identifier=? a b)
        (free-identifier=? a (syntax t))
        (free-identifier=? a-copy (syntax t)))') == '(#t #t #f #f #f)'
}

fn test_independent_late_global_resolution_preserves_definition_site_import_locations() {
	mut vm := review_late_vm()
	vm.eval('(define-library (edge late-a) (export token) (import (scheme base))
  (begin (define token 1)))
 (define-library (edge late-b) (export token) (import (scheme base))
  (begin (define token 1)))
 (import (prefix (edge late-a) a:) (rename (edge late-a) (token alias-a))
         (prefix (edge late-b) b:))
 (define saved-import (syntax a:token))') or { panic(err.msg()) }
	assert review_late_text(mut vm, '(define token 99)
  (list (free-identifier=? saved-import (syntax alias-a))
        (free-identifier=? saved-import (syntax b:token))
        (free-identifier=? saved-import (syntax token))
        (list a:token b:token token))') == '(#t #f #f (1 1 99))'
}

fn test_independent_late_global_resolution_uses_original_namespace_not_current_root() {
	mut vm := review_late_vm()
	left := vm.new_environment() or { panic(err.msg()) }
	right := vm.new_environment() or { panic(err.msg()) }
	left_before := vm.eval_in('(syntax same-name)', left) or { panic(err.msg()) }
	right_before := vm.eval_in('(syntax same-name)', right) or { panic(err.msg()) }
	assert review_late_free(mut vm, left_before, right_before)
	vm.define_in(left, 'same-name', integer(1)) or { panic(err.msg()) }
	left_after := vm.eval_in('(syntax same-name)', left) or { panic(err.msg()) }
	assert review_late_free(mut vm, left_before, left_after)
	assert !review_late_free(mut vm, right_before, left_after)
	vm.define('same-name', integer(1)) or { panic(err.msg()) }
	root := vm.eval('(syntax same-name)') or { panic(err.msg()) }
	assert !review_late_free(mut vm, left_before, root)
	assert !review_late_free(mut vm, right_before, root)
	vm.define_in(right, 'same-name', integer(1)) or { panic(err.msg()) }
	right_after := vm.eval_in('(syntax same-name)', right) or { panic(err.msg()) }
	assert review_late_free(mut vm, right_before, right_after)
	assert !review_late_free(mut vm, left_before, right_after)
	assert !review_late_free(mut vm, left_after, right_after)
}

fn test_independent_late_global_literals_use_same_rule_in_legacy_syntax_rules() {
	mut vm := review_late_vm()
	vm.eval('(define-syntax literal-check (syntax-rules (future-token)
  ((_ future-token) #t) ((_ other) #f)))') or { panic(err.msg()) }
	assert review_late_text(mut vm, '(literal-check future-token)') == '#t'
	assert review_late_text(mut vm, '(define future-token 42)
  (list (literal-check future-token)
        (let ((future-token 99)) (literal-check future-token)))') == '(#t #f)'
}

fn test_independent_late_global_resolution_distinguishes_external_escaped_names_from_private_labels() {
	for lexeme in ['||', r'|\x0;~tuser|', '|a/b|', '|MiXeD|'] {
		mut vm := review_late_vm()
		source := '#!no-fold-case (syntax ' + lexeme + ')'
		before := vm.eval(source) or { panic(err.msg()) }
		vm.define(lexeme, integer(42), fold_case: false) or { panic(err.msg()) }
		after := vm.eval(source) or { panic(err.msg()) }
		assert review_late_free(mut vm, before, after), lexeme
	}
}

fn test_independent_late_marked_private_forward_binding_never_retargets_public_same_name() {
	mut vm := review_late_vm()
	vm.eval('(define-syntax private-forward
  (syntax-rules () ((_ first second)
   (begin (define (first) (syntax private-token))
          (define private-token 42)
          (define (second) (syntax private-token))))))
 (private-forward first-private second-private)') or { panic(err.msg()) }
	assert review_late_text(mut vm, '(free-identifier=? (first-private) (second-private))') == '#t'
	assert review_late_text(mut vm, '(define private-token 99)
  (list (free-identifier=? (first-private) (second-private))
        (free-identifier=? (first-private) (syntax private-token)))') == '(#t #f)'
}
