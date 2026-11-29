module scheme

import reader

fn compiled_value(source string) string {
	mut vm := new()
	value := vm.eval(source) or { panic('${source}: ${err}') }
	return write(value) or { panic(err) }
}

fn test_compiled_slots_capture_mutation_shadowing_and_internal_recursion() {
	for source, expected in {
		'(let ((x 1)) (let ((f (lambda () (set! x (+ x 1)) x))) (list (f) (f) x)))': '(2 3 3)'
		'(let ((x 1)) (let ((f (lambda () x))) (let ((x 99)) (f))))':                '1'
		'(let* ((x 1) (f (lambda () x)) (x 2)) (list x (f)))':                       '(2 1)'
		'((lambda (x) (define (f) x) (set! x 42) (f)) 1)':                           '42'
		'((lambda () (define (f) (g)) (define (g) 42) (f)))':                        '42'
		'((lambda () (define (f) x) (define x 42) (f)))':                            '42'
		'((lambda (a . rest) (lambda () (list a rest))) 1 2 3)':                     '#<procedure>'
		'(((lambda (a . rest) (lambda () (list a rest))) 1 2 3))':                   '(1 (2 3))'
		'(let loop ((loop 42)) loop)':                                               '42'
		'(let ((loop 42)) (let loop ((n loop)) n))':                                 '42'
		'(let ((x 1)) (letrec ((f (lambda () (set! x 42)))) (f) x))':                '42'
	} {
		assert compiled_value(source) == expected, source
	}
}

fn test_compiled_calls_preserve_order_global_rebinding_and_pending_operands() {
	for source, expected in {
		'(define x 0) (list (begin (set! x (+ x 1)) x) (begin (set! x (+ x 1)) x) x)': '(1 2 2)'
		'(define (f x) (+ x 1)) (define (g x) (f x)) (define (f x) (* x 2)) (g 21)':   '42'
		'(define (f x) (+ x 1)) (define + *) (f 42)':                                  '42'
		'(define (f x) (+ x 1)) (+ 1 (* 2 (f 3)) (f (f 4)))':                          '15'
		'(define (f . xs) xs) (apply f 1 2 (list 3 4))':                               '(1 2 3 4)'
		"(apply apply (list apply (list + '(1 2 3))))":                                '6'
		'(list (and 1 2) (or #f 3) (cond (#f 0) ((+ 1 3))) 5)':                        '(2 3 4 5)'
		'(+ 1 (cond ((+ 1 2) => (lambda (x) (+ x 38)))) )':                            '42'
	} {
		assert compiled_value(source) == expected, source
	}
}

fn test_compiler_failures_remain_lazy_and_do_not_rollback_earlier_forms() {
	for source in ['(if #t 42 (if))', '(if #f (lambda (x x) x) 42)', '(or 42 (quote))',
		'(and #f (let ((x)) x))', '(cond (#t 42) ())', '(if #t 42 1/0)'] {
		expected := if source.starts_with('(and') { '#f' } else { '42' }
		assert compiled_value(source) == expected, source
	}
	mut vm := new()
	if _ := vm.eval('(define kept 42) (if)') {
		assert false
	}
	assert vm.lookup('kept') or { panic(err) }.as_integer() or { panic(err) } == 42
	if _ := vm.eval('((lambda () (define x x) x))') {
		assert false
	} else {
		assert err is EvalError
	}
	// The outer call location must not replace a failure in an older compilation.
	vm.eval('(define (saved)\n  (+ 1 "bad"))') or { panic(err) }
	if _ := vm.eval('\n\n\n(saved)') {
		assert false
	} else {
		assert err is EvalError
		if err is EvalError {
			assert err.line == 2 && err.column == 3
		}
	}
}

fn test_flat_binding_and_cond_compilation_does_not_recurse_on_form_length() {
	source := '(let* (' + '(x 42) '.repeat(3000) + ') x)'
	assert compiled_value(source) == '42'
	source2 := '(cond ' + '(#f 0) '.repeat(6000) + '(else 42))'
	assert compiled_value(source2) == '42'
}

fn test_instruction_operands_resolve_local_slots_and_return_frames_are_compact() {
	source := '(lambda (x) (+ x ((lambda (y) (+ x y)) 2)))'
	code := &Code{ doc: reader.read_all(source) or { panic(err) } }
	function := compile_program(code, code.doc.forms)
	outer := function.children[0]
	inner := outer.children[0]
	mut outer_local := false
	mut captured_local := false
	for instruction in outer.instructions {
		if instruction.op == .local && instruction.a == 0 && instruction.b == 0 {
			outer_local = true
		}
	}
	for instruction in inner.instructions {
		if instruction.op == .local && instruction.a == 1 && instruction.b == 0 {
			captured_local = true
		}
	}
	assert outer_local && captured_local
	assert sizeof(Instruction) == 16
	assert sizeof(CallFrame) <= 32
}

fn test_primitive_arguments_borrow_and_reuse_the_operand_stack_buffer() {
	mut vm := new()
	plus := vm.lookup('+') or { panic(err) }
	mut machine := Machine{ stack: [plus, integer(20), integer(22)] }
	pointer := machine.stack.data
	machine.apply(mut vm, 2, false) or { panic(err) }
	assert machine.stack.data == pointer
	assert machine.stack.len == 1
	assert machine.stack[0].as_integer() or { panic(err) } == 42
	// Trimmed capacity must not keep the previous argument handles alive.
	unsafe {
		raw := &Value(machine.stack.data)
		assert raw[1].tag == .unspecified
		assert raw[2].tag == .unspecified
	}
}

fn test_allocation_free_counts_match_public_container_views() {
	for value in [nil_value(), list([integer(1)]), list([integer(1), integer(2)]),
		cons(integer(1), integer(2))] {
		if items := value.list_items() {
			assert value.list_length() or { panic(err) } == items.len
		} else {
			if _ := value.list_length() {
				assert false
			}
		}
	}
	for text in ['', 'ascii', 'λ😀', 'a\x00b', '\xff\x80a', '\xf0\x9f'] {
		assert unicode_length(text) == text.runes().len
	}
}

fn test_integer_fast_paths_keep_exact_boundaries_and_rational_results() {
	for source, expected in {
		'(+ 9223372036854775806 1)':                    '9223372036854775807'
		'(- -9223372036854775807 1)':                   '-9223372036854775808'
		'(* -9223372036854775808 1)':                   '-9223372036854775808'
		'(* -9223372036854775808 0)':                   '0'
		'(/ -9223372036854775808 2)':                   '-4611686018427387904'
		'(/ 5 2)':                                      '5/2'
		'(> 9223372036854775807 -9223372036854775808)': '#t'
		'(= 9007199254740992 9007199254740993)':        '#f'
	} {
		assert compiled_value(source) == expected, source
	}
	for source, expected in {
		'(+ 9223372036854775807 1)':   '9223372036854775808'
		'(- -9223372036854775808 1)':  '-9223372036854775809'
		'(* -9223372036854775808 -1)': '9223372036854775808'
		'(* 9223372036854775807 2)':   '18446744073709551614'
		'(- -9223372036854775808)':    '9223372036854775808'
	} {
		assert compiled_value(source) == expected
	}
}

fn test_named_let_closures_do_not_retain_hidden_initial_argument_slots() {
	mut vm := new()
	value := vm.eval('(let loop ((initial (list 1 2 3))) loop)') or { panic(err) }
	procedure := value.procedure_pointer()
	assert procedure.env.slots.len == 2
	assert procedure.env.slots[0].tag == .unspecified
	assert procedure.env.slots[1].tag == .procedure
}
