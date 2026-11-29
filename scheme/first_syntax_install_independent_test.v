module scheme

import reader

// Compiler reuse regression, not a claim that the public staged evaluator
// reuses stale Code: compile_source_form normally constructs a fresh child.
fn test_independent_same_code_first_syntax_install_updates_head_expansion_gate() {
	for namespaced in [false, true] {
		mut vm := new()
		environment := vm.new_environment() or { panic(err.msg()) }
		space := if namespaced {
			vm.environment_space(environment) or { panic(err.msg()) }
		} else {
			unsafe { &Namespace(nil) }
		}
		doc := reader.read_all('(late-installed)') or { panic(err.msg()) }
		code := vm.new_code(doc, vm.next_context(), space, '')
		assert !code.has_syntax
		assert isnil(code.syntax_base)
		if namespaced {
			vm.eval_in('(define-syntax late-installed (syntax-rules () ((_) 42)))', environment) or { panic(err.msg()) }
		} else {
			vm.eval('(define-syntax late-installed (syntax-rules () ((_) 42)))') or { panic(err.msg()) }
		}
		// Do not call resolve_binding/capture_context before compilation: those may
		// refresh a table and incidentally warm the gate, hiding this counterexample.
		function := compile_program(code, doc.forms)
		procedure := procedure_value(&Procedure{ mode: .closure, owner: vm.owner, function: function })
		assert (vm.call(procedure, []) or { panic(err.msg()) }).as_integer() or { panic(err.msg()) } == 42
	}
}

fn test_independent_late_official_syntax_table_does_not_override_explicit_custom_table() {
	mut vm := new()
	doc := reader.read_all('(late-installed)') or { panic(err.msg()) }
	mut code := vm.new_code(doc, vm.next_context(), unsafe { nil }, '')
	custom := &SyntaxBindings{}
	code.syntax_base = custom
	mut builder := Builder{ code: code, function: &Function{ code: code } }
	vm.eval('(define-syntax late-installed (syntax-rules () ((_) 42)))') or { panic(err.msg()) }
	assert voidptr(code.syntax_base) == voidptr(custom)
	assert !builder.known_global('late-installed')
	assert builder.resolve_binding('late-installed').kind == .global
	assert builder.expand_syntax_head(doc.forms[0]) or { panic(err.msg()) } == doc.forms[0]
	assert voidptr(code.syntax_base) == voidptr(custom)
	code.release_compile_borrows()
}
