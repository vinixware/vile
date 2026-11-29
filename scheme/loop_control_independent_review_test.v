module scheme

import arena
import reader

fn break_review_vm() &VM {
	return new_with_options(Options{ max_steps: 2000000, max_frames: 48 }) or { panic(err.msg()) }
}

fn break_review_eval(mut vm VM, source string) string {
	result := vm.eval(source) or { panic('${source}: ${err.msg()}') }
	assert vm.active.len == 0
	return write(result) or { panic(err.msg()) }
}

fn test_break_review_active_native_reentry_preserves_caller_and_parameter_state() {
	mut vm := break_review_vm()
	mut after := [0]
	vm.register('bounce', fn [mut after] (mut vm VM, _args []Value) !Value {
		vm.call(vm.lookup('saved')!, [integer(42)])!
		after[0]++
		return integer(-1)
	}) or { panic(err.msg()) }
	assert break_review_eval(mut vm, '(define saved #f) (define hits 0) (define got 0)
	 (define p (make-parameter 1))
	 (list 10 (do ((i 0 (+ i 1))) ((= i 2) missing)
	   (parameterize ((p 20))
	     (let ((x (call/cc (lambda (k) (set! saved k) 0))))
	       (if (= x 0) (bounce)
	           (begin (set! hits (+ hits 1)) (set! got (+ x (p))) (break)))))
	   missing) 30 hits got (p))') == '(10 #<unspecified> 30 1 62 1)'
	assert after[0] == 0
	for n in 43 .. 46 {
		gc_collect()
		result := vm.call(vm.lookup('saved') or { panic(err.msg()) }, [integer(n)]) or { panic(err.msg()) }
		assert write(result) or { panic(err.msg()) } == '(10 #<unspecified> 30 ${n - 41} ${n + 20} 1)'
		assert vm.active.len == 0
		assert after[0] == 0
		assert break_review_eval(mut vm, '(p)') == '1'
	}
	assert break_review_eval(mut vm, '(parameterize ((p 77)) (saved 46))') == '(10 #<unspecified> 30 5 66 1)'
	assert break_review_eval(mut vm, '(p)') == '1'
}

fn test_break_review_replayed_nested_loops_can_return_through_distinct_markers() {
	mut vm := break_review_vm()
	assert break_review_eval(mut vm, '(define route #f)
	 (define (f)
	   (do ((i 0 (+ i 1))) ((= i 2) missing)
	     (do ((j 0 (+ j 1))) ((= j 2) missing)
	       (let ((x (call/cc (lambda (k) (set! route k) 0))))
	         (if (= x 0) (break) (return (list i j x)))))
	     (break))
	   99)
	 (list 10 (f) 30)') == '(10 99 30)'
	for n in [42, 0, 43, 0] {
		gc_collect()
		result := vm.call(vm.lookup('route') or { panic(err.msg()) }, [integer(n)]) or { panic(err.msg()) }
		expected := if n == 0 { '(10 99 30)' } else { '(10 (0 0 ${n}) 30)' }
		assert write(result) or { panic(err.msg()) } == expected
		assert vm.active.len == 0
	}
}

fn test_break_review_fresh_loop_entries_do_not_overwrite_captured_markers() {
	mut vm := break_review_vm()
	assert break_review_eval(mut vm, '(define saved #f)
	 (define (run n)
	   (do ((i 0 (+ i 1))) ((> i n) missing)
	     (if (= i n) (begin (call/cc (lambda (k) (set! saved k) 0)) (break))))
	   (+ n 100))
	 (list 10 (run 2) 30)') == '(10 102 30)'
	assert break_review_eval(mut vm, '(let ((old saved)) (run 5) (set! saved old))') == '#<unspecified>'
	for n in 0 .. 3 {
		gc_collect()
		result := vm.call(vm.lookup('saved') or { panic(err.msg()) }, [integer(n)]) or { panic(err.msg()) }
		assert write(result) or { panic(err.msg()) } == '(10 102 30)'
		assert vm.active.len == 0
	}
}

fn test_break_review_library_macro_reexports_preserve_keyword_literal_identity() {
	mut vm := break_review_vm()
	assert break_review_eval(mut vm, '(define-library (audit loop-macros)
	 (export stop classify)
	 (import (scheme base) (rename (only (vile base) break) (break finish)))
	 (begin
	   (define-syntax stop (syntax-rules () ((_) (finish))))
	   (define-syntax classify (syntax-rules (finish) ((_ finish) 1) ((_ other) 2)))))
	 (define-library (audit forwarded-loop-macros)
	 (export stop classify) (import (audit loop-macros)))
	 (import (prefix (audit forwarded-loop-macros) api:))
	 (define hits 0)
	 (do () (#f) (let ((finish +) (break +)) (set! hits (+ hits 1)) (api:stop)) missing)
	 (list hits (api:classify break) (let ((break +)) (api:classify break)))') == '(1 1 2)'
}

fn test_break_review_empty_nul_and_case_sensitive_import_aliases_are_not_private_loop_names() {
	for alias in ['||', r'|\x0;stop|', '|BrEaK|'] {
		mut vm := break_review_vm()
		assert break_review_eval(mut vm, '#!no-fold-case
		 (import (rename (only (vile base) break) (break ${alias})))
		 (define hits 0)
		 (do () (#f) (set! hits (+ hits 1)) (${alias}) missing) hits') == '1', alias
	}
	mut vm := break_review_vm()
	assert break_review_eval(mut vm, '#!no-fold-case
	 (define BrEaK +)
	 (do () (#f) (if (= (BrEaK 20 22) 42) (break) missing)) 42') == '42'
}

fn test_break_review_nested_loops_inside_source_and_deferred_barriers_remain_valid() {
	mut vm := break_review_vm()
	assert break_review_eval(mut vm, '(list
	 ((lambda () (do () (#f) (break)) 42))
	 ((case-lambda (() (do () (#f) (break)) 43))))') == '(42 43)'
	assert break_review_eval(mut vm, '(force (delay (do () (#f) (break))))') == '#<unspecified>'
	assert break_review_eval(mut vm, '(define saved-loop #f)
	 (let loop () (set! saved-loop loop) (do () (#f) (break)) 44)
	 (saved-loop)') == '44'
	gc_collect()
	assert break_review_eval(mut vm, '(saved-loop)') == '44'
}

fn test_break_review_escaped_procedures_and_promises_do_not_retain_outer_loop_exits() {
	mut vm := break_review_vm()
	assert break_review_eval(mut vm, '(define escaped #f) (define delayed #f)
	 (do () (#f)
	   (set! escaped (lambda () (break)))
	   (set! delayed (delay (break)))
	   (break)) 42') == '42'
	for source, message in {
		'(escaped)':       'procedure boundary'
		'(force delayed)': 'delayed expression'
	} {
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err is EvalError
			assert err.msg().contains(message), err.msg()
			if err is EvalError {
				assert err.line > 0 && err.column > 0
			}
		}
		assert vm.active.len == 0
		assert break_review_eval(mut vm, '(do () (#f) (break)) 42') == '42'
	}
}

fn test_break_review_step_exit_discards_partial_arguments_and_preserves_old_locations() {
	mut vm := break_review_vm()
	assert break_review_eval(mut vm, '(define trace (list)) (define seen (list))
	 (do ((i 0 (begin (set! trace (cons 1 trace)) (+ i 1)))
	      (j 10 (begin (set! trace (cons 2 trace))
	                   (set! seen (list (lambda () i) (lambda () j))) (break)))
	      (k 20 (begin (set! trace (cons 3 trace)) (+ k 1))))
	     (#f) #f)
	 (list (reverse trace) (map (lambda (f) (f)) seen))') == '((1 2) (0 10))'
}

fn test_break_review_binding_initializers_exit_before_validation_or_installation() {
	for body in [
		'(let ((x (break))) missing)',
		'(let loop ((x (break))) missing)',
		'(let* ((x 1) (y (break))) missing)',
		'(letrec ((x (break))) missing)',
		'(letrec* ((x 1) (y (break))) missing)',
		'(let-values (((x) (break))) missing)',
		'(let*-values (((x) 1) ((y) (break))) missing)',
		'(parameterize (((break) 0)) missing)',
		'(parameterize ((p (break))) missing)',
	] {
		mut vm := break_review_vm()
		assert break_review_eval(mut vm, '(define conversions 0)
		 (define p (make-parameter 1 (lambda (x) (set! conversions (+ conversions 1)) x)))
		 (set! conversions 0)
		 (do () (#f) ${body} missing)
		 (list conversions (p))') == '(0 1)', body
	}
}

fn test_break_review_zero_slot_helpers_require_only_the_exit_capture_path() {
	mut vm := break_review_vm()
	source := '(do () (#f) (let () (let-values () (parameterize () (letrec () (break))))))'
	assert break_review_eval(mut vm, '(list 10 ${source} 30)') == '(10 #<unspecified> 30)'
	mut code := &Code{ doc: reader.read_all(source) or { panic(err.msg()) } }
	program := compile_program(code, code.doc.forms)
	wrapper := program.children[0]
	assert wrapper.slot_count == 7
	assert wrapper.instructions[0].op == .exit_mark
	assert wrapper.children[0].slot_count == 0
	assert wrapper.children[0].capture_depth > 0
	mut markers := 0
	mut exits := 0
	mut deep_capture := false
	mut pending := [program]
	for pending.len > 0 {
		function := pending.pop()
		for instruction in function.instructions {
			if instruction.op == .exit_mark { markers++ }
			if instruction.op == .early_return {
				exits++
				deep_capture = instruction.a > 1
			}
		}
		for child in function.children { pending << child }
	}
	assert markers == 1 && exits == 1 && deep_capture
}

fn test_break_review_scope_and_arity_errors_retain_the_keyword_source_location() {
	for form, message in {
		'((lambda () (break)))':        'procedure boundary'
		'((case-lambda (() (break))))': 'procedure boundary'
		'(let loop () (break))':        'procedure boundary'
		'(force (delay (break)))':      'delayed expression'
		'(break 42)':                   'expected 0 arguments'
	} {
		mut vm := break_review_vm()
		source := '\n\n(do () (#f)\n  ${form})'
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err is EvalError
			assert err.msg().contains(message), err.msg()
			if err is EvalError {
				assert err.line == 4 && err.column > 0, err.msg()
			}
		}
		assert vm.active.len == 0
		assert break_review_eval(mut vm, '(+ 20 22)') == '42'
	}
	mut vm := break_review_vm()
	assert break_review_eval(mut vm, '(do () (#t 42) ((lambda () (break))))') == '42'
}

fn test_break_review_unspecified_is_one_value_and_discarded_macro_operands_are_not_checked() {
	mut vm := break_review_vm()
	assert break_review_eval(mut vm, '(call-with-values (lambda () (do () (#f) (break))) list)') == '(#<unspecified>)'
	assert break_review_eval(mut vm, '(define-syntax ignore (syntax-rules () ((_ ignored) 42)))
	 (define n 0) (do () (#f) (set! n (ignore (break 1 2))) (break)) n') == '42'
	assert break_review_eval(mut vm, '(define datum (quote #1=(break . #1#)))
	 (do () (#f) (if (eq? datum (cdr datum)) (break) missing)) (car datum)') == 'break'
}

fn test_break_review_warmed_bare_keyword_compilation_allocates_no_membership_array() {
	mut code := &Code{ doc: reader.read_all('break') or { panic(err.msg()) } }
	mut function := &Function{ code: code, instructions: []Instruction{cap: 4}, constants: []Value{cap: 2} }
	mut scope := &Scope{ function: function, return_boundary: .loop }
	mut builder := Builder{ code: code, function: function, scope: scope }
	id := code.doc.forms[0]
	builder.expression(id, false)
	assert function.instructions.len == 2 && function.instructions[1].op == .early_return
	mut region := arena.new()
	region.push()
	defer {
		region.pop()
		region.free()
	}
	before := region.used()
	for _ in 0 .. 1001 {
		unsafe {
			function.instructions.len = 0
			function.constants.len = 0
		}
		builder.expression(id, false)
		assert function.instructions.len == 2 && function.instructions[1].op == .early_return
	}
	assert region.used() == before, 'bare break compilation allocated ${region.used() - before} bytes'
}
