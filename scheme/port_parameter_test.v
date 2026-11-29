module scheme

import os
import time

fn port_parameter_eval(mut vm VM, source string) Value {
	return vm.eval(source) or { panic('${source}: ${err}') }
}

fn test_current_ports_are_parameters_in_both_frontends_and_restore_after_errors() {
	mut vm := new()
	assert isnil(vm.ports)
	base := vm.open_output_string() or { panic(err) }
	vm.set_output_port(base) or { panic(err) }
	port_parameter_eval(mut vm, '(define out (open-output-string))
	 (define error-out (open-output-string))
	 (parameterize ((current-output-port out) (current-error-port error-out)
	               (current-input-port (open-input-string "20 22")))
	  (display (+ (read) (read))) (display "error" (current-error-port)))')
	assert port_parameter_eval(mut vm, '(get-output-string out)').text() == '42'
	assert port_parameter_eval(mut vm, '(get-output-string error-out)').text() == 'error'
	assert eqv(vm.current_output_port() or { panic(err) }, base)
	assert vm.get_output_string(base) or { panic(err) }.text() == ''
	if _ := vm.eval('(parameterize ((current-output-port out)) (display "a") (/ 1 0))') {
		assert false
	} else {
		assert err.msg().contains('division by zero')
	}
	assert eqv(vm.current_output_port() or { panic(err) }, base)
	assert port_parameter_eval(mut vm, '(get-output-string out)').text() == '42a'
	assert vm.eval_alt('parameterize((current-output-port(out),),{write-string("λ")\nget-output-string(current-output-port())})') or { panic(err) }.text() == '42aλ'
	assert eqv(vm.current_output_port() or { panic(err) }, base)
	port_parameter_eval(mut vm, '(define get-output current-output-port) (define current-output-port 1)
	 (parameterize ((get-output out)) (display "b"))')
	assert port_parameter_eval(mut vm, '(get-output-string out)').text() == '42aλb'
}

fn test_port_parameter_converters_check_direction_ownership_and_arity_before_body() {
	mut vm := new()
	port_parameter_eval(mut vm, '(define out (open-output-string)) (define in (open-input-string ""))
	 (define ran #f)')
	mut other := new()
	vm.define('foreign', other.open_output_string() or { panic(err) }) or { panic(err) }
	for source in ['(current-output-port 1)', '(current-input-port out)', '(current-error-port in)',
		'(current-output-port foreign)', '(current-error-port foreign)', '(current-output-port out out)',
		'(current-error-port 1 2)', '(parameterize ((current-output-port 1)) (set! ran #t))',
		'(parameterize ((current-input-port out)) (set! ran #t))',
		'(parameterize ((current-output-port foreign)) (set! ran #t))'] {
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err.msg() != ''
		}
		assert !port_parameter_eval(mut vm, 'ran').is_true()
	}
	// Selection accepts a correctly directed port even after it was closed.
	port_parameter_eval(mut vm, '(close-port out) (current-output-port out)')
	assert eqv(vm.current_output_port() or { panic(err) }, vm.lookup('out') or { panic(err) })
	if _ := vm.eval('(display "x")') {
		assert false
	} else {
		assert err.msg().contains('closed')
	}
}

fn test_host_getters_and_setters_share_dynamic_port_locations() {
	mut vm := new()
	base := vm.open_output_string() or { panic(err) }
	vm.set_output_port(base) or { panic(err) }
	port_parameter_eval(mut vm, '(define a (open-output-string)) (define b (open-output-string))
	 (define input (open-input-string "42")) (define errors (open-output-string))')
	vm.register('host-ports', fn (mut vm VM, _args []Value) !Value {
		if !eqv(vm.current_output_port()!, vm.lookup('a')!) { return failure('wrong host output') }
		if !eqv(vm.current_input_port()!, vm.lookup('input')!) {
			return failure('wrong host input')
		}
		if !eqv(vm.current_error_port()!, vm.lookup('errors')!) {
			return failure('wrong host errors')
		}
		vm.set_output_port(vm.lookup('b')!)!
		vm.set_error_port(vm.lookup('b')!)!
		vm.set_input_port(vm.open_input_string('7')!)!
		return vm.eval('(display (read)) (display "e" (current-error-port))')
	}) or { panic(err) }
	port_parameter_eval(mut vm, '(parameterize ((current-output-port a) (current-input-port input)
	 (current-error-port errors)) (host-ports) (display "s"))')
	assert port_parameter_eval(mut vm, '(get-output-string a)').text() == ''
	assert port_parameter_eval(mut vm, '(get-output-string b)').text() == '7es'
	assert eqv(vm.current_output_port() or { panic(err) }, base)
	assert vm.get_output_string(base) or { panic(err) }.text() == ''
}

fn test_saved_continuations_share_mutated_current_port_locations() {
	mut vm := new()
	base := vm.open_output_string() or { panic(err) }
	vm.set_output_port(base) or { panic(err) }
	port_parameter_eval(mut vm, '(define a (open-output-string)) (define b (open-output-string))
	 (define saved #f)
	 (parameterize ((current-output-port a))
	  (call/cc (lambda (k) (set! saved k) 0))
	  (display "x") (current-output-port b) (display "y"))')
	assert port_parameter_eval(mut vm, '(get-output-string a)').text() == 'x'
	assert port_parameter_eval(mut vm, '(get-output-string b)').text() == 'y'
	for _ in 0 .. 3 {
		gc_collect()
		vm.call(vm.lookup('saved') or { panic(err) }, [integer(0)]) or { panic(err) }
		assert eqv(vm.current_output_port() or { panic(err) }, base)
	}
	assert port_parameter_eval(mut vm, '(get-output-string a)').text() == 'x'
	assert port_parameter_eval(mut vm, '(get-output-string b)').text() == 'yxyxyxy'
}

fn test_file_redirection_nests_with_parameterize_and_mutation_restores_outer_locations() {
	root := os.join_path(os.temp_dir(), 'vile-port-parameters-${os.getpid()}-${time.sys_mono_now()}')
	os.mkdir_all(root) or { panic(err) }
	defer { os.rmdir_all(root) or {} }
	path := os.join_path(root, 'output')
	input_path := os.join_path(root, 'input')
	os.write_file(input_path, '41') or { panic(err) }
	mut vm := new()
	base := vm.open_output_string() or { panic(err) }
	vm.set_output_port(base) or { panic(err) }
	vm.define('path', string_value(path)) or { panic(err) }
	vm.define('input-path', string_value(input_path)) or { panic(err) }
	port_parameter_eval(mut vm, '(define a (open-output-string)) (define b (open-output-string))
	 (parameterize ((current-output-port a))
	  (display "a")
	  (with-output-to-file path (lambda ()
	   (display "f")
	   (parameterize ((current-output-port b)) (display "b"))
	   (with-input-from-file input-path (lambda () (display (+ (read) 1))))
	   (current-output-port b) (display "c")))
	  (display "d"))')
	assert os.read_file(path) or { panic(err) } == 'f42'
	assert port_parameter_eval(mut vm, '(get-output-string a)').text() == 'ad'
	assert port_parameter_eval(mut vm, '(get-output-string b)').text() == 'bc'
	assert eqv(vm.current_output_port() or { panic(err) }, base)
	// File reentry restores the captured mutated location rather than blindly
	// overriding it with the file port selected on the original first entry.
	port_parameter_eval(mut vm, '(define saved #f)
	 (with-output-to-file path (lambda ()
	  (current-output-port b)
	  (call/cc (lambda (k) (set! saved k) 0)) (display "x")))')
	for _ in 0 .. 3 {
		vm.call(vm.lookup('saved') or { panic(err) }, [integer(0)]) or { panic(err) }
		assert eqv(vm.current_output_port() or { panic(err) }, base)
		assert isnil(vm.ports.bindings)
	}
	assert port_parameter_eval(mut vm, '(get-output-string b)').text() == 'bcxxxx'
}

fn test_current_port_parameter_winders_observe_destination_host_base() {
	mut vm := new()
	base := vm.open_output_string() or { panic(err) }
	vm.set_output_port(base) or { panic(err) }
	port_parameter_eval(mut vm, '(define a (open-output-string)) (define b (open-output-string))
	 (define saved #f)')
	vm.register('capture-child', fn (mut vm VM, _args []Value) !Value {
		return vm.eval('(dynamic-wind (lambda () (display "<"))
		 (lambda () (call/cc (lambda (k) (set! saved k) 0)) (display "x"))
		 (lambda () (display ">")))')
	}) or { panic(err) }
	port_parameter_eval(mut vm, '(parameterize ((current-output-port a)) (capture-child))
	 (parameterize ((current-output-port b)) (saved 0))')
	assert port_parameter_eval(mut vm, '(get-output-string a)').text() == '<x><x>'
	assert port_parameter_eval(mut vm, '(get-output-string b)').text() == ''
	assert eqv(vm.current_output_port() or { panic(err) }, base)
}
