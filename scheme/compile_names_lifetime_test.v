module scheme

import reader

fn test_finished_compilation_keeps_emitted_names_and_escaped_closures_alive() {
	doc := reader.read_all('((lambda (input) (let* ((first (+ input external)) (last (+ first 1))) (lambda () (+ last external)))) 20)') or { panic(err) }
	code := &Code{ doc: doc }
	mut vm := new()
	vm.define('external', integer(10)) or { panic(err) }
	mut retained := []Value{}
	// Reusing a Code must neither reuse consumed map backing nor free an
	// earlier function's names, lexical locations or global-slot cache.
	for _ in 0 .. 8 {
		function := compile_program(code, doc.forms)
		mut machine := Machine{ function: function }
		retained << machine.run(mut vm) or { panic(err) }
	}
	gc_collect()
	for closure in retained {
		assert (vm.call(closure, []) or { panic(err) }).whole() == 41
	}
	vm.define('external', integer(11)) or { panic(err) }
	for closure in retained {
		assert (vm.call(closure, []) or { panic(err) }).whole() == 42
	}
}

fn test_child_compiler_cleanup_preserves_borrowed_scope_and_detached_context() {
	parent_code := &Code{}
	parent_function := &Function{ code: parent_code }
	mut outer := new_compile_scope(Scope{ function: parent_function })
	outer.declare('outer-λ😀')
	child_code := &Code{}
	child_function := &Function{ code: child_code }
	mut inner := new_compile_scope(Scope{ parent: outer, function: child_function })
	inner.declare('inner-λ😀')
	context := capture_lexical_syntax_context(inner) or { panic(err) }
	mut child := Builder{ code: child_code, function: child_function, scope: inner }
	child.name_index('retained-global-λ😀')
	child.finish_program()
	// A nested transformer can finish while its parent compiler still needs
	// its own names and declarations. Only the child's own objects may die.
	depth, slot := outer.resolve('outer-λ😀') or { panic('borrowed parent scope was cleared') }
	assert depth == 0 && slot == 0
	assert outer.declare('later') == 1
	mut parent := Builder{ code: parent_code, function: parent_function, scope: outer }
	parent.finish_program()
	gc_collect()
	assert child_function.names == ['retained-global-λ😀']
	outer_binding := lexical_syntax_context_binding(context, 'outer-λ😀') or { panic('detached outer name was lost') }
	inner_binding := lexical_syntax_context_binding(context, 'inner-λ😀') or { panic('detached inner name was lost') }
	assert outer_binding.kind == .lexical && outer_binding.slot == 0
	assert inner_binding.kind == .lexical && inner_binding.slot == 0
	assert !same_syntax_binding(outer_binding, inner_binding)
	assert isnil(outer_binding.function) && isnil(inner_binding.function)
	assert lexical_syntax_context_binding(context, 'later') == none
}
