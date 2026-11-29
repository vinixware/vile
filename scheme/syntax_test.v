module scheme

fn syntax_eval(source string) string {
	mut vm := new_with_options(Options{ max_steps: 0 }) or { panic(err) }
	return write(vm.eval(source) or { panic('${source}\n${err}') }) or { panic(err) }
}

fn test_syntax_rules_expands_derived_forms_and_ignores_use_site_keyword_shadowing() {
	assert syntax_eval('(define-syntax when (syntax-rules () ((_ test expression ...) (if test (begin expression ...)))))
		(let ((if #f) (begin #f)) (when #t 1 (+ 20 22)))') == '42'
	assert syntax_eval('(define-syntax my-or (syntax-rules () ((_) #f) ((_ x) x) ((_ x y ...) (let ((temporary x)) (if temporary temporary (my-or y ...))))))
		(let ((temporary 42) (if #f) (let #f)) (my-or #f #f temporary))') == '42'
	assert syntax_eval('(define-syntax collect (syntax-rules () ((_ . rest) (quote rest)))) (collect 1 2 . 3)') == '(1 2 . 3)'
	assert syntax_eval('(define-syntax vector-list (syntax-rules () ((_ #(x ...)) (quote (x ...))))) (vector-list #(1 two 3))') == '(1 two 3)'
	assert syntax_eval('(define-syntax choose (syntax-rules () ((_ 1) 42) ((_ x) 0))) (list (choose 1) (choose 1.0))') == '(42 0)'
	assert syntax_eval('(define-syntax underscore (syntax-rules () ((_ _) (quote _)))) (underscore hello)') == '_'
}

fn test_local_syntax_uses_definition_site_variables_and_keeps_assignment_locations() {
	assert syntax_eval('(let ((x 40))
		(let-syntax ((increment (syntax-rules () ((_) (begin (set! x (+ x 1)) x)))))
			(let ((x 100) (+ *)) (list (increment) (increment) x))))') == '(41 42 100)'
	assert syntax_eval('(let-syntax ((outer (syntax-rules () ((_) 1))))
		(let-syntax ((outer (syntax-rules () ((_) 2))) (use (syntax-rules () ((_) (outer))))) (list (outer) (use))))') == '(2 1)'
	assert syntax_eval('(let-syntax ((outer (syntax-rules () ((_) 1))))
		(letrec-syntax ((outer (syntax-rules () ((_) 2))) (use (syntax-rules () ((_) (outer))))) (list (outer) (use))))') == '(2 2)'
	assert syntax_eval('(+ 1 (let-syntax ((answer (syntax-rules () ((_) 41)))) (answer)))') == '42'
}

fn test_mutually_recursive_local_and_global_transformers() {
	specs := '((even-items (syntax-rules () ((_) #t) ((_ x xs ...) (odd-items xs ...))))
		(odd-items (syntax-rules () ((_) #f) ((_ x xs ...) (even-items xs ...)))))'
	assert syntax_eval('(letrec-syntax ' + specs + ' (list (even-items) (even-items a b) (even-items a b c) (odd-items a b c)))') == '(#t #t #f #t)'
	assert syntax_eval('(define-syntax a (syntax-rules () ((_) (b))))
		(define-syntax b (syntax-rules () ((_) 42))) (a)') == '42'
	assert syntax_eval('(define-syntax b (syntax-rules () ((_) 1)))
		(define-syntax a (syntax-rules () ((_) (b))))
		(define-syntax b (syntax-rules () ((_) 42))) (a)') == '42'
}

fn test_literal_identifiers_follow_bindings_including_local_macro_identity() {
	assert syntax_eval('(define-syntax m (syntax-rules (x x) ((_ x) 42))) (m x)') == '42'
	assert syntax_eval('(define-syntax literal-test (syntax-rules (else) ((_ else) #t) ((_ x) #f)))
		(list (literal-test else) (let ((else 42)) (literal-test else)))') == '(#t #f)'
	assert syntax_eval('(let ((literal 1))
		(let-syntax ((matches (syntax-rules (literal) ((_ literal) #t) ((_ x) #f))))
			(list (matches literal) (let ((literal 1)) (matches literal)))))') == '(#t #f)'
	assert syntax_eval('(let-syntax ((literal (syntax-rules () ((_) 1))))
		(let-syntax ((matches (syntax-rules (literal) ((_ literal) #t) ((_ x) #f))))
			(list (matches literal) (let-syntax ((literal (syntax-rules () ((_) 1)))) (matches literal)))))') == '(#t #f)'
}

fn test_composed_macros_preserve_distinct_identifier_contexts() {
	assert syntax_eval('(define-syntax bind (syntax-rules () ((_ name value body) (let ((name value)) body))))
		(define-syntax wrap (syntax-rules () ((_ value) (bind temporary 0 value))))
		(let ((temporary 42)) (wrap temporary))') == '42'
	assert syntax_eval('(define-syntax helper (syntax-rules () ((_ name body) (let ((name 42)) body))))
		(define-syntax wrapper (syntax-rules () ((_ body) (helper private body))))
		(let ((private 7)) (wrapper private))') == '7'
	assert syntax_eval('(define-syntax bind-name (syntax-rules () ((_ name body) (let ((name 42)) body))))
		(let ((x 7)) (bind-name x x))') == '42'
}

fn test_transformers_persist_without_retaining_compile_scratch_and_can_be_replaced_by_host_values() {
	mut vm := new()
	vm.eval('(define-syntax answer (syntax-rules () ((_) 42)))') or { panic(err) }
	gc_collect()
	assert vm.eval('(answer)') or { panic(err) }.as_integer() or { panic(err) } == 42
	vm.eval('(define-syntax answer (syntax-rules () ((_) 43)))') or { panic(err) }
	gc_collect()
	assert vm.eval('(answer)') or { panic(err) }.as_integer() or { panic(err) } == 43
	vm.define('answer', integer(44)) or { panic(err) }
	assert vm.eval('answer') or { panic(err) }.as_integer() or { panic(err) } == 44
	vm.eval('(define-syntax answer (syntax-rules () ((_) 45)))') or { panic(err) }
	vm.eval('(define answer 46)') or { panic(err) }
	assert vm.eval('answer') or { panic(err) }.as_integer() or { panic(err) } == 46
	if _ := vm.eval('(define-syntax early (syntax-rules () ((_) 47)))
		(car 1) (define-syntax late (syntax-rules () ((_) 48)))') {
		assert false
	} else {
		assert err is EvalError
	}
	assert vm.eval('(early)') or { panic(err) }.as_integer() or { panic(err) } == 47
	if _ := vm.eval('(late)') {
		assert false
	} else {
		assert err.msg().contains('unbound variable late')
	}
}

fn test_macro_expansion_budget_is_per_eval_and_checked_even_with_unlimited_runtime_steps() {
	mut vm := new_with_options(Options{ max_steps: 0, max_expansions: 20 }) or { panic(err) }
	vm.eval('(define-syntax endless (syntax-rules () ((_) (endless))))') or { panic(err) }
	if _ := vm.eval('(endless)') {
		assert false
	} else {
		assert err.msg().contains('macro expansion limit exceeded')
	}
	vm.eval('(define-syntax answer (syntax-rules () ((_) 42)))') or { panic(err) }
	assert vm.eval('(answer)') or { panic(err) }.as_integer() or { panic(err) } == 42
	if _ := new_with_options(Options{ max_expansions: -1 }) {
		assert false
	} else {
		assert err is EvalError
	}
}

fn test_invalid_transformers_and_macro_uses_report_errors() {
	for source in [
		'(define-syntax m)',
		'(define-syntax 42 (syntax-rules ()))',
		'(define-syntax m 42)',
		'(define-syntax m (syntax-rules (42)))',
		'(define-syntax m (syntax-rules () ((m x) x extra)))',
		'(define-syntax m (syntax-rules () ((m x x) x)))',
		'(define-syntax m (syntax-rules () ((m x ...) x)))',
		'(define-syntax m (syntax-rules () ((m x) x))) (m)',
		'(define-syntax m (syntax-rules ())) (m)',
		'(let-syntax ((m (syntax-rules () ((_) 1))) (m (syntax-rules () ((_) 2)))) (m))',
		'(letrec-syntax ((m (syntax-rules () ((_) 1))) (m (syntax-rules () ((_) 2)))) (m))',
		'(let-syntax ((m 42)) (m))',
		'(let () (define-syntax m (syntax-rules () ((_) 1))) (m))',
		'(define-syntax m (syntax-rules () ((_) 42))) m',
		'(define-syntax m (syntax-rules () ((_) 42))) (set! m 1)',
	] {
		mut vm := new()
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err is EvalError, '${source}: ${err}'
		}
	}
}

fn test_nested_self_expansion_stops_before_exhausting_the_native_stack() {
	mut vm := new_with_options(Options{ max_steps: 0, max_expansions: 0 }) or { panic(err) }
	if _ := vm.eval('(define-syntax nesting (syntax-rules () ((_) (if #t (nesting) #f)))) (nesting)') {
		assert false
	} else {
		assert err.msg().contains('expanded expression nesting limit exceeded'), err.msg()
	}
	assert vm.eval('(+ 20 22)') or { panic(err) }.as_integer() or { panic(err) } == 42
}

fn test_macros_can_generate_transformers_using_a_captured_ellipsis_identifier() {
	assert syntax_eval('(define-syntax make-collector
		(syntax-rules () ((_ name dots)
			(define-syntax name (syntax-rules () ((_ x dots) (quote (x dots))))))))
		(make-collector collect ...) (collect 1 two 3)') == '(1 two 3)'
	assert syntax_eval('(define-syntax ignore (syntax-rules () ((_ unused) 42)))
		(ignore 99999999999999999999999999999999999999999999999999999)') == '42'
}

fn test_macro_runtime_errors_keep_original_source_positions_after_scratch_is_discarded() {
	mut vm := new()
	vm.eval('(define-syntax make (syntax-rules () ((_) (lambda () (+ 1 "bad")))))\n(define saved (make))') or { panic(err) }
	gc_collect()
	if _ := vm.eval('\n\n\n(saved)') {
		assert false
	} else {
		assert err is EvalError
		if err is EvalError {
			assert err.line == 2 && err.column == 15, err.msg()
		}
	}
	if _ := vm.eval('(define-syntax identity (syntax-rules () ((_ x) x)))\n  (identity\n    (/ 1 0))') {
		assert false
	} else {
		assert err is EvalError
		if err is EvalError {
			assert err.line == 3 && err.column == 5, err.msg()
		}
	}
	assert vm.eval('(if #f (define-syntax hidden (syntax-rules () ((_) 1))) 42)') or { panic(err) }.as_integer() or { panic(err) } == 42
	if _ := vm.eval('(hidden)') {
		assert false
	} else {
		assert err.msg().contains('unbound variable hidden')
	}
}

fn test_expanded_tail_loops_execute_the_same_instructions_as_direct_core_syntax() {
	mut vm := new_with_options(Options{ max_steps: 0 }) or { panic(err) }
	plain := vm.eval('(lambda (n acc) (if (= n 0) acc (sum-loop (- n 1) (+ acc n))))') or { panic(err) }
	expanded := vm.eval('(define-syntax branch (syntax-rules () ((_ test yes no) (if test yes no))))
		(lambda (n acc) (branch (= n 0) acc (sum-loop (- n 1) (+ acc n))))') or { panic(err) }
	a := plain.procedure_pointer().function
	b := expanded.procedure_pointer().function
	// Resolve deferred globals before comparing the instructions actually run.
	// Independent compilations own distinct temporary reference payloads.
	for procedure in [plain, expanded] {
		vm.define('sum-loop', procedure) or { panic(err) }
		assert vm.call(procedure, [integer(100000), integer(0)]) or { panic(err) }.as_integer() or { panic(err) } == 5000050000
	}
	assert a.slot_count == b.slot_count && a.capture_depth == b.capture_depth
	assert a.names == b.names
	assert a.instructions.len == b.instructions.len
	assert a.constants.len == b.constants.len
	for i, instruction in a.instructions {
		other := b.instructions[i]
		assert instruction.op == other.op && instruction.a == other.a && instruction.b == other.b
	}
	for i, value in a.constants {
		assert value.tag != .global_reference
		assert eqv(value, b.constants[i])
	}
}
