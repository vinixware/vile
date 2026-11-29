module scheme

fn test_procedural_syntax_selected_libraries_share_pristine_procedures() {
	mut vm := new()
	assert vm.eval('(import (prefix (vile syntax-case) v:) (prefix (rnrs syntax-case) r:))
 (and (eq? v:syntax->datum r:syntax->datum) (eq? v:identifier? r:identifier?))') or { panic(err) }.is_true()
	assert vm.eval('(import (scheme base) (rename (vile syntax-case) (syntax stx) (syntax-case sc)))
 (syntax->datum (sc (quote (42)) () ((x) (stx x))))') or { panic(err) }.as_integer() or { panic(err) } == 42
}

fn test_procedural_syntax_r7rs_library_bodies_export_closures_with_captured_syntax() {
	mut vm := new()
	value := vm.eval('(define-library (test syntax)
  (import (scheme base) (vile syntax-case)) (export extract)
  (begin (define (extract xs) (syntax-case xs () ((x y) (lambda () (syntax->datum (syntax (y x)))))))))
 (import (test syntax)) (define saved (extract (quote (1 2)))) (saved)') or { panic(err) }
	assert write(value) or { panic(err) } == '(2 1)'
}

fn test_procedural_syntax_vile_frontend_lowers_to_the_same_runtime() {
	mut vm := new()
	assert vm.eval_alt('syntax->datum(syntax-case(42, (), (x, syntax(x))))') or { panic(err) }.as_integer() or { panic(err) } == 42
	assert vm.eval_alt('syntax->datum(syntax-case(42, (), (x, #f, 0), (x, #t, syntax(x))))') or { panic(err) }.as_integer() or { panic(err) } == 42
}

fn test_procedural_syntax_native_procedures_validate_arity_and_identifier_domains() {
	for source in ['(identifier?)', '(identifier? 1 2)', '(bound-identifier=? (syntax x) 1)',
		'(free-identifier=? 1 (syntax x))', '(syntax->datum)', '(datum->syntax 1 2)'] {
		mut vm := new()
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err is EvalError
		}
	}
}
