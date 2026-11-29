module scheme

// Compact diamonds exercise matching, not just grammar validation. Expanding
// either input into a tree would require billions of recursive visits.
fn shared_match_diamond(leaf string, depth int, base int) string {
	mut result := leaf
	for level in 0 .. depth {
		label := base + level
		result = '#(#${label}=${result} #${label}#)'
	}
	return result
}

fn test_shared_rules_match_deep_constant_graph_and_preserve_adjacent_captures() {
	mut vm := new()
	pattern := shared_match_diamond('_', 36, 1)
	input := shared_match_diamond('1', 36, 101)
	vm.eval('(define-syntax recognize (syntax-rules () ((_ ${pattern} x ...) (list x ...)) ((_ . rest) #f)))')!
	assert write(vm.eval('(recognize ${input} 7 8 9)')!)! == '(7 8 9)'
	assert write(vm.eval('(recognize ${input})')!)! == '()'
	assert !vm.eval('(recognize #())')!.is_true()
	assert vm.active.len == 0
}

fn test_shared_case_match_handles_wrapped_and_raw_graphs_with_captures() {
	mut vm := new()
	pattern := shared_match_diamond('_', 36, 1)
	input := shared_match_diamond('1', 36, 101)
	vm.eval("(define-syntax recognize (lambda (stx) (syntax-case stx () ((_ ${pattern} x) #'x) (_ #'#f))))")!
	assert vm.eval('(recognize ${input} 42)')!.as_integer()! == 42
	assert vm.eval("(syntax-case '#(${input} 43) () (#(${pattern} x) (syntax->datum (syntax x))) (_ #f))")!.as_integer()! == 43
	assert !vm.eval('(recognize #() 9)')!.is_true()
}

fn test_shared_matches_distinguish_input_nodes_and_restart_on_each_invocation() {
	mut vm := new()
	vm.eval('(define-syntax same-ones (syntax-rules () ((_ #(#1=#(1) #1#)) #t) ((_ x) #f)))')!
	assert vm.eval('(same-ones #(#(1) #(1)))')!.is_true()
	assert !vm.eval('(same-ones #(#(1) #(2)))')!.is_true()
	assert vm.eval('(same-ones #(#(1) #(1)))')!.is_true()
	vm.eval("(define (same-ones-case x) (syntax-case x () (#(#1=#(1) #1#) #t) (_ #f)))")!
	assert vm.eval("(same-ones-case '#(#(1) #(1)))")!.is_true()
	assert !vm.eval("(same-ones-case '#(#(1) #(2)))")!.is_true()
	assert vm.eval("(same-ones-case '#(#(1) #(1)))")!.is_true()
}

fn test_shared_constant_literals_keep_binding_context_and_shadowing() {
	mut vm := new()
	vm.eval('(define lit 1) (define-syntax recognizes-lit (syntax-rules (lit) ((_ #(#1=#(lit) #1#)) #t) ((_ x) #f)))')!
	assert vm.eval('(recognizes-lit #(#(lit) #(lit)))')!.is_true()
	assert !vm.eval('(let ((lit 2)) (recognizes-lit #(#(lit) #(lit))))')!.is_true()
	assert vm.eval('(begin (set! lit 3) (recognizes-lit #(#(lit) #(lit))))')!.is_true()
	vm.eval("(define-syntax recognizes-case-lit (lambda (stx) (syntax-case stx (lit) ((_ #(#1=#(lit) #1#)) #'#t) (_ #'#f))))")!
	assert vm.eval('(recognizes-case-lit #(#(lit) #(lit)))')!.is_true()
	assert !vm.eval('(let ((lit 2)) (recognizes-case-lit #(#(lit) #(lit))))')!.is_true()
}

fn test_shared_constant_matches_keep_ragged_repetition_coordinates() {
	mut vm := new()
	pattern := shared_match_diamond('1', 12, 1)
	input := shared_match_diamond('1', 12, 101)
	vm.eval('(define-syntax collect (syntax-rules () ((_ (${pattern} x ...) ...) (list (list x ...) ...))))')!
	assert write(vm.eval('(collect (#200=${input} 7 8) (#200#) (#200# 9))')!)! == '((7 8) () (9))'
	vm.eval("(define-syntax collect-case (lambda (stx) (syntax-case stx () ((_ (${pattern} x ...) ...) #'(list (list x ...) ...)))))")!
	assert write(vm.eval('(collect-case (#200=${input} 7 8) (#200#) (#200# 9))')!)! == '((7 8) () (9))'
}

fn test_plain_patterns_need_no_shared_constant_table_and_duplicate_variables_still_fail() {
	mut vm := new()
	assert vm.eval('(define-syntax plain (syntax-rules () ((_ (x ...)) (list x ...)))) (plain (1 2 3))')!.kind() == .pair
	for source in [
		'(define-syntax invalid (syntax-rules () ((_ #(#1=#(x) #1#)) 1)))',
		"(syntax-case '#(#(1) #(2)) () (#(#1=#(x) #1#) x))",
	] {
		if _ := vm.eval(source) { panic('accepted duplicate shared pattern variable') }
	}
	assert vm.eval('42')!.as_integer()! == 42
}
