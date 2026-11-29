module scheme

fn wind_text(source string) string {
	mut vm := new()
	value := vm.eval(source) or { panic('${source}: ${err}') }
	return write(value) or { panic(err) }
}

fn test_dynamic_wind_returns_all_body_values_and_ignores_callback_results() {
	for source, expected in {
		'(dynamic-wind (lambda () 999) (lambda () 42) (lambda () -1))':                                                                                                 '42'
		'(call-with-values (lambda () (dynamic-wind (lambda () (values)) (lambda () (values 20 22)) (lambda () (values 1 2 3)))) +)':                                   '42'
		'(call-with-values (lambda () (dynamic-wind (lambda () #f) (lambda () (values)) (lambda () #f))) (lambda () 42))':                                              '42'
		'(define path (list)) (define (add x) (set! path (cons x path)))
		 (dynamic-wind (lambda () (add 1)) (lambda () (add 2)) (lambda () (add 3))) (reverse path)': '(1 2 3)'
	} {
		assert wind_text(source) == expected, source
	}
}

fn test_r5rs_dynamic_wind_example() {
	assert wind_text('(let ((path (list)) (c #f))
		(let ((add (lambda (s) (set! path (cons s path)))))
		  (dynamic-wind (lambda () (add (quote connect)))
		    (lambda () (add (call/cc (lambda (c0) (set! c c0) (quote talk1)))))
		    (lambda () (add (quote disconnect))))
		  (if (< (length path) 4) (c (quote talk2)) (reverse path))))') == '(connect talk1 disconnect connect talk2 disconnect)'
}

fn test_deep_winding_uses_vm_frames_and_preserves_every_callback() {
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 4096 }) or { panic(err) }
	value := vm.eval('(define before-count 0) (define after-count 0) (define saved #f)
		(define (before) (set! before-count (+ before-count 1)))
		(define (after) (set! after-count (+ after-count 1)))
		(define (nest n)
		  (if (= n 0) (call/cc (lambda (k) (set! saved k) 0))
		    (dynamic-wind before (lambda () (nest (- n 1))) after)))
		(nest 2000)') or { panic(err) }
	assert value.as_integer() or { panic(err) } == 0
	assert write(vm.eval('(list before-count after-count)') or { panic(err) }) or { panic(err) } == '(2000 2000)'
	gc_collect()
	assert vm.eval('(saved 42)') or { panic(err) }.as_integer() or { panic(err) } == 42
	assert write(vm.eval('(list before-count after-count)') or { panic(err) }) or { panic(err) } == '(4000 4000)'
	assert vm.active.len == 0
}

fn test_continuation_escape_and_multishot_reentry_across_host_calls() {
	mut vm := new()
	value := vm.eval('(define path (list)) (define saved #f)
		(define (add x) (set! path (cons x path)))
		(call/cc (lambda (exit)
		  (dynamic-wind (lambda () (add 1))
		    (lambda () (let ((n (call/cc (lambda (k) (set! saved k) 0))))
		      (add n) (exit (+ n 10))))
		    (lambda () (add 2)))))') or { panic(err) }
	assert value.as_integer() or { panic(err) } == 10
	saved := vm.lookup('saved') or { panic(err) }
	for n in 1 .. 21 {
		gc_collect()
		assert vm.call(saved, [integer(n)]) or { panic(err) }.as_integer() or { panic(err) } == n + 10
		assert vm.active.len == 0
	}
	path := vm.eval('(reverse path)') or { panic(err) }
	mut expected := []Value{}
	for n in 0 .. 21 {
		expected << integer(1)
		expected << integer(n)
		expected << integer(2)
	}
	assert eqv(vm.eval('(length path)') or { panic(err) }, integer(63))
	assert equal(path, list(expected))
}

fn test_nested_transfers_keep_common_extent_and_order_exits_before_entries() {
	assert wind_text('(define path (list)) (define left #f) (define phase 0)
		(define (add x) (set! path (cons x path)))
		(dynamic-wind (lambda () (add 1))
		  (lambda ()
		    (dynamic-wind (lambda () (add 2))
		      (lambda () (dynamic-wind (lambda () (add 3))
		        (lambda () (call/cc (lambda (k) (set! left k) #f)))
		        (lambda () (add 4))))
		      (lambda () (add 5)))
		    (if (= phase 0)
		      (dynamic-wind (lambda () (add 6))
		        (lambda () (dynamic-wind (lambda () (add 7))
		          (lambda () (set! phase 1) (left #t))
		          (lambda () (add 8))))
		        (lambda () (add 9)))))
		  (lambda () (add 10)))
		(reverse path)') == '(1 2 3 4 5 6 7 8 9 2 3 4 5 10)'
}

fn test_distinct_extents_with_identical_callbacks_are_not_conflated() {
	assert wind_text('(define path (list)) (define left #f) (define phase 0)
		(define (before) (set! path (cons 1 path)))
		(define (after) (set! path (cons 2 path)))
		(dynamic-wind before
		  (lambda () (call/cc (lambda (k) (set! left k) #f))) after)
		(if (= phase 0) (dynamic-wind before (lambda () (set! phase 1) (left #f)) after))
		(reverse path)') == '(1 2 1 2 1 2)'
}

fn test_private_pending_body_result_survives_reentry_into_other_invocations() {
	// Capturing within a before/after callback is undefined in R5RS. We still
	// preserve private pending results consistently rather than corrupting them.
	mut vm := new()
	value := vm.eval('(define body-k #f) (define after-k #f)
		(dynamic-wind (lambda () #f)
		  (lambda () (call/cc (lambda (k) (set! body-k k) 10)))
		  (lambda () (call/cc (lambda (k) (if after-k #f (set! after-k k)) #f))))') or { panic(err) }
	assert value.as_integer() or { panic(err) } == 10
	assert vm.eval('(body-k 20)') or { panic(err) }.as_integer() or { panic(err) } == 20
	assert vm.eval('(after-k #f)') or { panic(err) }.as_integer() or { panic(err) } == 10
	assert vm.eval('(body-k 30)') or { panic(err) }.as_integer() or { panic(err) } == 30
	assert vm.eval('(after-k #f)') or { panic(err) }.as_integer() or { panic(err) } == 10
}

fn test_nested_native_entry_exits_its_extents_before_the_parent_entry() {
	mut vm := new()
	mut reached := [0]
	vm.register('enter-native', fn [mut reached] (mut vm VM, _args []Value) !Value {
		vm.eval('(dynamic-wind (lambda () (add 3)) (lambda () (exit 42)) (lambda () (add 4)))')!
		reached[0]++
		return integer(-1)
	}) or { panic(err) }
	value := vm.eval('(define path (list)) (define exit #f)
		(define (add x) (set! path (cons x path)))
		(call/cc (lambda (k) (set! exit k)
		  (dynamic-wind (lambda () (add 1)) (lambda () (enter-native)) (lambda () (add 2)))))') or { panic(err) }
	assert value.as_integer() or { panic(err) } == 42
	assert reached[0] == 0
	assert write(vm.eval('(reverse path)') or { panic(err) }) or { panic(err) } == '(1 3 4 2)'
	assert vm.active.len == 0
}

fn nested_wind_source(depth int, offset int, body string) string {
	mut source := body
	for i := depth - 1; i >= 0; i-- {
		id := offset + i + 1
		source = '(dynamic-wind (lambda () (record ${id})) (lambda () ${source}) (lambda () (record ${-id})))'
	}
	return source
}

@[heap]
struct WindTrace {
mut:
	values []i64
}

fn test_all_short_nested_exit_and_reentry_depths_against_an_independent_path_model() {
	for entering in 1 .. 9 {
		for exiting in 1 .. 9 {
			mut vm := new()
			mut trace := &WindTrace{}
			vm.register('record', fn [mut trace] (mut _vm VM, args []Value) !Value {
				trace.values << args[0].as_integer()!
				return unspecified()
			}) or { panic(err) }
			target := nested_wind_source(entering, 0, '(call/cc (lambda (k) (set! saved k) 0))')
			assert vm.eval('(define saved #f) ${target}') or { panic(err) }.as_integer() or { panic(err) } == 0
			mut expected := []i64{}
			for id in 1 .. entering + 1 { expected << i64(id) }
			for id := entering; id > 0; id-- { expected << i64(-id) }
			assert trace.values == expected
			source := nested_wind_source(exiting, 100, '(saved 42)')
			assert vm.eval(source) or { panic(err) }.as_integer() or { panic(err) } == 42
			for id in 101 .. 101 + exiting { expected << i64(id) }
			for id := 100 + exiting; id > 100; id-- { expected << i64(-id) }
			for id in 1 .. entering + 1 { expected << i64(id) }
			for id := entering; id > 0; id-- { expected << i64(-id) }
			assert trace.values == expected, 'exiting ${exiting}, entering ${entering}'
			assert vm.active.len == 0
		}
	}
}

fn test_dynamic_wind_errors_keep_source_sites_and_do_not_leak_entry_state() {
	mut vm := new()
	for source in ['(dynamic-wind)', '(dynamic-wind (lambda () 1) 2 (lambda () 3))',
		'(dynamic-wind (lambda (x) x) (lambda () 2) (lambda () 3))',
		'(dynamic-wind (lambda () 1) (lambda () (/ 1 0)) (lambda () 3))',
		'(dynamic-wind (lambda () 1) (lambda () 2) (lambda () (/ 1 0)))'] {
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err is EvalError, source
			if err is EvalError {
				assert err.line == 1 && err.column > 0, source
			}
		}
		assert vm.active.len == 0
		assert vm.eval('(dynamic-wind (lambda () 1) (lambda () 42) (lambda () 3))') or { panic(err) }.as_integer() or { panic(err) } == 42
	}
	// No wind-transfer machinery is allocated along the normal return path.
	assert isnil(vm.wind_transfer_function)
	limited := Options{ max_steps: 500, max_frames: 16 }
	mut bounded := new_with_options(limited) or { panic(err) }
	if _ := bounded.eval('(define saved #f)
		(dynamic-wind (lambda () #f) (lambda () (call/cc (lambda (k) (set! saved k) #f))) (lambda () #f))
		(saved #f)') {
		assert false
	} else {
		assert err is EvalError
	}
	assert bounded.active.len == 0
}
