module scheme

fn eval_collection_text(mut vm VM, source string) string {
	return write(vm.eval(source) or { panic('${source}: ${err}') }) or { panic(err) }
}

fn test_selected_eval_libraries_preserve_both_pristine_procedure_identities() {
	mut vm := new()
	evaluator := vm.lookup('eval') or { panic(err) }
	constructor := vm.lookup('environment') or { panic(err) }
	vm.eval('(define eval #f) (define environment #f)') or { panic(err) }
	vm.eval('(import (prefix (rnrs eval) r-) (prefix (vile eval) v-)
	 (prefix (scheme eval) s-))') or { panic(err) }
	for prefix in ['r-', 'v-', 's-'] {
		assert eqv(vm.lookup(prefix + 'eval') or { panic(err) }, evaluator)
		assert eqv(vm.lookup(prefix + 'environment') or { panic(err) }, constructor)
	}
	assert !vm.lookup('eval') or { panic(err) }.is_true()
	assert !vm.lookup('environment') or { panic(err) }.is_true()
	assert eval_collection_text(mut vm, "(r-eval '(+ 20 22) (v-environment '(only (scheme base) +)))") == '42'
}

fn test_selected_eval_library_transformations_and_availability_share_existing_catalogs() {
	mut vm := new()
	assert eval_collection_text(mut vm, '(cond-expand ((and (library (rnrs eval))
	 (library (vile eval)) (library (scheme eval))) 42) (else 0))') == '42'
	assert eval_collection_text(mut vm, '(cond-expand ((library (rnrs eval extra)) 0) (else 42))') == '42'
	assert eval_collection_text(mut vm, "(import (rename (except (rnrs eval) environment) (eval run))
	 (rename (only (prefix (vile eval) v-) v-environment) (v-environment scope)))
	 (run '(+ 20 22) (scope '(only (scheme base) +)))") == '42'
	mut seen := 0
	for _, library in vm.libraries.entries {
		if library.name.display in ['(rnrs eval)', '(vile eval)'] {
			assert library.exports.len == 2
			assert library.exports[0].name == 'environment'
			assert library.exports[1].name == 'eval'
			seen++
		}
	}
	assert seen == 2
}

fn test_selected_eval_environment_rejects_binding_changes_and_recovers_after_failure() {
	mut vm := new()
	vm.eval("(import (prefix (rnrs eval) r-)) (define scope (r-environment '(scheme base)))") or { panic(err) }
	for source in ["(r-eval '(define x 1) scope)", "(r-eval '(begin (define x 1) x) scope)",
		"(r-eval '(set! + 0) scope)", "(r-eval 'missing scope)",
		"(r-environment '(only (rnrs eval) missing))", '(r-eval 1 2)',
		"(r-environment '(rnrs eval (6)))"] {
		if value := vm.eval(source) {
			assert false, '${source}: ${value.kind()}'
		}
		assert vm.active.len == 0
		assert eval_collection_text(mut vm, "(r-eval '(+ 20 22) scope)") == '42'
	}
	assert eval_collection_text(mut vm, "(r-eval '(let ((x 1)) (set! x 42) x) scope)") == '42'
}

fn test_selected_eval_preserves_library_state_multiple_values_and_continuation_reentry() {
	mut vm := new()
	vm.eval("(import (prefix (rnrs eval) r-))
	 (define-library (eval state) (export store) (import (scheme base))
	 (begin (define store (vector #f))))
	 (import (eval state))
	 (define scope (r-environment '(scheme base) '(eval state)))") or { panic(err) }
	assert eval_collection_text(mut vm, "(+ 10 (r-eval '(call/cc (lambda (k) (vector-set! store 0 k) 1)) scope))") == '11'
	gc_collect()
	assert eval_collection_text(mut vm, '((vector-ref store 0) 32)') == '42'
	assert eval_collection_text(mut vm, '((vector-ref store 0) 90)') == '100'
	assert eval_collection_text(mut vm, "(call-with-values (lambda () (r-eval '(values 20 22) scope)) +)") == '42'
	assert eval_collection_text(mut vm, "(r-eval '(let () (define x 20) (+ x 22)) scope)") == '42'
}

fn test_selected_eval_works_in_vile_frontend_and_host_environment_api() {
	mut vm := new()
	assert vm.eval_alt('import((prefix,(rnrs,eval),r-))
	 r-eval(quote(+(20,22)),r-environment(quote((only,(scheme,base),+))))') or { panic(err) }.whole() == 42
	spec := vm.eval("'(rnrs eval)") or { panic(err) }
	scope := vm.environment([spec]) or { panic(err) }
	assert eqv(vm.lookup_in(scope, 'eval') or { panic(err) }, vm.lookup('eval') or { panic(err) })
	assert eqv(vm.lookup_in(scope, 'environment') or { panic(err) }, vm.lookup('environment') or { panic(err) })
	assert vm.eval_in('42', scope) or { panic(err) }.whole() == 42
	if _ := vm.eval_in('(define x 1)', scope) {
		assert false
	}
}
