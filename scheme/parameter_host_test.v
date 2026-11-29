module scheme

import os
import time

fn test_parameter_context_is_inherited_by_every_host_entry_api() {
	directory := os.join_path(os.temp_dir(), 'vile-parameters-${os.getpid()}-${time.sys_mono_now()}')
	os.mkdir_all(directory) or { panic(err) }
	defer { os.rmdir_all(directory) or {} }
	scheme_file := os.join_path(directory, 'value.scm')
	vile_file := os.join_path(directory, 'value.vile')
	os.write_file(scheme_file, '(p)') or { panic(err) }
	os.write_file(vile_file, 'p()') or { panic(err) }
	mut vm := new()
	vm.eval('(define p (make-parameter 1))') or { panic(err) }
	vm.register('host-entry', fn (mut vm VM, args []Value) !Value {
		mode := args[0].as_integer()!
		match mode {
			0 { return vm.eval('(p)') }
			1 { return vm.eval_alt('p()') }
			2 { return vm.call(vm.lookup('p')!, []) }
			3 {
				environment := vm.call(vm.lookup('interaction-environment')!, [])!
				return vm.eval_value(list([symbol('p')!]), environment)
			}
			4 { return vm.eval_file(args[1].as_string()!) }
			5 { return vm.eval_file_as(args[1].as_string()!, .auto) }
			else { return failure('unknown test host entry') }
		}
	}) or { panic(err) }
	for mode in 0 .. 4 {
		assert vm.eval('(parameterize ((p 42)) (host-entry ${mode}))') or { panic(err) }.as_integer() or { panic(err) } == 42
		assert vm.eval('(p)') or { panic(err) }.as_integer() or { panic(err) } == 1
	}
	for mode in [4, 5] {
		for path in [scheme_file, vile_file] {
			assert vm.eval('(parameterize ((p 42)) (host-entry ${mode} "${path}"))') or { panic(err) }.as_integer() or { panic(err) } == 42
		}
	}
	assert vm.active.len == 0
}

fn test_native_parameter_setters_mutate_inherited_locations_and_errors_discard_only_child_bindings() {
	mut vm := new()
	vm.eval('(define p (make-parameter 1 (lambda (x) (+ x 10))))') or { panic(err) }
	vm.register('set-from-host', fn (mut vm VM, args []Value) !Value {
		return vm.call(vm.lookup('p')!, args)
	}) or { panic(err) }
	vm.register('catch-child-error', fn (mut vm VM, _args []Value) !Value {
		if _ := vm.eval('(parameterize ((p 99)) (/ 1 0))') {
			return failure('expected nested error')
		} else {
			if is_control_transfer(err) { return err }
			assert err is EvalError
		}
		return vm.eval('(p)')
	}) or { panic(err) }
	assert write(vm.eval('(parameterize ((p 2))
		(set-from-host 3) (list (p) (catch-child-error) (p)))') or { panic(err) }) or { panic(err) } == '(13 13 13)'
	assert vm.eval('(p)') or { panic(err) }.as_integer() or { panic(err) } == 11
}

fn test_native_nonlocal_transfers_restore_child_and_parent_parameter_contexts() {
	mut vm := new()
	vm.eval('(define p (make-parameter 1)) (define escape #f) (define saved #f)') or { panic(err) }
	vm.register('jump-from-host', fn (mut vm VM, _args []Value) !Value {
		return vm.eval('(parameterize ((p 33))
		  (call/cc (lambda (k) (set! saved k) (escape 7))) (p))')
	}) or { panic(err) }
	assert vm.eval('(call/cc (lambda (exit) (set! escape exit)
		(parameterize ((p 11)) (jump-from-host))))') or { panic(err) }.as_integer() or { panic(err) } == 7
	assert vm.eval('(p)') or { panic(err) }.as_integer() or { panic(err) } == 1
	gc_collect()
	assert vm.eval('(saved 0)') or { panic(err) }.as_integer() or { panic(err) } == 33
	assert vm.eval('(p)') or { panic(err) }.as_integer() or { panic(err) } == 1
	assert vm.active.len == 0
}

fn test_wind_callbacks_switch_to_the_destination_host_parameter_base_before_entry() {
	mut vm := new()
	vm.eval('(define p (make-parameter 1)) (define saved #f) (define log (list))
		(define (note) (set! log (cons (p) log)))') or { panic(err) }
	vm.register('capture-child', fn (mut vm VM, _args []Value) !Value {
		return vm.eval('(dynamic-wind note
		  (lambda () (call/cc (lambda (k) (set! saved k) 0)) (p)) note)')
	}) or { panic(err) }
	assert vm.eval('(parameterize ((p 10)) (capture-child))') or { panic(err) }.as_integer() or { panic(err) } == 10
	assert write(vm.eval('(reverse log)') or { panic(err) }) or { panic(err) } == '(10 10)'
	gc_collect()
	assert vm.eval('(parameterize ((p 20)) (saved 0))') or { panic(err) }.as_integer() or { panic(err) } == 10
	assert write(vm.eval('(reverse log)') or { panic(err) }) or { panic(err) } == '(10 10 10 10)'
	assert vm.eval('(p)') or { panic(err) }.as_integer() or { panic(err) } == 1
}

fn test_parameter_objects_and_converters_preserve_vm_ownership() {
	mut left := new()
	mut right := new()
	left.eval('(define p (make-parameter 1))') or { panic(err) }
	foreign := left.lookup('p') or { panic(err) }
	right.define('foreign', foreign) or { panic(err) }
	for source in ['(foreign)', '(foreign 42)', '(parameterize ((foreign 42)) 1)',
		'(make-parameter 42 foreign)'] {
		if _ := right.eval(source) {
			assert false, source
		} else {
			assert err.msg().contains('another VM'), '${source}: ${err}'
		}
	}
	assert left.eval('(p)') or { panic(err) }.as_integer() or { panic(err) } == 1
	assert left.call(foreign, []) or { panic(err) }.as_integer() or { panic(err) } == 1
}
