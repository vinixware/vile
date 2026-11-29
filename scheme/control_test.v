module scheme

import reader

fn control_text(source string) string {
	mut vm := new()
	value := vm.eval(source) or { panic('${source}: ${err}') }
	return write(value) or { panic(err) }
}

fn test_call_with_values_zero_one_many_results_and_side_effect_order() {
	for source, expected in {
		'(call-with-values (lambda () (values)) (lambda () 42))':                                                                             '42'
		'(call-with-values (lambda () (values 42)) (lambda (x) x))':                                                                          '42'
		'(call-with-values (lambda () (values 1 2 3)) +)':                                                                                    '6'
		'(call-with-values (lambda () (values 1 2 3)) list)':                                                                                 '(1 2 3)'
		'(call-with-values (lambda () 42) list)':                                                                                             '(42)'
		'(call-with-values (lambda () (values)) list)':                                                                                       '()'
		'(call-with-values (lambda () (values 1 2)) (lambda (x . xs) (list x xs)))':                                                          '(1 (2))'
		'(call-with-values (lambda () (call-with-values (lambda () (values 1 2)) values)) +)':                                                '3'
		'(call-with-values (lambda () (apply values (list 1 2 3))) list)':                                                                    '(1 2 3)'
		'(let ((values +)) (call-with-values (lambda () (values 1 2)) list))':                                                                '(3)'
		'(let ((n 0)) (list (call-with-values (lambda () (set! n (+ n 1)) (values n (+ n 40))) (lambda (a b) (set! n (+ n 1)) (+ a b))) n))': '(42 2)'
		'(list 10 (call-with-values (lambda () (values 1 2)) +) 20)':                                                                         '(10 3 20)'
	} {
		assert control_text(source) == expected, source
	}
}

fn test_multiple_values_return_to_v_hosts_with_independent_containers() {
	mut vm := new()
	empty := vm.eval('(values)') or { panic(err) }
	assert empty.kind() == .multiple
	assert empty.as_values().len == 0
	assert empty.pointer() == unsafe { nil }
	one := vm.eval('(values 42)') or { panic(err) }
	assert one.kind() == .integer
	assert one.as_integer() or { panic(err) } == 42
	assert one.as_values().len == 1
	result := vm.eval('(values 1 (list 2 3) "retained")') or { panic(err) }
	mut copy := result.as_values()
	assert copy.len == 3
	assert copy[0].as_integer() or { panic(err) } == 1
	copy[0] = integer(99)
	gc_collect()
	assert result.as_values()[0].as_integer() or { panic(err) } == 1
	assert write(result.as_values()[1]) or { panic(err) } == '(2 3)'
	assert result.as_values()[2].as_string() or { panic(err) } == 'retained'
	mut arguments := [integer(1), integer(2)]
	boxed := values(arguments)
	arguments[0] = integer(99)
	assert boxed.as_values()[0].as_integer() or { panic(err) } == 1
	assert sizeof(Value) == 16
	assert sizeof(CallFrame) == 32
}

fn test_call_with_values_errors_keep_original_and_nested_source_locations() {
	mut vm := new()
	for source in ['(call-with-values)', '(call-with-values (lambda () 1))', '(call-with-values 1 list)',
		'(call-with-values (lambda () 1) #f)', '(call-with-values (lambda (x) x) list)',
		'(call-with-values (lambda () (values 1 2)) (lambda (x) x))'] {
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err is EvalError, source
			if err is EvalError {
				assert err.line == 1 && err.column == 1, source
			}
		}
		assert vm.eval('(+ 40 2)') or { panic(err) }.as_integer() or { panic(err) } == 42
	}
	source := '(call-with-values\n  (lambda ()\n    (call-with-values (lambda () (values)) (lambda () 42)))\n  #f)'
	if _ := vm.eval(source) {
		assert false
	} else {
		assert err is EvalError
		if err is EvalError {
			assert err.line == 1 && err.column == 1
		}
	}
	source2 := '(call-with-values\n  (lambda ()\n    (call-with-values (lambda () (values)) #f))\n  list)'
	if _ := vm.eval(source2) {
		assert false
	} else {
		assert err is EvalError
		if err is EvalError {
			assert err.line == 3 && err.column == 5
		}
	}
	bridge := vm.lookup('call-with-values') or { panic(err) }
	if _ := vm.call(bridge, [integer(1), integer(2)]) {
		assert false
	} else {
		assert err is EvalError
		if err is EvalError {
			assert err.line == 0
		}
	}
}

fn test_call_with_values_preserves_tail_calls_and_clears_source_metadata() {
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 4 }) or { panic(err) }
	source := '(define (loop n acc) (if (= n 0) acc
		(call-with-values (lambda () (values (- n 1) (+ acc n))) loop)))
		(loop 100000 0)'
	code := &Code{ doc: reader.read_all(source) or { panic(err) } }
	function := compile_program(code, code.doc.forms)
	mut machine := Machine{ function: function }
	result := machine.run(mut vm) or { panic(err) }
	assert result.as_integer() or { panic(err) } == 5000050000
	assert machine.frames.len == 0
	assert machine.bridge_sites.len == 0
	assert machine.bridge_sites.cap <= 8
	unsafe {
		raw := &BridgeSite(machine.bridge_sites.data)
		// This tail loop repeatedly used slot zero; never read uninitialized
		// spare capacity while checking that its discarded source was cleared.
		assert isnil(raw[0].site.function)
	}
}
