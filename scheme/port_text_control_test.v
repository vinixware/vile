module scheme

fn text_control_eval(mut vm VM, source string) Value {
	return vm.eval(source) or { panic('${source}: ${err}') }
}

fn test_call_with_port_closes_after_normal_return_and_preserves_multiple_values() {
	mut vm := new()
	assert text_control_eval(mut vm, '(call-with-port (open-input-string "20 22")
	 (lambda (p) (+ (read p) (read p))))').as_integer() or { panic(err) } == 42
	assert text_control_eval(mut vm, '(define out (open-output-string))
	 (call-with-values
	  (lambda () (call-with-port out (lambda (p) (display "a" p) (values 20 22)))) +)').as_integer() or { panic(err) } == 42
	assert !text_control_eval(mut vm, '(output-port-open? out)').is_true()
	assert text_control_eval(mut vm, '(get-output-string out)').text() == 'a'
	assert vm.eval_alt('call-with-port(open-input-string("42"),fn(p){read(p)})') or { panic(err) }.as_integer() or { panic(err) } == 42
	for source in ['(call-with-port 1 (lambda (p) 0))', '(call-with-port (open-output-string) 1)',
		'(call-with-port)', '(call-with-port out (lambda () 0))'] {
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err.msg() != ''
		}
	}
}

fn test_call_with_port_escape_keeps_port_open_until_actual_callback_return() {
	mut vm := new()
	assert text_control_eval(mut vm, '(define saved #f) (define out (open-output-string))
	 (call/cc (lambda (exit)
	  (call-with-port out (lambda (p)
	   (display "a" p)
	   (call/cc (lambda (k) (set! saved k) (exit 10)))
	   (display "b" p) 42))))').as_integer() or { panic(err) } == 10
	assert text_control_eval(mut vm, '(output-port-open? out)').is_true()
	gc_collect()
	assert vm.call(vm.lookup('saved') or { panic(err) }, [integer(0)]) or { panic(err) }.as_integer() or { panic(err) } == 42
	assert !text_control_eval(mut vm, '(output-port-open? out)').is_true()
	assert text_control_eval(mut vm, '(get-output-string out)').text() == 'ab'
	if _ := vm.call(vm.lookup('saved') or { panic(err) }, [integer(0)]) {
		assert false
	} else {
		assert err.msg().contains('closed')
	}
	assert isnil(vm.ports.bindings)
}

@[heap]
struct ReentrantFlushWriter {
	vm &VM
mut:
	port Value
	jump bool
}

fn (mut sink ReentrantFlushWriter) write(bytes []u8) !int {
	return bytes.len
}

fn (mut sink ReentrantFlushWriter) flush() ! {
	if sink.jump {
		sink.vm.eval('(escape 42)')!
	} else {
		sink.vm.flush_output_port(sink.port)!
	}
}

fn test_flush_guards_survive_reentry_errors_and_native_nonlocal_exits() {
	mut vm := new()
	mut sink := &ReentrantFlushWriter{ vm: vm }
	port := vm.output_port(sink) or { panic(err) }
	sink.port = port
	vm.set_output_port(port) or { panic(err) }
	if _ := vm.eval('(flush-output-port)') {
		assert false
	} else {
		assert err.msg().contains('already active')
	}
	assert !port.output_pointer().busy && !port.output_pointer().closed
	sink.jump = true
	assert text_control_eval(mut vm, '(define escape #f)
	 (call/cc (lambda (k) (set! escape k) (flush-output-port) 0))').as_integer() or { panic(err) } == 42
	assert !port.output_pointer().busy && !port.output_pointer().closed
	assert vm.active.len == 0
}

fn test_text_port_errors_retain_source_positions_and_function_shadowing() {
	mut vm := new()
	assert text_control_eval(mut vm, '(let ((read-string +)) (read-string 20 22))').as_integer() or { panic(err) } == 42
	assert vm.eval_alt('read-string := +\nread-string(20,22)') or { panic(err) }.as_integer() or { panic(err) } == 42
	for source in ['(begin\n (write-string #f))', '(begin\n (parameterize ((current-input-port 1)) 0))'] {
		if _ := vm.eval(source) {
			assert false
		} else {
			assert err is EvalError
			if err is EvalError {
				assert err.line == 2
			}
		}
	}
	if _ := vm.eval_alt('x:=1\nwrite-string(#f)') {
		assert false
	} else {
		assert err is EvalError
		if err is EvalError {
			assert err.line == 2
		}
	}
}

@[heap]
struct CleanupSelectionWriter {
	vm       &VM
	expected Value
mut:
	observed_outer bool
}

fn (mut sink CleanupSelectionWriter) write(bytes []u8) !int {
	return bytes.len
}

fn (mut sink CleanupSelectionWriter) flush() ! {
	sink.observed_outer = eqv(sink.vm.current_output_port()!, sink.expected)
}

fn test_error_cleanup_flush_callbacks_observe_restored_host_parameter_base() {
	mut vm := new()
	base := vm.open_output_string() or { panic(err) }
	vm.set_output_port(base) or { panic(err) }
	mut sink := &CleanupSelectionWriter{ vm: vm, expected: base }
	port := vm.output_port(sink) or { panic(err) }
	vm.define('cleanup-port', port) or { panic(err) }
	if _ := vm.eval('(parameterize ((current-output-port (open-output-string)))
	 (call-with-port cleanup-port (lambda (p) (car 0))))') {
		assert false
	}
	assert sink.observed_outer
	assert port.output_pointer().closed
	assert eqv(vm.current_output_port() or { panic(err) }, base)
	assert isnil(vm.ports.bindings)
}
