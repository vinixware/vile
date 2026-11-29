module scheme

import arena
import reader

fn test_circular_syntax_rules_patterns_and_templates_fail_before_tree_walks() {
	mut vm := new_with_options(Options{ max_steps: 2000, max_expansions: 1000 }) or { panic(err) }
	for source in [
		'(define-syntax bad (syntax-rules () (#1=(_ . #1#) 42)))',
		'(define-syntax bad (syntax-rules () ((_ #1=#(#1#)) 42)))',
		'(define-syntax bad (syntax-rules () ((_) #1=(42 . #1#))))',
		'(define-syntax bad (syntax-rules () ((_) #1=#(#1#))))',
		"(define-syntax bad (syntax-rules () ((_) '#1=(42 . #1#))))",
	] {
		if _ := vm.eval('\n' + source) {
			assert false, source
		} else {
			assert err is EvalError
			assert err.msg().contains('circular syntax-rules transformer'), err.msg()
			if err is EvalError {
				assert err.line == 2
			}
		}
		assert vm.active.len == 0
		assert vm.eval('42') or { panic(err.msg()) }.whole() == 42
		if _ := vm.lookup('bad') {
			assert false
		}
	}
}

fn test_shared_acyclic_transformer_fragments_and_captured_cyclic_data_remain_valid() {
	mut vm := new()
	assert write(vm.eval('(define-syntax shared (syntax-rules () ((_ x) (list #1=(+ x 1) #1#))))
 (shared 20)') or { panic(err.msg()) }) or { panic(err.msg()) } == '(21 21)'
	assert vm.eval('(define-syntax literal (syntax-rules () ((_ x) (quote x))))
 (define datum (literal #1=(42 . #1#))) (eq? datum (cdr datum))') or { panic(err.msg()) }.is_true()
	assert vm.eval('(define-syntax ignore (syntax-rules () ((_ . ignored) 43)))
 (ignore #1=(begin #1#))') or { panic(err.msg()) }.whole() == 43
}

fn test_frozen_transformer_validation_releases_all_its_private_scratch() {
	mut region := arena.new()
	region.push()
	mut vm := new()
	doc := reader.read_all('(#1=(a b) #1#)') or { panic(err.msg()) }
	mut code := vm.new_code(doc, vm.next_context(), unsafe { nil }, '')
	mut builder := Builder{ code: code, function: &Function{ code: code } }
	tree, _ := builder.freeze_syntax(doc.forms) or { panic(err.msg()) }
	before := region.used()
	for _ in 0 .. 1000 { tree.require_finite_transformer() or { panic(err.msg()) } }
	assert region.used() == before
	region.pop()
	region.free()
}
