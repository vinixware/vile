module scheme

import reader

fn test_body_preparation_restores_outer_keywords_and_borrows_cached_lists() {
	mut code := &Code{ doc: reader.read_all('(begin (define kept "retained λ😀") kept)
		(begin (define define 3) define)') or { panic(err) } }
	function := &Function{ code: code }
	mut outer := &SyntaxBindings{}
	outer.entries['outer-key'.clone()] = SyntaxBinding{ kind: .keyword, name: 'retained-keyword'.clone() }
	mut builder := Builder{ code: code, function: function, scope: new_compile_scope(Scope{ function: function }), body_keywords: outer }
	first := code.doc.forms[0]
	cached := code.nodes(first) or { panic(err) }
	prepared := builder.prepare_body([first]) or { panic(err) }
	assert prepared.len == 2 && prepared.data != cached.data
	assert voidptr(builder.body_keywords) == voidptr(outer)
	assert outer.entries['outer-key'].name == 'retained-keyword'
	assert code.datum(prepared[0]) or { panic(err) }.tag == .pair
	unsafe { prepared.free() }
	// Cursor items borrow these Code-owned arrays, including the begin view.
	assert (code.nodes(first) or { panic(err) }).data == cached.data
	assert write(code.datum(cached[1]) or { panic(err) }) or { panic(err) } == '(define kept "retained λ😀")'
	builder.scope = new_compile_scope(Scope{ function: function })
	if _ := builder.prepare_body([code.doc.forms[1]]) {
		assert false
	} else {
		assert err.msg().contains('shadows a keyword'), err.msg()
	}
	assert voidptr(builder.body_keywords) == voidptr(outer)
	assert outer.entries['outer-key'].name == 'retained-keyword'
	builder.scope = new_compile_scope(Scope{ function: function })
	retried := builder.prepare_body([first]) or { panic(err) }
	assert retried.len == 2
	unsafe { retried.free() }
}

fn test_body_cleanup_keeps_generated_callback_payloads_after_failed_compilation() {
	mut vm := new()
	vm.eval('(define-syntax install (syntax-rules () ((_ name) (begin
		(define payload "retained λ😀") (define name (lambda () payload))))))
		(define kept (let () (install callback) callback))') or { panic(err) }
	for _ in 0 .. 3 {
		if _ := vm.eval('(let () (begin (define begin 1)) begin)') {
			assert false
		} else {
			assert err.msg().contains('shadows a keyword'), err.msg()
		}
		gc_collect()
		assert (vm.eval('(kept)') or { panic(err) }).text() == 'retained λ😀'
		assert (vm.eval_alt('kept()') or { panic(err) }).text() == 'retained λ😀'
	}
}
