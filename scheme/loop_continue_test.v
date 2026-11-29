module scheme

import reader

fn continue_result(source string, alternate bool) string {
	mut vm := new_with_options(Options{ max_steps: 5000000, max_frames: 32 }) or { panic(err.msg()) }
	result := if alternate {
		vm.eval_alt(source) or { panic('${source}: ${err.msg()}') }
	} else {
		vm.eval(source) or { panic('${source}: ${err.msg()}') }
	}
	return write(result) or { panic(err.msg()) }
}

fn test_continue_for_runs_step_once_and_while_checks_condition_again() {
	assert continue_result('trace:=list()\nfor(i:=0,i<4,{trace=cons(9,trace),i=i+1}){if i == 1 {continue}\ntrace=cons(i,trace)}\nreverse(trace)', true) == '(0 9 9 2 9 3 9)'
	assert continue_result('i:=0\nx:=0\nwhile i<5 {i=i+1\nif i<3 {continue()}\nx=x+i}\nlist(i,x)', true) == '(5 12)'
	assert continue_result('(define seen (list))
 (do ((i 0 (+ i 1))) ((= i 5) (reverse seen))
   (if (< i 2) (continue)) (set! seen (cons i seen)))', false) == '(2 3 4)'
}

fn test_continue_uses_nearest_loop_and_skips_pending_operands() {
	assert continue_result('seen:=list()\nfor(i:=0,i<2,i=i+1){for(j:=0,j<3,j=j+1){if j == 1 {continue}\nseen=cons(i*10+j,seen)}\nseen=cons(99,seen)}\nreverse(seen)', true) == '(0 2 99 10 12 99)'
	assert continue_result('(define n 0) (do ((i 0 (+ i 1))) ((= i 3) n)
 (set! n (+ n 1)) (+ 10 (continue) missing) missing)', false) == '3'
}

fn test_continue_simultaneous_steps_use_old_bindings_and_restart_on_step_continue() {
	assert continue_result('(define seen (list))
 (do ((i 0 (+ i 1)) (j 10 (+ j i))) ((= i 4) (list j (reverse seen)))
 (set! seen (cons (list i j) seen)) (continue))', false) == '(16 ((0 10) (1 10) (2 11) (3 13)))'
	assert continue_result('(define passes 0) (define trace (list))
 (do ((i 0 (begin (set! trace (cons i trace)) (+ i 1)))
      (j 10 (begin (set! passes (+ passes 1))
         (if (= passes 1) (continue)) (+ j i))))
     ((= i 2) (list j passes (reverse trace))) #f)', false) == '(11 3 (0 0 1))'
}

fn test_continue_effect_only_steps_keep_source_order_without_binding_locations() {
	assert continue_result('(define trace (list))
 (do ((() (set! trace (cons 1 trace))) (i 0 (+ i 1))
      (() (set! trace (cons 2 trace))))
     ((= i 2) (reverse trace)) (continue))', false) == '(1 2 1 2)'
	assert continue_result('(define i 0) (do ((() (set! i (+ i 1)))) ((= i 3) i) (continue))', false) == '3'
	for binding in ['(())', '(() 1 2)', '(() 1 2 3)'] {
		mut vm := new()
		if _ := vm.eval('(do (${binding}) (#t 42))') {
			assert false, binding
		} else {
			assert err.msg().contains('effect-only do binding needs exactly one step')
		}
	}
}

fn test_continue_passes_binding_helpers_and_restores_parameter_context() {
	for body in ['(let () (continue))', '(let* ((x i) (y x)) (continue))', '(letrec ((x i)) (continue))',
		'(let-values (((a b) (values i i))) (continue))', '(let*-values (((a) i) ((b) a)) (continue))',
		'(parameterize ((p 42)) (continue))'] {
		assert continue_result('(define p (make-parameter 1)) (define seen (list))
 (do ((i 0 (begin (set! seen (cons (p) seen)) (+ i 1))))
 ((= i 3) (list (reverse seen) (p))) ${body} missing)', false) == '((1 1 1) 1)', body
	}
}

fn test_continue_conditions_results_and_initializers_keep_lexical_loop_targets() {
	assert continue_result('(do ((i 0 (+ i 1)))
 ((begin (if (< i 3) (continue)) #t) i) missing)', false) == '3'
	assert continue_result('(do ((i 0 (+ i 1)))
 (#t (if (< i 3) (continue)) i) missing)', false) == '3'
	assert continue_result('(define trace (list))
 (do ((i 0 (+ i 1))) ((= i 3) (reverse trace))
 (do ((x (begin (set! trace (cons i trace)) (continue)) 0)) (#f) missing))', false) == '(0 1 2)'
}

fn test_continue_retains_fresh_captured_body_and_iteration_locations() {
	assert continue_result('fs:=list()\nfor(i:=0,i<3,i=i+1){x:=i\nfs=cons(fn(){x},fs)\ncontinue\nmissing}\nmap(fn(f){f()},fs)', true) == '(2 1 0)'
	assert continue_result('(define fs (list))
 (do ((i 0 (+ i 1))) ((= i 3) (map (lambda (f) (f)) fs))
 (set! fs (cons (lambda () i) fs)) (continue))', false) == '(2 1 0)'
	for expression, consumer in {
		'(lambda () i)':        '(lambda (f) (f))'
		'(case-lambda (() i))': '(lambda (f) (f))'
		'(delay i)':            'force'
	} {
		assert continue_result('(define fs (list))
 (do ((i 0 (+ i 1))) ((= i 3) (map ${consumer} fs))
   (let () (let () (set! fs (cons ${expression} fs)))) (continue))', false) == '(2 1 0)', expression
	}
}

fn test_continue_saved_body_continuations_replay_steps_with_original_iteration() {
	mut vm := new()
	first := vm.eval('(define saved #f) (define total 0)
 (list 10 (do ((i 0 (+ i 1))) ((= i 3) total)
   (if (= i 1) (call/cc (lambda (k) (set! saved k) 0)))
   (set! total (+ total i)) (continue) missing) 30)') or { panic(err.msg()) }
	assert write(first) or { panic(err.msg()) } == '(10 3 30)'
	for expected in [6, 9, 12] {
		gc_collect()
		result := vm.call(vm.lookup('saved') or { panic(err.msg()) }, [integer(42)]) or { panic(err.msg()) }
		assert write(result) or { panic(err.msg()) } == '(10 ${expected} 30)'
		assert vm.active.len == 0
	}
}

fn test_continue_barriers_shadowing_macros_and_optional_library_exports() {
	assert continue_result('let((continue(+),),continue(20,22))', true) == '42'
	assert continue_result('continue:=42\ncontinue', true) == '42'
	assert continue_result('(import (rename (only (vile base) continue) (continue next)))
 (do ((i 0 (+ i 1))) ((= i 3) i) (next) missing)', false) == '3'
	assert continue_result('(define-syntax next (syntax-rules () ((_) (continue))))
 (do ((i 0 (+ i 1))) ((= i 3) i) (let ((continue +)) (next)) missing)', false) == '3'
	for source, message in {
		'continue':                            'only valid inside a loop'
		'continue()':                          'only valid inside a loop'
		'while #t {fn(){continue}()}':         'procedure boundary'
		'while #t {let(loop,(),continue())}':  'procedure boundary'
		'while #t {force(delay(continue()))}': 'delayed expression'
		'while #t {continue(42)}':             'continue: expected 0 arguments'
	} {
		mut vm := new()
		if _ := vm.eval_alt(source) {
			assert false, source
		} else {
			assert err is EvalError
			assert err.msg().contains(message), '${source}: ${err.msg()}'
		}
		assert vm.active.len == 0
		assert vm.eval_alt('20+22') or { panic(err.msg()) }.as_integer() or { panic(err.msg()) } == 42
	}
}

fn test_continue_break_and_return_choose_distinct_destinations() {
	assert continue_result('f():={for(i:=0,i<10,i=i+1){if i<2 {continue}\nif i == 4 {return(42)}\nif i == 7 {break}}\nmissing}\nf()', true) == '42'
	assert continue_result('(define sum 0) (do ((i 0 (+ i 1))) ((= i 10) missing)
 (if (< i 2) (continue)) (if (= i 4) (break)) (set! sum (+ sum i))) sum', false) == '5'
}

fn test_continue_for_step_restarts_and_printed_lowering_preserves_steps() {
	assert continue_result('passes:=0\nseen:=list()\nfor(i:=0,i<3,{i=i+1\npasses=passes+1\nif passes == 1 {continue}}){seen=cons(i,seen)}\nlist(passes,reverse(seen))', true) == '(3 (0 2))'
	source := 'for(i:=0,i<3,i=i+1){if i == 1 {continue}\nxs=cons(i,xs)}'
	doc := reader.read_alt(source) or { panic(err.msg()) }
	expanded := doc.arena.write(doc.forms[0]) or { panic(err.msg()) }
	mut vm := new()
	vm.eval('(define xs (list))') or { panic(err.msg()) }
	vm.eval(expanded) or { panic('${expanded}: ${err.msg()}') }
	assert write(vm.eval('(reverse xs)') or { panic(err.msg()) }) or { panic(err.msg()) } == '(0 2)'
	assert continue_result('define-syntax(run,syntax-rules((),((_,n),for(i:=0,i<n,i=i+1){if i == 1 {continue}\nxs=cons(i,xs)})))\nxs:=list()\nrun(3)\nreverse(xs)', true) == '(0 2)'
}

fn test_continue_a_hundred_thousand_iterations_keep_frames_bounded() {
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 8 }) or { panic(err.msg()) }
	assert vm.eval_alt('run(n):={total:=0\nfor(i:=0,i<n,i=i+1){if i%2 == 0 {continue}\ntotal=total+i}\ntotal}\nrun(100000)') or { panic(err.msg()) }.as_integer() or { panic(err.msg()) } == 2500000000
	assert vm.active.len == 0
}
