module scheme

fn loop_control_result(source string, alternate bool) string {
	mut vm := new_with_options(Options{ max_steps: 10000000, max_frames: 12 }) or { panic(err.msg()) }
	value := if alternate {
		vm.eval_alt(source) or { panic('${source}: ${err.msg()}') }
	} else {
		vm.eval(source) or { panic('${source}: ${err.msg()}') }
	}
	return write(value) or { panic(err.msg()) }
}

fn test_break_exits_nearest_for_while_and_do_without_running_steps() {
	assert loop_control_result('trace:=list()\nfor(i:=0,i<5,{trace=cons(9,trace),i=i+1}){trace=cons(i,trace)\nif i == 2 {break}\ntrace=cons(8,trace)}\nreverse(trace)', true) == '(0 8 9 1 8 9 2)'
	assert loop_control_result('i:=0\nwhile i<5 {i=i+1\nif i == 3 {break()\nmissing}}\ni', true) == '3'
	assert loop_control_result('(define steps 0) (define seen 0)
 (do ((i 0 (begin (set! steps (+ steps 1)) (+ i 1)))) ((= i 5) missing)
   (set! seen i) (if (= i 2) (break))) (list seen steps)', false) == '(2 2)'
	assert loop_control_result('seen:=list()\nfor(i:=0,i<3,i=i+1){for(j:=0,j<3,j=j+1){if j == 1 {break}\nseen=cons(i*10+j,seen)}\nseen=cons(99,seen)}\nreverse(seen)', true) == '(0 99 10 99 20 99)'
}

fn test_break_skips_pending_calls_and_returns_unspecified_from_the_loop() {
	assert loop_control_result('(define n 0)
 (define result (do ((i 0 (+ i 1))) ((= i 4) 99)
   (set! n (+ n 1)) (+ 1 (break) missing) missing)) (list result n)', false) == '(#<unspecified> 1)'
	assert loop_control_result('f():={for(i:=0,i<5,i=i+1){break}\n42}\nf()', true) == '42'
	assert loop_control_result('(do () (#f) (break))', false) == '#<unspecified>'
}

fn test_break_passes_through_binding_helpers_and_restores_parameters() {
	for body in ['(let ((x 42)) (break))', '(let* ((x 20) (y 22)) (break))', '(letrec ((x 42)) (break))',
		'(letrec* ((x 20) (y x)) (break))', '(let-values (((x y) (values 20 22))) (break))',
		'(let*-values (((x) 20) ((y) x)) (break))', '(parameterize ((p 42)) (break))'] {
		assert loop_control_result('(define p (make-parameter 1))
 (do () (#f) ${body} missing) (p)', false) == '1', body
	}
	assert loop_control_result('(define p (make-parameter 1))
 (parameterize ((p 20))
   (list (do () (#f) (parameterize ((p 42)) (p 43) (break))) (p)))', false) == '(#<unspecified> 20)'
}

fn test_break_handles_conditions_termination_results_steps_and_outer_initializers() {
	assert loop_control_result('(do ((x 0 (+ x 1))) ((begin (break) #f) missing) missing)', false) == '#<unspecified>'
	assert loop_control_result('(do () (#t (break) missing))', false) == '#<unspecified>'
	assert loop_control_result('(define n 0) (do ((x 0 (begin (set! n (+ n 1)) (break))))
 ((= x 3) missing) 42) n', false) == '1'
	// An initializer is evaluated before entering its own loop. It can still
	// exit an enclosing loop, even when the inner loop has break in its body.
	assert loop_control_result('(define n 0) (do () (#f)
 (do ((x (begin (set! n 42) (break)) 1)) (#f) (break)) missing) n', false) == '42'
}

fn test_break_retains_captured_iteration_locals_and_outer_pending_values() {
	assert loop_control_result('fs:=list()\nfor(i:=0,i<5,i=i+1){x:=i\nfs=cons(fn(){x},fs)\nif i == 2 {break}}\nmap(fn(f){f()},fs)', true) == '(2 1 0)'
	assert loop_control_result('(define fs (list))
 (list 10 (do ((x 0 (+ x 1))) ((= x 5) missing)
   (set! fs (cons (lambda () x) fs)) (if (= x 2) (break)))
   30 (map (lambda (f) (f)) fs))', false) == '(10 #<unspecified> 30 (2 1 0))'
}

fn test_break_saved_continuations_replay_loop_exit_and_caller_prefix() {
	mut vm := new()
	first := vm.eval('(define saved #f) (define count 0)
 (list 10 (do ((i 0 (+ i 1))) ((= i 2) missing)
   (call/cc (lambda (k) (set! saved k) 0))
   (set! count (+ count 1)) (parameterize () (break)) missing) 30 count)') or { panic(err.msg()) }
	assert write(first) or { panic(err.msg()) } == '(10 #<unspecified> 30 1)'
	for n in 2 .. 5 {
		gc_collect()
		result := vm.call(vm.lookup('saved') or { panic(err.msg()) }, [integer(n)]) or { panic(err.msg()) }
		assert write(result) or { panic(err.msg()) } == '(10 #<unspecified> 30 ${n})'
		assert vm.active.len == 0
	}
	assert write(first) or { panic(err.msg()) } == '(10 #<unspecified> 30 1)'
}

fn test_break_restores_saved_parameter_locations_and_enclosing_wind_callbacks() {
	mut vm := new()
	first := vm.eval('(define saved #f) (define path (list)) (define p (make-parameter 1))
 (define (mark x) (set! path (cons x path)))
 (dynamic-wind (lambda () (mark 10))
   (lambda ()
     (do () (#f) (parameterize ((p 20))
       (call/cc (lambda (k) (set! saved k) 0)) (p (+ (p) 1)) (break)))
     (mark (p)) 42)
   (lambda () (mark 30)))') or { panic(err.msg()) }
	assert first.as_integer() or { panic(err.msg()) } == 42
	assert write(vm.eval('(reverse path)') or { panic(err.msg()) }) or { panic(err.msg()) } == '(10 1 30)'
	for _ in 0 .. 2 {
		gc_collect()
		assert vm.call(vm.lookup('saved') or { panic(err.msg()) }, [integer(0)]) or { panic(err.msg()) }.as_integer() or { panic(err.msg()) } == 42
		assert vm.eval('(p)') or { panic(err.msg()) }.as_integer() or { panic(err.msg()) } == 1
	}
	assert write(vm.eval('(reverse path)') or { panic(err.msg()) }) or { panic(err.msg()) } == '(10 1 30 10 1 30 10 1 30)'
}

fn test_break_keyword_shadowing_aliases_macros_and_library_exports() {
	assert loop_control_result('let((break(+),),break(20,22))', true) == '42'
	assert loop_control_result('f(break):=break(20,22)\nf(+)', true) == '42'
	assert loop_control_result('break:=42\nbreak', true) == '42'
	assert loop_control_result('import(prefix(only((vile,base),break),r:))\nx:=0\nwhile x<5 {x=x+1\nr:break()}\nx', true) == '1'
	assert loop_control_result('(define-syntax stop (syntax-rules () ((_) (break))))
 (define n 0) (do () (#f) (set! n (+ n 1)) (let ((break +)) (stop)) missing) n', false) == '1'
	assert loop_control_result('(define-library (test stop-loop)
 (export run) (import (scheme base) (only (vile base) break))
 (begin (define (run) (do () (#f) (break)) 42))) (import (test stop-loop)) (run)', false) == '42'
}

fn test_break_scope_and_arity_failures_are_located_and_recoverable() {
	for source, message in {
		'break':                            'only valid inside a loop'
		'break()':                          'only valid inside a loop'
		'f():={break}\nf()':                'cannot cross a procedure boundary'
		'while #t {fn(){break}()}':         'cannot cross a procedure boundary'
		'while #t {let(loop,(),break())}':  'cannot cross a procedure boundary'
		'while #t {force(delay(break()))}': 'cannot cross a delayed expression'
		'while #t {break(42)}':             'break: expected 0 arguments'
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
	assert loop_control_result('if #f {break} else {42}', true) == '42'
	assert loop_control_result('for(i:=0,i<5,i=i+1){\nbreak\n}\n42', true) == '42'
}

fn test_break_and_return_choose_distinct_loop_and_source_boundaries() {
	assert loop_control_result('f():={for(i:=0,i<5,i=i+1){break}\nreturn(42)\nmissing}\nf()', true) == '42'
	assert loop_control_result('f():={for(i:=0,i<5,i=i+1){if i == 2 {return(42)}\nif #f {break}}\nmissing}\nf()', true) == '42'
	assert loop_control_result('f():={while #t {for(i:=0,i<5,i=i+1){break}\nreturn(42)}\nmissing}\nf()', true) == '42'
}

fn test_break_tail_loops_and_repeated_loop_entries_keep_frames_bounded() {
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 3 }) or { panic(err.msg()) }
	result := vm.eval('(define (run n) (if (= n 0) 42
   (begin (do ((i 0 (+ i 1))) ((= i 2) missing) (if (= i 1) (break)))
     (run (- n 1))))) (run 10000)') or { panic(err.msg()) }
	assert result.as_integer() or { panic(err.msg()) } == 42
	assert vm.active.len == 0
}
