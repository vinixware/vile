module scheme

import reader

fn test_source_compilation_borrows_macro_bindings_and_uses_an_overlay_for_redefinitions() {
	mut vm := new()
	vm.eval('(define-syntax answer (syntax-rules () ((_) 42)))') or { panic(err) }
	mut code := vm.new_code(reader.read_all('(answer)') or { panic(err) }, vm.next_context(), unsafe { nil }, '')
	assert voidptr(code.syntax_base) == voidptr(vm.syntax)
	assert isnil(code.generated)
	function := compile_program(code, code.doc.forms)
	assert isnil(code.syntax_base)
	assert code.generated.globals.len == 0
	mut machine := Machine{ function: function }
	assert machine.run(mut vm) or { panic(err) }.as_integer() or { panic(err) } == 42
	assert vm.eval('(define answer 43) answer') or { panic(err) }.as_integer() or { panic(err) } == 43
}

fn test_macro_table_overlay_masks_a_transformer_before_its_initializer_is_compiled() {
	mut vm := new()
	vm.eval('(define-syntax name (syntax-rules () ((_) 99)))') or { panic(err) }
	if _ := vm.eval('(define name (name))') {
		assert false
	} else {
		assert err.msg().contains('unbound variable name'), err.msg()
	}
	// A failed initializer has not replaced the persistent transformer.
	assert vm.eval('(name)') or { panic(err) }.as_integer() or { panic(err) } == 99
	vm.eval('(define name +)') or { panic(err) }
	assert vm.eval('(name 20 22)') or { panic(err) }.as_integer() or { panic(err) } == 42
}

fn test_staged_macro_generated_definitions_keep_private_globals_between_forms() {
	mut vm := new()
	assert vm.eval('(define-syntax private-value
	 (syntax-rules () ((_ exported)
	  (begin (define hidden 42) (define (exported) hidden)))))
	 (private-value get) (get)') or { panic(err) }.whole() == 42
	if _ := vm.lookup('hidden') {
		assert false
	}
	assert vm.eval('(define-syntax private-functions
	 (syntax-rules () ((_ exported)
	  (begin (define (first x) (second x)) (define (second x) (+ x 1))
	   (define (exported x) (first x))))))
	 (private-functions increment) (increment 41)') or { panic(err) }.whole() == 42
	assert vm.eval('(define-syntax private-macro
	 (syntax-rules () ((_ exported)
	  (begin (define-syntax hidden-macro (syntax-rules () ((_) 42)))
	   (define (exported) (hidden-macro))))))
	 (private-macro macro-reader) (macro-reader)') or { panic(err) }.whole() == 42
}
