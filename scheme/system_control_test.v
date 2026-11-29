module scheme

import os
import time

fn system_control_text(mut vm VM, source string) string {
	return write(vm.eval(source) or { panic('${source}: ${err}') }) or { panic(err) }
}

fn expect_exit(mut vm VM, source string, status i64, emergency bool) {
	if _ := vm.eval(source) {
		assert false, source
	} else {
		assert is_control_transfer(err), '${source}: ${err}'
		assert err is ExitRequest, '${source}: ${err}'
		if err is ExitRequest {
			assert err.status == status
			assert err.emergency == emergency
		}
	}
	assert vm.active.len == 0
	assert vm.eval('42') or { panic(err) }.as_integer() or { panic(err) } == 42
}

fn test_process_requests_are_typed_and_never_return_to_the_scheme_continuation() {
	mut vm := new()
	for name in ['exit', 'emergency-exit'] {
		for item in ['', '#t', '#f', '0', '42', '-1', '-9223372036854775808', '9223372036854775807'] {
			status := match item {
				'#f' { i64(1) }
				'42' { i64(42) }
				'-1' { i64(-1) }
				'-9223372036854775808' { exact_min }
				'9223372036854775807' { exact_max }
				else { i64(0) }
			}
			vm.eval('(define reached #f)') or { panic(err) }
			expect_exit(mut vm, '(${name} ${item}) (set! reached #t)', status, name == 'emergency-exit')
			assert system_control_text(mut vm, 'reached') == '#f'
		}
		for value in ['1 2', '1.0', '1/2', '"bad"', "'bad", '(values)'] {
			if _ := vm.eval('(${name} ${value})') {
				assert false
			} else {
				assert err is EvalError
				assert !is_control_transfer(err)
			}
		}
	}
}

fn test_normal_exit_unwinds_inner_to_outer_and_emergency_exit_skips_winders() {
	for emergency in [false, true] {
		mut vm := new()
		vm.eval('(define log (list)) (define (note x) (set! log (cons x log)))') or { panic(err) }
		name := if emergency { 'emergency-exit' } else { 'exit' }
		expect_exit(mut vm, '(dynamic-wind (lambda () (note 1))
			(lambda () (dynamic-wind (lambda () (note 2))
			  (lambda () (${name} 7) (note 9)) (lambda () (note 3))))
			(lambda () (note 4))) (note 8)', 7, emergency)
		assert system_control_text(mut vm, '(reverse log)') == if emergency {
			'(1 2)'
		} else {
			'(1 2 3 4)'
		}
	}
}

fn test_exit_handler_observes_restored_parameters_and_runs_once_after_all_winders() {
	mut vm := new_with_options(Options{
		exit_handler: fn (mut vm VM, request ExitRequest) ! {
			assert request.status == 7 && !request.emergency
			assert system_control_text(mut vm, '(list (p) (reverse log))') == '(1 (2 3))'
			vm.eval('(set! hooks (+ hooks 1))')!
		}
	}) or { panic(err) }
	vm.eval('(define p (make-parameter 1)) (define log (list)) (define hooks 0)') or { panic(err) }
	expect_exit(mut vm, '(parameterize ((p 2))
		(dynamic-wind (lambda () (set! log (cons (p) log)))
		(lambda () (exit 7)) (lambda () (p 3) (set! log (cons (p) log)))))', 7, false)
	assert system_control_text(mut vm, '(list (p) hooks)') == '(1 1)'
}

fn test_after_can_cancel_exit_by_escaping_to_another_continuation() {
	mut vm := new_with_options(Options{
		exit_handler: fn (mut _vm VM, _request ExitRequest) ! {
			return failure('handler must not be reached')
		}
	}) or { panic(err) }
	assert system_control_text(mut vm, '(call/cc (lambda (escape)
		(dynamic-wind (lambda () 0) (lambda () (exit 7)) (lambda () (escape 42)))))') == '42'
}

fn test_exit_winding_can_be_captured_and_resumed_repeatedly_after_gc() {
	mut vm := new()
	vm.eval('(define saved #f) (define count 0)') or { panic(err) }
	expect_exit(mut vm, '(dynamic-wind (lambda () 0) (lambda () (exit 23))
		(lambda () (call/cc (lambda (k) (set! saved k) 0)) (set! count (+ count 1))))', 23, false)
	for count in [2, 3, 4] {
		gc_collect()
		expect_exit(mut vm, '(saved 0)', 23, false)
		assert vm.eval('count') or { panic(err) }.as_integer() or { panic(err) } == count
	}
}

fn test_exit_crosses_native_reentry_and_runs_each_dynamic_extent_once() {
	for emergency in [false, true] {
		mut vm := new_with_options(Options{
			exit_handler: fn (mut vm VM, _request ExitRequest) ! {
				vm.eval('(set! hooks (+ hooks 1))')!
			}
		}) or { panic(err) }
		vm.eval('(define log (list)) (define hooks 0) (define (note x) (set! log (cons x log)))') or { panic(err) }
		vm.register('host-middle', fn (mut vm VM, args []Value) !Value {
			return vm.call(vm.lookup('host-inner')!, args)
		}) or { panic(err) }
		vm.register('host-inner', fn (mut vm VM, args []Value) !Value {
			name := if args[0].is_true() { 'emergency-exit' } else { 'exit' }
			return vm.eval('(dynamic-wind (lambda () (note 2)) (lambda () (${name} 19)) (lambda () (note 3)))')
		}) or { panic(err) }
		expect_exit(mut vm, '(dynamic-wind (lambda () (note 1)) (lambda () (host-middle ${if emergency {
			'#t'
		} else {
			'#f'
		}})) (lambda () (note 4)))', 19, emergency)
		assert system_control_text(mut vm, '(list hooks (reverse log))') == if emergency {
			'(1 (1 2))'
		} else {
			'(1 (1 2 3 4))'
		}
	}
}

fn test_exit_handler_errors_keep_original_call_location_and_vm_remains_usable() {
	mut vm := new_with_options(Options{
		exit_handler: fn (mut _vm VM, _request ExitRequest) ! {
			return failure('host refused exit')
		}
	}) or { panic(err) }
	if _ := vm.eval('\n\n(exit 7)') {
		assert false
	} else {
		assert err is EvalError
		if err is EvalError {
			assert err.line == 3
			assert err.message == 'host refused exit'
		}
	}
	assert vm.active.len == 0
	assert system_control_text(mut vm, '(+ 20 22)') == '42'
}

fn test_exit_winding_preserves_instruction_budget_and_can_be_superseded_by_another_exit() {
	mut vm := new_with_options(Options{ max_steps: 200 }) or { panic(err) }
	if _ := vm.eval('(dynamic-wind (lambda () 0) (lambda () (exit))
		(lambda () (let loop () (loop))))') {
		assert false
	} else {
		assert err is EvalError
		assert err.msg().contains('step limit')
	}
	assert vm.active.len == 0
	assert system_control_text(mut vm, '42') == '42'
	expect_exit(mut vm, '(dynamic-wind (lambda () 0) (lambda () (exit 1)) (lambda () (exit 2)))', 2, false)
	expect_exit(mut vm, '(dynamic-wind (lambda () 0) (lambda () (exit 1)) (lambda () (emergency-exit 3)))', 3, true)
}

fn test_exit_hooks_can_redirect_control_and_inner_requests_supersede_pending_requests() {
	mut vm := new_with_options(Options{
		exit_handler: fn (mut vm VM, _request ExitRequest) ! {
			vm.eval('(escape 42)')!
		}
	}) or { panic(err) }
	assert system_control_text(mut vm, '(define escape #f)
		(call/cc (lambda (k) (set! escape k) (exit 7) 0))') == '42'
	assert vm.active.len == 0
	mut nested := new_with_options(Options{
		exit_handler: fn (mut vm VM, request ExitRequest) ! {
			vm.eval('(set! hooks (+ hooks 1))')!
			if request.status == 1 { vm.eval('(exit 2)')! }
		}
	}) or { panic(err) }
	nested.eval('(define hooks 0)') or { panic(err) }
	expect_exit(mut nested, '(exit 1)', 2, false)
	assert system_control_text(mut nested, 'hooks') == '2'
}

fn test_exit_cleans_owned_file_extents_and_restores_host_ports() {
	dir := os.join_path(os.temp_dir(), 'vile-system-exit-${os.getpid()}-${time.sys_mono_now()}')
	os.mkdir_all(dir) or { panic(err) }
	defer { os.rmdir_all(dir) or {} }
	for emergency in [false, true] {
		mut vm := new()
		base := vm.open_output_string() or { panic(err) }
		vm.set_output_port(base) or { panic(err) }
		path := os.join_path(dir, if emergency { 'emergency' } else { 'normal' })
		vm.define('path', string_value(path)) or { panic(err) }
		name := if emergency { 'emergency-exit' } else { 'exit' }
		expect_exit(mut vm, '(define held #f)
			(with-output-to-file path (lambda () (set! held (current-output-port))
			  (display "buffered") (${name} 3)))', 3, emergency)
		// Returning to a host always releases its private descriptor extents,
		// even when an emergency request skips user Scheme winders.
		assert os.read_file(path) or { panic(err) } == 'buffered'
		assert vm.lookup('held') or { panic(err) }.output_pointer().closed
		assert eqv(vm.current_output_port() or { panic(err) }, base)
		assert isnil(vm.ports.bindings)
	}
}

fn test_exit_suspends_library_initialization_and_saved_initializers_can_resume() {
	mut vm := new()
	vm.eval('(define-library (hooks) (export saved save!) (import (scheme base))
		(begin (define saved #f) (define (save! k) (set! saved k))))
		(define-library (requesting) (export answer)
		(import (scheme base) (scheme process-context) (hooks))
		(begin (if (call/cc (lambda (k) (save! k) #t)) (exit 4) 0) (define answer 42)))
		(import (hooks))') or { panic(err) }
	expect_exit(mut vm, '(import (requesting))', 4, false)
	mut suspended := 0
	for _, instance in vm.libraries.entries {
		assert instance.active == 0
		if instance.status == .suspended { suspended++ }
	}
	assert suspended == 1
	if _ := vm.eval('(import (requesting))') {
		assert false
	} else {
		assert err.msg().contains('suspended')
	}
	gc_collect()
	vm.call(vm.lookup('saved') or { panic(err) }, [boolean(false)]) or { panic(err) }
	assert system_control_text(mut vm, '(import (requesting)) answer') == '42'
	assert vm.active.len == 0
}
