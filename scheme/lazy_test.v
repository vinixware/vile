module scheme

import reader

fn lazy_text(source string) string {
	mut vm := new()
	return write(vm.eval(source) or { panic('${source}: ${err}') }) or { panic(err) }
}

fn test_promise_predicate_and_eager_constructor_preserve_identity_and_values() {
	assert lazy_text('(map promise? (list 0 #f (list) (cons 1 2) "x" (quote x) #\\a #(1) +))') == '(#f #f #f #f #f #f #f #f #f)'
	assert lazy_text('(define count 0)
		(define p (make-promise (begin (set! count (+ count 1)) (cons 20 22))))
		(list count (promise? p) (eq? p (make-promise p))
		  (eq? (force p) (force p)) (force p))') == '(1 #t #t #t (20 . 22))'
	assert lazy_text('(let ((p (delay (error-do-not-evaluate))))
		(list (promise? p) (eq? p (make-promise p))))') == '(#t #t)'
	for source, expected in {
		'(force (make-promise #f))':                                                     '#f'
		'(force (make-promise (list)))':                                                 '()'
		'(force (delay-force (make-promise 42)))':                                       '42'
		'(force (delay (delay 42)))':                                                    '#<promise>'
		'(force (delay-force (delay 42)))':                                              '42'
		'(call-with-values (lambda () (force (delay-force (delay (values 20 22))))) +)': '42'
		'(call-with-values (lambda () (force (make-promise (values)))) list)':           '()'
	} {
		assert lazy_text(source) == expected, source
	}
}

fn test_lazy_chains_are_delayed_and_all_aliases_memoize_one_mutable_result() {
	assert lazy_text('(define count 0)
		(define p (delay (begin (set! count (+ count 1)) (cons 1 2))))
		(define q (delay-force p)) (define r (delay-force q))
		(define before count) (define answer (force r)) (set-car! answer 42)
		(list before count (eq? answer (force p)) (eq? answer (force q))
		  (eq? answer (force r)) (force p))') == '(0 1 #t #t #t (42 . 2))'
	assert lazy_text('(define n 0)
		(define p (delay-force (begin (set! n (+ n 1)) (delay (+ n 41)))))
		(list n (force p) (force p) n)') == '(0 42 42 1)'
}

fn test_lazy_memoization_survives_recursive_forcing_and_first_result_wins() {
	assert lazy_text('(define count 0)
		(define p (delay-force (begin (set! count (+ count 1))
		  (if (= count 6) (make-promise count) (make-promise (force p))))))
		(list (force p) (force p) count)') == '(6 6 6)'
	assert lazy_text('(define started #f)
		(define p (delay-force (if started (make-promise 1)
		  (begin (set! started #t) (force p) (make-promise 101)))))
		(list (force p) (force p))') == '(1 1)'
	assert lazy_text('(define count 5)
		(define p (delay (if (= count 0) count
		  (begin (set! count (- count 1)) (force p)
		    (set! count (+ count 2)) count))))
		(define q (delay-force p))
		(list (force q) count (force p))') == '(0 10 0)'
}

fn test_lazy_forcing_runs_long_chains_with_bounded_frames_stack_and_metadata() {
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 3 }) or { panic(err) }
	vm.register('check-depth', fn (mut vm VM, args []Value) !Value {
		assert args.len == 0
		machine := vm.active.last()
		assert machine.frames.len <= 3
		assert machine.stack.len < 16
		assert machine.bridge_sites.len <= 3
		gc_collect()
		return unspecified()
	}) or { panic(err) }
	assert vm.eval('(define (next n)
		(delay-force (if (= n 0) (make-promise 42)
		  (begin (if (= (modulo n 10000) 0) (check-depth)) (next (- n 1))))))
		(define p (next 100000)) (force p)') or { panic(err) }.as_integer() or { panic(err) } == 42
	assert promise_root(vm.lookup('p') or { panic(err) }).ready
	assert vm.eval('(force p)') or { panic(err) }.as_integer() or { panic(err) } == 42
}

fn test_repeated_outer_wrapping_does_not_retain_a_growing_forwarding_chain() {
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 4 }) or { panic(err) }
	assert vm.eval('(define p (delay 42))
		(define (wrap n) (if (= n 0) (force p)
		  (begin (force (delay-force p)) (wrap (- n 1)))))
		(wrap 10000)') or { panic(err) }.as_integer() or { panic(err) } == 42
	mut node := promise_pointer(vm.lookup('p') or { panic(err) })
	mut depth := 0
	for node.forwarded {
		assert isnil(node.function)
		assert isnil(node.env)
		node = promise_pointer(node.result)
		depth++
		assert depth <= 1
	}
	assert node.ready
	assert isnil(node.function)
	assert isnil(node.env)
}

fn test_lazy_stream_filter_skips_a_long_prefix_and_keeps_shared_heads_memoized() {
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 8 }) or { panic(err) }
	assert write(vm.eval('(define seen 0)
		(define (from n) (delay (begin (set! seen (+ seen 1)) (cons n (from (+ n 1))))))
		(define (filter p? s) (delay-force
		  (let ((item (force s))) (if (p? (car item))
		    (delay (cons (car item) (filter p? (cdr item))))
		    (filter p? (cdr item))))))
		(define s (from 0)) (define found (filter (lambda (n) (>= n 20000)) s))
		(list (car (force found)) (car (force found)) seen (car (force s)))') or { panic(err) }) or { panic(err) } == '(20000 20000 20001 0)'
}

fn test_lazy_continuations_preserve_the_original_thunk_finish_kind() {
	mut vm := new()
	assert vm.eval('(define saved #f)
		(define p (delay-force (call/cc (lambda (k) (set! saved k) (delay 42)))))
		(force p)') or { panic(err) }.as_integer() or { panic(err) } == 42
	gc_collect()
	// Even a now-invalid candidate is discarded after the first completion.
	assert vm.eval('(saved 99)') or { panic(err) }.as_integer() or { panic(err) } == 42
	assert vm.eval('(force p)') or { panic(err) }.as_integer() or { panic(err) } == 42
	assert vm.active.len == 0
	// Advance from a lazy thunk to an unfinished ordinary delay, then return
	// through the saved lazy continuation. Its result still needs flattening.
	mut pending := new()
	pending.eval('(define saved #f) (define escape #f)
		(define q (delay (escape 7)))
		(define p (delay-force (call/cc (lambda (k) (set! saved k) q))))') or { panic(err) }
	assert pending.eval('(call/cc (lambda (k) (set! escape k) (force p)))') or { panic(err) }.as_integer() or { panic(err) } == 7
	gc_collect()
	assert pending.eval('(saved (make-promise 42))') or { panic(err) }.as_integer() or { panic(err) } == 42
	assert pending.eval('(force q)') or { panic(err) }.as_integer() or { panic(err) } == 42
}

fn test_lazy_host_reentry_and_dynamic_wind_share_memoized_state() {
	mut vm := new()
	vm.register('force-from-host', fn (mut vm VM, args []Value) !Value {
		force := vm.lookup('force')!
		return vm.call(force, args)
	}) or { panic(err) }
	assert vm.eval('(define started #f)
		(define p (delay-force (if started (make-promise 42)
		  (begin (set! started #t) (make-promise (+ 100 (force-from-host p)))))))
		(force p)') or { panic(err) }.as_integer() or { panic(err) } == 42
	assert vm.active.len == 0
	assert lazy_text('(define log (list)) (define saved #f)
		(define p (delay-force (dynamic-wind
		  (lambda () (set! log (cons 1 log)))
		  (lambda () (call/cc (lambda (k) (set! saved k) (delay 42))))
		  (lambda () (set! log (cons 2 log))))))
		(force p) (reverse log)') == '(1 2)'
	vm.eval('(define log (list)) (define saved #f)
		(define p (delay-force (dynamic-wind
		  (lambda () (set! log (cons 1 log)))
		  (lambda () (call/cc (lambda (k) (set! saved k) (delay 42))))
		  (lambda () (set! log (cons 2 log))))))') or { panic(err) }
	assert vm.eval('(force p)') or { panic(err) }.as_integer() or { panic(err) } == 42
	assert vm.eval('(saved (make-promise 99))') or { panic(err) }.as_integer() or { panic(err) } == 42
	assert write(vm.eval('(reverse log)') or { panic(err) }) or { panic(err) } == '(1 2 1 2)'
}

fn test_lazy_thunks_and_joined_promises_can_escape_and_resume_before_completion() {
	mut vm := new()
	assert lazy_text('(define saved #f) (define escape #f)
		(define q (delay (call/cc (lambda (k) (set! saved k) (escape 7)))))
		(define p (delay-force q))
		(define first (call/cc (lambda (k) (set! escape k) (force p))))
		(list first (promise? p) (promise? q))') == '(7 #t #t)'
	vm.eval('(define saved #f) (define escape #f)
		(define q (delay (call/cc (lambda (k) (set! saved k) (escape 7)))))
		(define p (delay-force q))') or { panic(err) }
	assert vm.eval('(call/cc (lambda (k) (set! escape k) (force p)))') or { panic(err) }.as_integer() or { panic(err) } == 7
	gc_collect()
	assert vm.eval('(saved 42)') or { panic(err) }.as_integer() or { panic(err) } == 42
	assert write(vm.eval('(list (force p) (force q))') or { panic(err) }) or { panic(err) } == '(42 42)'
	assert vm.eval('(force q)') or { panic(err) }.as_integer() or { panic(err) } == 42
}

fn test_lazy_errors_ownership_budgets_and_source_positions_are_recoverable() {
	mut vm := new_with_options(Options{ max_steps: 10000, max_frames: 8 }) or { panic(err) }
	for source in ['(delay-force)', '(delay-force 1 2)', '(force (delay-force 42))',
		'(force (delay-force (values)))', '(force (delay-force (values 1 2)))',
		'(force (delay-force (define x 42)))', '(make-promise)', '(make-promise 1 2)', '(promise?)',
		'(promise? 1 2)', '(letrec ((p (delay-force p))) (force p))',
		'(define (infinite) (delay-force (infinite))) (force (infinite))'] {
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err is EvalError, source
		}
		assert vm.active.len == 0
		assert vm.eval('42') or { panic(err) }.as_integer() or { panic(err) } == 42
	}
	vm.eval('(define bad #t) (define p (delay-force (if bad 42 (make-promise 42))))') or { panic(err) }
	if _ := vm.eval('(force p)') {
		assert false
	}
	vm.eval('(set! bad #f)') or { panic(err) }
	assert vm.eval('(force p)') or { panic(err) }.as_integer() or { panic(err) } == 42
	if _ := vm.eval('(define p (delay-force\n  (/ 1 0)))\n(force p)') {
		assert false
	} else {
		assert err is EvalError
		if err is EvalError {
			assert err.line == 2 && err.column == 3
		}
	}
	foreign := vm.eval('(make-promise 42)') or { panic(err) }
	mut other := new()
	other.define('foreign', foreign) or { panic(err) }
	assert other.eval('(eq? foreign (make-promise foreign))') or { panic(err) }.as_boolean() or { panic(err) }
	for source in ['(force foreign)', '(force (delay-force foreign))'] {
		if _ := other.eval(source) {
			assert false
		} else {
			assert err.msg().contains('another VM')
		}
	}
}

fn test_lazy_forms_share_both_frontends_and_allow_lexical_and_macro_shadowing() {
	mut vm := new()
	assert write(vm.eval_alt('p:=delay-force(delay(20+22))\n[promise?(p),force(p),eq?(p,make-promise(p))]') or { panic(err) }) or { panic(err) } == '#(#t 42 #t)'
	assert vm.eval_alt('force(delay-force(make-promise(42)))') or { panic(err) }.as_integer() or { panic(err) } == 42
	assert vm.eval_alt('use(delay-force):={delay-force(20,22)}\nuse(+)') or { panic(err) }.as_integer() or { panic(err) } == 42
	for source in ['delay-force()', 'delay-force(1,2)', 'force(delay-force(1))'] {
		if _ := vm.eval_alt(source) {
			assert false
		} else {
			assert err is EvalError
		}
	}
	if _ := vm.eval_alt('delay-force(') {
		assert false
	} else {
		assert err is reader.ReadError
		if err is reader.ReadError {
			assert err.incomplete
		}
	}
	if _ := vm.eval('(delay-force') {
		assert false
	} else {
		assert err is reader.ReadError
		if err is reader.ReadError {
			assert err.incomplete
		}
	}
	assert lazy_text('(let ((delay-force +)) (delay-force 20 22))') == '42'
	assert lazy_text('(define delay-force +) (delay-force 20 22)') == '42'
	assert lazy_text('(let ((force (lambda (x) 999))) (force (delay-force (delay 42))))') == '999'
	assert lazy_text('(let ((actual-force force))
		(let ((force (lambda (x) 999))) (actual-force (delay-force (delay 42)))))') == '42'
	assert lazy_text('(define-syntax lazy (syntax-rules () ((_ value) (delay-force (make-promise value)))))
		(force (lazy 42))') == '42'
	assert lazy_text('(define-syntax lazy (syntax-rules () ((_ value) (delay-force (make-promise value)))))
		(let ((make-promise (lambda (x) 999))) (force (lazy 42)))') == '42'
}
