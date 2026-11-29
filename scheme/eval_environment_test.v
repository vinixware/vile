module scheme

import reader

fn environment_text(mut vm VM, source string) string {
	return write(vm.eval(source) or { panic('${source}: ${err}') }) or { panic(err) }
}

fn environment_error(mut vm VM, source string) {
	if value := vm.eval(source) {
		assert false, '${source}: ${value.kind()}'
	}
	assert vm.active.len == 0
}

fn test_eval_r5rs_examples_and_same_vm_returned_closures() {
	mut vm := new()
	assert environment_text(mut vm, "(eval '(* 7 3) (scheme-report-environment 5))") == '21'
	assert environment_text(mut vm, "(let ((f (eval '(lambda (f x) (f x x)) (null-environment 5)))) (f + 10))") == '20'
	assert environment_text(mut vm, "(define x 42) (eval 'x (interaction-environment))") == '42'
	environment_error(mut vm, "(let ((private 42)) (eval 'private (interaction-environment)))")
	env := vm.report_environment(5) or { panic(err) }
	expression := list([symbol('lambda') or { panic(err) }, list([symbol('x') or { panic(err) }]),
		list([
			symbol('+') or { panic(err) },
			symbol('x') or { panic(err) },
			integer(7),
		])])
	proc := vm.eval_value(expression, env) or { panic(err) }
	gc_collect()
	assert vm.call(proc, [integer(35)]) or { panic(err) }.as_integer() or { panic(err) } == 42
	assert proc.procedure_pointer().function.code.generated.nodes.len == 0
}

fn test_report_environment_uses_pristine_standard_values_after_root_redefinitions() {
	mut vm := new()
	assert environment_text(mut vm, "(define original-plus +) (define + #f)
	 (eval '(+ 20 22) (scheme-report-environment 5))") == '42'
	assert environment_text(mut vm, "(set! car 100) (eval '(car '(42)) (scheme-report-environment 5))") == '42'
	assert environment_text(mut vm, "(eval '+ (interaction-environment))") == '#f'
	environment_error(mut vm, "(eval '+ (null-environment 5))")
	assert environment_text(mut vm, "(eval '((lambda (x) x) 42) (null-environment 5))") == '42'
	assert environment_text(mut vm, "(eval '(let ((x 42)) x) (null-environment 5))") == '42'
	assert environment_text(mut vm, "(eval '(letrec ((f (lambda (x) x))) (f 42)) (null-environment 5))") == '42'
	for source in ["(eval '(set! car 1) (scheme-report-environment 5))",
		"(eval '(define x 1) (null-environment 5))",
		"(eval '(define-syntax x (syntax-rules () ((_ a) a))) (scheme-report-environment 5))"] {
		environment_error(mut vm, source)
	}
}

fn test_eval_keeps_surrounding_continuation_and_multi_values_on_the_same_machine() {
	mut vm := new()
	assert environment_text(mut vm, "(define saved #f) (+ 10 (eval '(call/cc (lambda (k) (set! saved k) 1)) (interaction-environment)))") == '11'
	gc_collect()
	assert vm.call(vm.lookup('saved') or { panic(err) }, [integer(32)]) or { panic(err) }.as_integer() or { panic(err) } == 42
	assert vm.call(vm.lookup('saved') or { panic(err) }, [integer(90)]) or { panic(err) }.as_integer() or { panic(err) } == 100
	assert environment_text(mut vm, "(define exit #f) (call/cc (lambda (k) (set! exit k) (eval '(exit 42) (interaction-environment))))") == '42'
	assert environment_text(mut vm, "(call-with-values (lambda () (eval '(values 20 22) (scheme-report-environment 5))) +)") == '42'
	assert environment_text(mut vm, "(call-with-values (lambda () (eval '(values) (scheme-report-environment 5))) (lambda () 42))") == '42'
}

fn test_eval_tail_calls_share_limits_and_do_not_accumulate_scheme_frames() {
	mut vm := new_with_options(Options{ max_frames: 2, max_steps: 0 }) or { panic(err) }
	assert environment_text(mut vm, "(define env (interaction-environment))
	 (define (loop n) (if (= n 0) 42 (eval (list 'loop (- n 1)) env))) (loop 1000)") == '42'
	assert vm.active.len == 0
	mut limited := new_with_options(Options{ max_frames: 2, max_steps: 100 }) or { panic(err) }
	environment_error(mut limited, "(define env (interaction-environment))
	 (define (loop n) (if (= n 0) 42 (eval (list 'loop (- n 1)) env))) (loop 1000)")
}

fn test_environment_version_arity_type_and_owner_checks() {
	mut vm := new()
	for source in ['(eval 1)', '(eval 1 2)', '(eval 1 2 3)', '(scheme-report-environment)',
		'(scheme-report-environment 4)', '(scheme-report-environment 5.0)', '(null-environment 6)',
		'(interaction-environment 1)', '(null-environment #f)'] {
		environment_error(mut vm, source)
	}
	mut other := new()
	foreign := other.report_environment(5) or { panic(err) }
	if _ := vm.eval_value(integer(1), foreign) {
		assert false
	}
	assert vm.eval_value(integer(42), vm.null_environment(5) or { panic(err) }) or { panic(err) }.as_integer() or { panic(err) } == 42
	vm.report_environment(5) or { panic(err) }
	count := vm.globals.len
	for _ in 0 .. 1000 {
		vm.report_environment(5) or { panic(err) }
		vm.null_environment(5) or { panic(err) }
	}
	assert vm.globals.len == count
}

fn test_eval_converts_shared_and_cyclic_data_once_and_rejects_executable_cycles() {
	mut vm := new()
	env := vm.report_environment(5) or { panic(err) }
	quote := symbol('quote') or { panic(err) }
	shared := list([integer(20), integer(22)])
	expression := list([quote, list([shared, shared])])
	answer := vm.eval_value(expression, env) or { panic(err) }
	items := answer.list_items() or { panic(err) }
	assert items.len == 2
	assert eqv(items[0], items[1])
	assert write(answer) or { panic(err) } == '((20 22) (20 22))'
	mut cycle := cons(integer(1), nil_value())
	cycle.pair_pointer().cdr = cycle
	copy := vm.eval_value(list([quote, cycle]), env) or { panic(err.msg()) }
	assert eqv(copy, copy.pair_pointer().cdr) && !eqv(copy, cycle)
	assert copy.read_only
	mut vector_cycle := vector([nil_value()])
	vector_cycle.vector_pointer().items[0] = vector_cycle
	vector_copy := vm.eval_value(list([quote, vector_cycle]), env) or { panic(err.msg()) }
	assert eqv(vector_copy, vector_copy.vector_pointer().items[0]) && !eqv(vector_copy, vector_cycle)
	assert vector_copy.read_only
	mut mixed := vector([nil_value()])
	pair := cons(mixed, nil_value())
	mixed.vector_pointer().items[0] = pair
	mixed_copy := vm.eval_value(list([quote, pair]), env) or { panic(err.msg()) }
	assert eqv(mixed_copy, mixed_copy.pair_pointer().car.vector_pointer().items[0])
	assert !eqv(mixed_copy, pair)
	if _ := vm.eval_value(cycle, env) {
		assert false
	}
	assert vm.eval_value(integer(42), env) or { panic(err.msg()) }.whole() == 42
}

fn test_eval_flat_syntax_conversion_avoids_native_recursion_and_enforces_nested_depth() {
	mut vm := new()
	env := vm.report_environment(5) or { panic(err) }
	mut items := []Value{len: 20000, init: integer(123)}
	quote := symbol('quote') or { panic(err) }
	answer := vm.eval_value(list([quote, list(items)]), env) or { panic(err) }
	assert answer.list_length() or { panic(err) } == 20000
	mut deep := integer(1)
	for _ in 0 .. reader.max_depth + 4 { deep = vector([deep]) }
	if _ := vm.eval_value(list([quote, deep]), env) {
		assert false
	}
}

fn test_eval_namespaces_keep_their_own_syntax_and_support_local_macro_definitions() {
	mut vm := new()
	assert environment_text(mut vm, "(define-syntax twice (syntax-rules () ((_ x) (+ x x)))) (eval '(twice 21) (interaction-environment))") == '42'
	environment_error(mut vm, "(eval '(twice 21) (scheme-report-environment 5))")
	assert environment_text(mut vm, "(define if +) (eval '(if #t 42 0) (scheme-report-environment 5))") == '42'
	assert environment_text(mut vm, "(eval '(let-syntax ((identity (syntax-rules () ((_ x) (let ((y x)) y))))) (identity 42)) (null-environment 5))") == '42'
	assert environment_text(mut vm, "((eval '(lambda (add x) (define (double) (add x x)) (double)) (null-environment 5)) + 21)") == '42'
}

fn test_eval_generated_error_locations_point_at_the_outer_eval_call() {
	mut vm := new()
	if _ := vm.eval("(define env (scheme-report-environment 5))\n(eval '(car 3) env)") {
		assert false
	} else {
		assert err is EvalError
		if err is EvalError {
			assert err.line == 2
		}
	}
}

fn test_eval_preserves_runtime_symbol_case_and_literals_without_text_round_trips() {
	mut vm := new()
	assert environment_text(mut vm, '(define env (interaction-environment)) (define name (string->symbol "MiXeD"))
	 (eval (list \'define name 42) env) (eval name env)') == '42'
	environment_error(mut vm, "(eval 'mixed env)")
	assert environment_text(mut vm, '(eval (list \'quote (string->symbol "a b")) env)') == '|a b|'
	text := string_value('a\x00λ😀\\"')
	env := vm.report_environment(5) or { panic(err) }
	assert vm.eval_value(text, env) or { panic(err) }.as_string() or { panic(err) } == 'a\x00λ😀\\"'
	assert vm.eval_value(real(-0.0), env) or { panic(err) }.floating().str().starts_with('-')
}

fn environment_native_reentry(mut vm VM, args []Value) !Value {
	check_arity('reenter', args.len, 0, 0)!
	expression := list([symbol('saved')!, integer(42)])
	return vm.eval_value(expression, vm.interaction_environment()!)
}

fn test_eval_continuation_escapes_through_reentrant_host_eval_value() {
	mut vm := new()
	vm.register('reenter', environment_native_reentry) or { panic(err) }
	assert environment_text(mut vm, "(define saved #f)
	 (eval '(call/cc (lambda (k) (set! saved k) (reenter) 99)) (interaction-environment))") == '42'
	assert vm.active.len == 0
}

fn test_eval_uses_the_callers_dynamic_extent_on_capture_and_reentry() {
	mut vm := new()
	assert environment_text(mut vm, "(define path '()) (define saved #f)
	 (define (add x) (set! path (cons x path)))
	 (dynamic-wind (lambda () (add 1))
	 (lambda () (eval '(call/cc (lambda (k) (set! saved k) 10)) (interaction-environment)))
	 (lambda () (add 2)))") == '10'
	gc_collect()
	assert vm.call(vm.lookup('saved') or { panic(err) }, [integer(42)]) or { panic(err) }.as_integer() or { panic(err) } == 42
	assert environment_text(mut vm, '(reverse path)') == '(1 2 1 2)'
}

fn test_eval_nested_vectors_remain_correct_across_arena_growth_and_preserve_shared_tails() {
	mut vm := new()
	env := vm.report_environment(5) or { panic(err) }
	tail := list([integer(20), integer(22)])
	shared := cons(tail, tail)
	mut rows := []Value{len: 200}
	for i in 0 .. rows.len {
		mut row := []Value{len: i % 17 + 1, init: integer(i)}
		row[row.len - 1] = shared
		rows[i] = vector(row)
	}
	input := vector(rows)
	gc_collect()
	answer := vm.eval_value(list([symbol('quote') or { panic(err) }, input]), env) or { panic(err) }
	gc_collect()
	assert equal(input, answer)
	for row in answer.vector_items() or { panic(err) } {
		items := row.vector_items() or { panic(err) }
		car, cdr := items.last().pair_parts() or { panic(err) }
		assert eqv(car, cdr)
		assert write(car) or { panic(err) } == '(20 22)'
	}
}
