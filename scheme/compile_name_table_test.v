module scheme

import arena
import reader

fn test_builder_without_name_emission_allocates_no_arena_storage() {
	code := &Code{}
	function := &Function{ code: code }
	mut region := arena.new()
	region.push()
	before := region.used()
	builder := Builder{ code: code, function: function }
	assert isnil(builder.table)
	assert region.used() == before
	region.pop()
	region.free()
}

fn assert_compiled_function_has_no_names(function &Function) {
	assert function.names.len == 0 && function.global_slots.len == 0
	for child in function.children { assert_compiled_function_has_no_names(child) }
}

fn test_literal_and_lexical_compilation_never_creates_a_global_name_cache() {
	for source, expected in {
		'42':                             '42'
		'"retained λ😀"':                 '"retained λ😀"'
		"'(a b c)":                       '(a b c)'
		'#(1 "λ😀")':                     '#(1 "λ😀")'
		'(if #t 42 (if))':                '42'
		'((lambda (x) x) 42)':            '42'
		'(let ((x 42)) ((lambda () x)))': '42'
	} {
		code := &Code{ doc: reader.read_all(source) or { panic(err) } }
		mut builder := Builder{ code: code, function: &Function{ code: code } }
		assert isnil(builder.table)
		builder.sequence(code.doc.forms, true)
		builder.emit(.ret, 0, 0, code.doc.forms[0])
		assert isnil(builder.table)
		function := builder.finish_program()
		assert_compiled_function_has_no_names(function)
		mut vm := new()
		mut machine := Machine{ function: function }
		assert write(machine.run(mut vm) or { panic(err) }) or { panic(err) } == expected
	}
}

fn test_sequential_binding_builders_share_first_initializer_name_indices() {
	for source, expected_names in {
		'(begin (let* ((x global) (y (+ x global))) y) global)':                              ['global']
		'(begin (let*-values (((x) (values global)) ((y) (values (+ x global)))) y) global)': [
			'values',
			'global',
		]
	} {
		code := &Code{ doc: reader.read_all(source) or { panic(err) } }
		function := compile_program(code, code.doc.forms)
		// The first initializer and final reference use the same function.
		// A lazy cache lost while copying Builder would duplicate global here.
		assert function.names == expected_names
		assert function.global_slots.len == expected_names.len
		assert function.children.len == 1
		assert function.children[0].names.contains('global')
		mut vm := new()
		vm.define('global', integer(42)) or { panic(err) }
		mut machine := Machine{ function: function }
		assert machine.run(mut vm) or { panic(err) }.whole() == 42
	}
}

fn test_lazily_named_staged_macro_closures_and_diagnostics_remain_valid() {
	mut vm := new()
	vm.define('global', integer(40)) or { panic(err) }
	vm.eval('(define-syntax declare (syntax-rules () ((_ exported)
	 (begin (define (exported n) (let* ((x (+ n global))) (lambda () x)))))))
	 (declare saved)') or { panic(err) }
	closure := vm.call(vm.lookup('saved') or { panic(err) }, [integer(2)]) or { panic(err) }
	vm.eval('(define (bad)\n  (let*-values (((x) (values global))) (+ x #f)))') or { panic(err) }
	for _ in 0 .. 4 { vm.eval('42') or { panic(err) } }
	gc_collect()
	assert vm.call(closure, []) or { panic(err) }.whole() == 42
	if _ := vm.call(vm.lookup('bad') or { panic(err) }, []) {
		assert false
	} else {
		assert err is EvalError
		if err is EvalError {
			assert err.line == 2
		}
	}
}
