module scheme

import reader

fn r7rs_syntax_text(source string) string {
	mut vm := new_with_options(Options{ max_steps: 0 }) or { panic(err) }
	return write(vm.eval(source) or { panic('${source}: ${err}') }) or { panic(err) }
}

fn test_r7rs_wildcards_do_not_capture_and_literals_override_them() {
	for source, expected in {
		'(define-syntax m (syntax-rules () ((_ _ _ x) x))) (m a b 42)':                                                  '42'
		'(define-syntax m (syntax-rules () ((_ (_ ...)) 42))) (m (a b c))':                                              '42'
		'(define-syntax m (syntax-rules () ((_ #(_ ... x)) x))) (m #(a b 42))':                                          '42'
		'(define-syntax m (syntax-rules () ((_ _) (quote _)))) (m hello)':                                               '_'
		'(let ((_ 42)) (let-syntax ((m (syntax-rules () ((_ _) _)))) (let ((_ 99)) (m anything))))':                     '42'
		'(define-syntax m (syntax-rules (_) ((_ _) #t) ((_ x) #f))) (list (m _) (m x))':                                 '(#t #f)'
		'(let ((_ 1)) (let-syntax ((m (syntax-rules (_) ((_ _) #t) ((_ x) #f))))
		 (list (m _) (let ((_ 2)) (m _)))))': '(#t #f)'
	} {
		assert r7rs_syntax_text(source) == expected, source
	}
}

fn test_r7rs_custom_ellipsis_and_literal_marker_precedence_preserve_binding_identity() {
	for source, expected in {
		'(define-syntax m (syntax-rules ::: () ((_ x :::) (quote (x :::))))) (m 1 2 3)':                                                                                                             '(1 2 3)'
		'(define-syntax m (syntax-rules ::: () ((_ ... x :::) (quote (... (x :::)))))) (m head 1 2)':                                                                                                '(head (1 2))'
		'(define-syntax m (syntax-rules ::: (...) ((_ ... x :::) (quote (x :::))))) (m ... 1 2)':                                                                                                    '(1 2)'
		'(define-syntax m (syntax-rules (...) ((_ ...) 42))) (m ...)':                                                                                                                               '42'
		'(define-syntax m (syntax-rules (...))) 42':                                                                                                                                                 '42'
		'(define-syntax m (syntax-rules (...) ((_ ...) (quote ...)))) (m ...)':                                                                                                                      '...'
		'(define-syntax m (syntax-rules ::: (:::) ((_ ::: x) (quote (::: x))) ((_ a b) #f)))
		 (list (m ::: 42) (m other 42))':                                                                     '((::: 42) #f)'
		'(let ((... 1)) (let-syntax ((m (syntax-rules (...) ((_ ...) #t) ((_ x) #f))))
		 (list (m ...) (let ((... 2)) (m ...)))))':                                                                 '(#t #f)'
		'(let ((::: 1)) (let-syntax ((m (syntax-rules ::: (:::) ((_ :::) #t) ((_ x) #f))))
		 (list (m :::) (let ((::: 2)) (m :::)))))':                                                             '(#t #f)'
		'(let ((::: 999)) (let-syntax ((m (syntax-rules ::: () ((_ x :::) (quote (x :::))))))
		 (let ((::: 888)) (m 1 2))))':                                                                       '(1 2)'
		'(define-syntax make (syntax-rules () ((_ name captured)
		 (define-syntax name (syntax-rules ::: () ((_ captured x :::) (quote (captured (x :::)))))))))
		 (make made :::) (made 99 a b)': '(99 (a b))'
	} {
		assert r7rs_syntax_text(source) == expected, source
	}
}

fn test_r7rs_list_vector_and_improper_pattern_suffixes_cover_empty_and_nested_repeats() {
	for source, expected in {
		'(define-syntax m (syntax-rules () ((_ x ... last) (quote ((x ...) last))))) (m 42)':                                                 '(() 42)'
		'(define-syntax m (syntax-rules () ((_ head x ... last) (quote (head (x ...) last))))) (m a b c d)':                                  '(a (b c) d)'
		'(define-syntax m (syntax-rules () ((_ x ... a b) (quote ((x ...) a b))))) (m 1 2)':                                                  '(() 1 2)'
		'(define-syntax m (syntax-rules () ((_ x ... last . tail) (quote ((x ...) last tail))))) (m 1 2 3 . end)':                            '((1 2) 3 end)'
		'(define-syntax m (syntax-rules () ((_ x ... last . tail) (quote ((x ...) last tail))))) (m 42 . end)':                               '(() 42 end)'
		'(define-syntax m (syntax-rules () ((_ x ... . tail) (quote ((x ...) tail))))) (m . end)':                                            '(() end)'
		'(define-syntax m (syntax-rules () ((_ x ... . tail) (quote ((x ...) tail))))) (m 1 2)':                                              '((1 2) ())'
		'(define-syntax m (syntax-rules () ((_ x ... a b . tail) (quote ((x ...) a b tail))))) (m 1 2 3 4 . #(5))':                           '((1 2) 3 4 #(5))'
		'(define-syntax m (syntax-rules () ((_ #(_ ... a b)) (quote (a b))))) (m #(1 2))':                                                    '(1 2)'
		'(define-syntax m (syntax-rules ::: () ((_ #(head x ::: last)) (quote (head (x :::) last))))) (m #(a b c d))':                        '(a (b c) d)'
		'(define-syntax m (syntax-rules () ((_ #(x ... last)) (quote ((x ...) last))))) (m #(42))':                                           '(() 42)'
		'(define-syntax m (syntax-rules () ((_ ((x ... end) ... last)) (quote (((x ...) end) ... last)))))
		 (m ((1 2 a) (b) (3 c) final))': '(((1 2) a) (() b) ((3) c) final)'
		'(define-syntax m (syntax-rules () ((_ x ... 0) (quote zero)) ((_ y ... last) (quote ((y ...) last))))) (m 1 2 3)':                   '((1 2) 3)'
		'(define-syntax m (syntax-rules () ((_ #(x ... 0)) (quote zero)) ((_ #(y ... last)) (quote ((y ...) last))))) (m #(1 2 3))':          '((1 2) 3)'
		'(define-syntax m (syntax-rules (end) ((_ x ... end) (quote (x ...))) ((_ x) #f))) (list (m end) (m 1 2 end) (m other))':             '(() (1 2) #f)'
		'(define-syntax m (syntax-rules () ((... x ... last) (quote ((x ...) last))))) (m 1 42)':                                             '((1) 42)'
	} {
		assert r7rs_syntax_text(source) == expected, source
	}
}

fn test_r7rs_ellipsis_escape_supports_macro_generators_and_keeps_hygiene() {
	for source, expected in {
		'(define-syntax be-like-begin (syntax-rules () ((_ name)
		 (define-syntax name (syntax-rules () ((_ expr (... ...)) (begin expr (... ...))))))))
		 (be-like-begin sequence) (sequence 1 2 3 4)': '4'
		'(define-syntax m (syntax-rules () ((_ x) (quote (... (... x ... #(x ...))))))) (m hello)':                                                                                                        '(... hello ... #(hello ...))'
		'(define-syntax m (syntax-rules () ((_ (x ...)) (quote ((... (x ...)) ...))))) (m (1 2))':                                                                                                         '((1 ...) (2 ...))'
		'(define-syntax m (syntax-rules () ((_ (x ...)) (quote ((... (x ...)) ...))))) (m ())':                                                                                                            '()'
		'(define-syntax m (syntax-rules ::: () ((_ x) (quote (::: #(x ::: (::: :::))))))) (m 42)':                                                                                                         '#(42 ::: (::: :::))'
		'(let ((... 42)) (let-syntax ((m (syntax-rules () ((_) (... ...))))) (let ((... 99)) (m))))':                                                                                                      '42'
		'(let ((::: 42)) (let-syntax ((m (syntax-rules ::: () ((_) (::: :::))))) (let ((::: 99)) (m))))':                                                                                                  '42'
		'(define-syntax make (syntax-rules ::: () ((_ name)
		 (define-syntax name (syntax-rules () ((_ x ...) (quote (x ...)))))))) (make made) (made 1 2)':                                              '(1 2)'
	} {
		assert r7rs_syntax_text(source) == expected, source
	}
}

fn test_r7rs_malformed_rules_and_unmatched_suffixes_are_located_and_recoverable() {
	mut vm := new()
	for source in [
		'(define-syntax m (syntax-rules :::))',
		'(define-syntax m (syntax-rules 42 () ((_ x) x)))',
		'(define-syntax m (syntax-rules ::: (42) ((_ x) x)))',
		'(define-syntax m (syntax-rules ::: (x . y) ((_ x) x)))',
		'(define-syntax m (syntax-rules ::: () ((_ :::) 42)))',
		'(define-syntax m (syntax-rules ::: () ((_ x ::: y :::) 42)))',
		'(define-syntax m (syntax-rules () ((_ #(x ... y ...)) 42)))',
		'(define-syntax m (syntax-rules () ((_ x ... . ...) 42)))',
		'(define-syntax m (syntax-rules () ((_ x ... x) 42)))',
		'(define-syntax m (syntax-rules () ((_ _ ...) (quote (_ ...)))))',
		'(define-syntax m (syntax-rules () ((_) (...))))',
		'(define-syntax m (syntax-rules () ((_) (... x y))))',
		'(define-syntax m (syntax-rules () ((_) (... . x))))',
		'(define-syntax m (syntax-rules () ((_ x ...) (... x))))',
		'(define-syntax m (syntax-rules () ((_ x ... last) last))) (m)',
		'(define-syntax m (syntax-rules () ((_ x ... last) last))) (m 1 . bad)',
		'(define-syntax m (syntax-rules () ((_ #(x ... a b)) a))) (m #(1))',
	] {
		if _ := vm.eval('\n\n' + source) {
			assert false, source
		} else {
			assert err is EvalError, '${source}: ${err}'
			if err is EvalError {
				assert err.line >= 3, '${source}: ${err}'
			}
		}
		assert vm.active.len == 0
		assert vm.eval('42') or { panic(err) }.as_integer() or { panic(err) } == 42
	}
}

fn test_r7rs_macros_survive_staging_gc_native_reentry_and_multishot_continuations() {
	mut vm := new_with_options(Options{ max_steps: 0 }) or { panic(err) }
	vm.register('host-expand', fn (mut vm VM, _args []Value) !Value {
		gc_collect()
		return vm.eval('(wrap ignored 1 2 answer)')
	}) or { panic(err) }
	first := vm.eval('(define saved #f)
	 (define answer (call/cc (lambda (k) (set! saved k) 41)))
	 (define-syntax wrap (syntax-rules ::: () ((_ _ x ::: last) (list x ::: last))))
	 (host-expand)') or { panic(err) }
	assert write(first) or { panic(err) } == '(1 2 41)'
	for answer in [42, 43, 44] {
		gc_collect()
		result := vm.eval('(saved ${answer})') or { panic(err) }
		assert write(result) or { panic(err) } == '(1 2 ${answer})'
		assert write(first) or { panic(err) } == '(1 2 41)'
		assert vm.active.len == 0
	}
	vm.eval('(define-syntax generated-def (syntax-rules ::: () ((_ _ ignored ::: name value)
	 (define name value)))) (generated-def ignored 1 2 result (wrap ignored 3 4 42))') or { panic(err) }
	assert write(vm.lookup('result') or { panic(err) }) or { panic(err) } == '(3 4 42)'
}

fn test_r7rs_macro_expansion_preserves_tail_calls_and_does_not_evaluate_unused_inputs() {
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 3 }) or { panic(err) }
	assert vm.eval('(define-syntax last (syntax-rules ::: () ((_ _ ignored ::: final) final)))
	 (define (loop n) (if (= n 0) 42 (last anything (/ 1 0) (loop (- n 1)))))
	 (loop 10000)') or { panic(err) }.as_integer() or { panic(err) } == 42
}

fn test_r7rs_suffix_wildcard_matches_need_no_capture_or_input_snapshot_allocations() {
	for vector in [false, true] {
		for length in [0, 1, 64, 4096] {
			pattern_source := if vector { '(m #(_ ... _))' } else { '(m _ ... _)' }
			input_source := if vector {
				'(m #(' + 'x '.repeat(length) + 'last))'
			} else {
				'(m ' + 'x '.repeat(length) + 'last)'
			}
			mut code := &Code{ doc: reader.read_all(pattern_source + '\n' + input_source) or { panic(err) } }
			mut builder := Builder{ code: code, function: &Function{ code: code } }
			tree, roots := builder.freeze_syntax([code.doc.forms[0]]) or { panic(err) }
			pattern := tree.compile_pattern(roots[0], map[i32]SyntaxBinding{}) or { panic(err) }
			assert pattern.variables.len == 0 && pattern.indices.len == 0
			mut captures := SyntaxCaptures{}
			literals := map[i32]SyntaxBinding{}
			mut before := u64(0)
			$if gcboehm ? {
				gc_collect()
				before = u64(gc_heap_usage().total_bytes)
			}
			assert builder.match_syntax_pattern(tree, pattern, literals, code.doc.forms[1], mut captures) or { panic(err) }
			$if gcboehm ? {
				allocated := u64(gc_heap_usage().total_bytes) - before
				assert allocated == 0, '${vector} ${length}: ${allocated}'
			}
			assert captures.items.len == 0 && captures.paths.len == 0 && captures.next_path == 0
			assert code.lists.len == 0
		}
	}
}
