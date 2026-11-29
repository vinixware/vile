module scheme

import arena
import os
import reader
import time

fn test_compiler_list_buffers_borrow_the_arena_without_copying_or_capturing_values_and_errors() {
	mut code := &Code{ doc: reader.read_all('(' + 'x '.repeat(4096) + ') (x . y) "retained λ😀"') or { panic(err) } }
	code.list_scratch_enabled = true
	nodes := code.nodes(code.doc.forms[0]) or { panic(err) }
	storage := code.list_scratch or { panic('missing list scratch arena') }
	assert nodes.len == 4096
	assert storage.owns(nodes.data)
	cached := code.nodes(code.doc.forms[0]) or { panic(err) }
	assert nodes.data == cached.data
	assert code.lists[code.doc.forms[0]].data == nodes.data
	// Geometric buffer growth is held in one bounded owner and bulk released.
	assert storage.used() >= nodes.len * int(sizeof(reader.NodeId))
	assert storage.used() < nodes.len * int(sizeof(reader.NodeId)) * 3
	assert !storage.is_current()
	name := code.name(nodes[0]) or { panic(err) }
	value := code.datum(code.doc.forms[2]) or { panic(err) }
	assert !storage.owns(name.str)
	assert !storage.owns(value.text().str)
	mut retained_error := EvalError{}
	if _ := code.nodes(code.doc.forms[1]) {
		assert false
	} else {
		assert err is EvalError
		if err is EvalError { retained_error = err }
	}
	assert !storage.owns(retained_error.message.str)
	assert !storage.is_current()
	code.release_list_scratch(none, false)
	assert !code.list_scratch_enabled && code.list_scratch == none && code.lists.len == 0
	assert name == 'x'
	assert value.text() == 'retained λ😀'
	assert retained_error.msg() == 'expected a proper syntax list'
}

fn test_scalar_forms_and_empty_lists_do_not_create_a_scratch_arena() {
	mut code := &Code{ doc: reader.read_all('42 "retained λ😀" () #(1 2 3)') or { panic(err) } }
	code.list_scratch_enabled = true
	function := &Function{ code: code }
	mut builder := Builder{ code: code, function: function }
	for id in code.doc.forms {
		builder.expression(id, false)
		assert code.list_scratch == none
	}
	assert code.nodes(reader.nil_node) or { panic(err) }.len == 0
	assert code.list_scratch == none
	code.release_list_scratch(none, false)
	assert code.list_scratch == none
	assert !code.list_scratch_enabled && code.list_scratch == none
}

fn test_tiny_list_scratch_capacity_is_bounded_and_freed_after_use() {
	for count in [1, 2, 3, 8] {
		mut code := &Code{ doc: reader.read_all('(' + 'x '.repeat(count) + ')') or { panic(err) } }
		code.list_scratch_enabled = true
		nodes := code.nodes(code.doc.forms[0]) or { panic(err) }
		storage := code.list_scratch or { panic('missing list scratch arena') }
		assert nodes.len == count && storage.owns(nodes.data)
		// A tiny list reserves a whole initial chunk, even when it only needs
		// a few scalar cells. The chunk is returned at this scope's end.
		assert storage.capacity() == 1024
		assert storage.used() >= nodes.cap * int(sizeof(reader.NodeId))
		assert storage.used() <= storage.capacity()
		code.release_list_scratch(none, false)
		assert code.list_scratch == none
	}
}

fn test_nested_same_code_compilation_restores_the_outer_list_arena() {
	mut code := &Code{ doc: reader.read_all('(outer x y) (list 42)') or { panic(err) } }
	code.list_scratch_enabled = true
	outer_nodes := code.nodes(code.doc.forms[0]) or { panic(err) }
	outer_storage := code.list_scratch or { panic('missing outer list scratch arena') }
	function := compile_program(code, [code.doc.forms[1]])
	assert code.list_scratch_enabled
	restored := code.list_scratch or { panic('outer list scratch arena was not restored') }
	assert restored.owns(outer_nodes.data) && outer_storage.owns(outer_nodes.data)
	assert outer_nodes[0] == code.node(code.doc.forms[0]) or { panic(err) }.car
	code.release_list_scratch(none, false)
	assert !code.list_scratch_enabled && code.list_scratch == none
	mut vm := new()
	mut machine := Machine{ function: function }
	assert write(machine.run(mut vm) or { panic(err) }) or { panic(err) } == '(42)'
}

fn test_empty_staged_forms_release_nested_scratch_without_freeing_the_outer_owner_twice() {
	directory := os.join_path(os.temp_dir(), 'vile-empty-scratch-${os.getpid()}-${time.sys_mono_now()}')
	os.mkdir_all(directory) or { panic(err) }
	defer { os.rmdir_all(directory) or {} }
	os.write_file(os.join_path(directory, 'empty.scm'), '') or { panic(err) }
	mut vm := new()
	vm.eval('(define-syntax empty-stage (syntax-rules () ((_) (begin))))') or { panic(err) }
	for source in ['(begin)', '(cond-expand (scratch-feature-that-does-not-exist))',
		'(include "empty.scm")', '(empty-stage)'] {
		doc := reader.read_all(source) or { panic(err) }
		parent := vm.new_code(doc, vm.next_context(), unsafe { nil }, os.join_path(directory, 'entry.scm'))
		mut compiler := Machine{ function: source_program(parent, doc.forms, false) }
		function := compiler.compile_source_form(mut vm, doc.forms[0]) or { panic(err) }
		assert !function.code.list_scratch_enabled && function.code.list_scratch == none
		assert function.code.lists.len == 0
		mut machine := Machine{ function: function }
		assert machine.run(mut vm) or { panic(err) }.kind() == .unspecified
	}
}

fn test_compilation_releases_list_scratch_before_closures_and_failures_escape() {
	mut vm := new()
	mut code := &Code{ doc: reader.read_all('(lambda (x) (list x "retained λ😀" (quote (a b c))))') or { panic(err) } }
	function := compile_program(code, code.doc.forms)
	assert !code.list_scratch_enabled && code.list_scratch == none && code.lists.len == 0
	mut machine := Machine{ function: function }
	closure := machine.run(mut vm) or { panic(err) }
	assert write(vm.call(closure, [integer(42)]) or { panic(err) }) or { panic(err) } == '(42 "retained λ😀" (a b c))'
	mut invalid := &Code{ doc: reader.read_all('\n  (if #t)') or { panic(err) }, source_path: '/virtual/retained.scm' }
	failure_function := compile_program(invalid, invalid.doc.forms)
	assert !invalid.list_scratch_enabled && invalid.list_scratch == none && invalid.lists.len == 0
	mut failure_machine := Machine{ function: failure_function }
	if _ := failure_machine.run(mut vm) {
		assert false
	} else {
		assert err is EvalError
		if err is EvalError {
			assert err.source_path == '/virtual/retained.scm'
			assert err.line == 2 && err.column == 3
			assert err.msg().contains('if')
		}
	}
}

fn test_staged_compiler_releases_list_scratch_for_begin_cond_expand_include_and_macro_drivers() {
	directory := os.join_path(os.temp_dir(), 'vile-compile-scratch-${os.getpid()}-${time.sys_mono_now()}')
	os.mkdir_all(directory) or { panic(err) }
	defer { os.rmdir_all(directory) or {} }
	os.write_file(os.join_path(directory, 'included.scm'), '(define kept (lambda () "included λ😀")) (kept)') or { panic(err) }
	mut vm := new()
	vm.eval('(define-syntax staged (syntax-rules () ((_ exported x) (begin (define exported (lambda () x)) (exported)))))') or { panic(err) }
	for source, expected in {
		'(begin (define kept (lambda () 42)) (kept))':              '42'
		'(cond-expand (else (define kept (lambda () 43)) (kept)))': '43'
		'(include "included.scm")':                                 '"included λ😀"'
		'(staged kept "generated λ😀")':                            '"generated λ😀"'
	} {
		doc := reader.read_all(source) or { panic(err) }
		parent := vm.new_code(doc, vm.next_context(), unsafe { nil }, os.join_path(directory, 'entry.scm'))
		mut compiler := Machine{ function: source_program(parent, doc.forms, false) }
		function := compiler.compile_source_form(mut vm, doc.forms[0]) or { panic(err) }
		assert !function.code.list_scratch_enabled && function.code.list_scratch == none && function.code.lists.len == 0
		assert function.instructions[0].op == .source_form
		mut machine := Machine{ function: function }
		assert write(machine.run(mut vm) or { panic(err) }) or { panic(err) } == expected
		assert write(vm.call(vm.lookup('kept') or { panic(err) }, []) or { panic(err) }) or { panic(err) } == expected
	}
}

fn test_staged_compiler_early_errors_leave_the_enclosing_allocator_current_and_diagnostics_alive() {
	mut enclosing := arena.new(chunk_size: 1024)
	defer { enclosing.free() }
	mut vm := new()
	for source in ['(include 42)', '(include "missing-compile-scratch.scm")',
		'(cond-expand (else 1) (else 2))'] {
		doc := reader.read_all(source) or { panic(err) }
		code := vm.new_code(doc, vm.next_context(), unsafe { nil }, '')
		mut machine := Machine{ function: source_program(code, doc.forms, false) }
		enclosing.push()
		if _ := machine.compile_source_form(mut vm, doc.forms[0]) {
			assert false
		} else {
			assert enclosing.is_current()
			assert err is EvalError
			enclosing.pop()
			assert err.msg().len > 0
		}
	}
}

fn test_staged_macro_library_and_continuation_lifetimes_survive_scratch_release() {
	mut vm := new()
	assert write(vm.eval('(define saved #f) (define visits 0)
	 (define-syntax declarations (syntax-rules () ((_)
	  (begin (define-library (scratch retained) (export get)
	    (import (scheme base)) (begin (define (get) "library λ😀")))
	   (call/cc (lambda (k) (set! saved k) 0))
	   (set! visits (+ visits 1))))))
	 (declarations) (import (scratch retained)) (list visits (get))') or { panic(err) }) or { panic(err) } == '(1 "library λ😀")'
	continuation := vm.lookup('saved') or { panic(err) }
	code := continuation.procedure_pointer().continuation.function.code
	assert !code.list_scratch_enabled && code.list_scratch == none && code.lists.len == 0
	assert write(vm.call(continuation, [integer(0)]) or { panic(err) }) or { panic(err) } == '(2 "library λ😀")'
	assert vm.eval('(get)') or { panic(err) }.text() == 'library λ😀'
}
