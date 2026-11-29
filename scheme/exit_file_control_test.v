module scheme

import os
import time

fn exit_file_directory() string {
	path := os.join_path(os.temp_dir(), 'vile-exit-file-${os.getpid()}-${time.sys_mono_now()}')
	os.mkdir_all(path) or { panic(err) }
	return path
}

fn exit_file_eval(mut vm VM, source string) Value {
	return vm.eval(source) or { panic('${source}: ${err}') }
}

fn exit_file_request(mut vm VM, source string, status i64, emergency bool) {
	if _ := vm.eval(source) {
		assert false, source
	} else {
		assert err is ExitRequest, '${source}: ${err}'
		if err is ExitRequest {
			assert err.status == status && err.emergency == emergency
		}
	}
	assert vm.active.len == 0
	assert isnil(vm.ports.bindings)
}

fn test_exit_closes_call_with_file_and_port_before_the_normal_hook() {
	dir := exit_file_directory()
	defer { os.rmdir_all(dir) or {} }
	for name in ['call-with-output-file', 'call-with-input-file', 'call-with-port'] {
		mut vm := new_with_options(Options{
			exit_handler: fn (mut vm VM, _request ExitRequest) ! {
				assert !vm.eval('(if (input-port? held) (input-port-open? held) (output-port-open? held))')!.is_true()
			}
		}) or { panic(err) }
		path := os.join_path(dir, name)
		os.write_file(path, 'input') or { panic(err) }
		vm.define('path', string_value(path)) or { panic(err) }
		arg := if name == 'call-with-port' { '(open-output-file path)' } else { 'path' }
		exit_file_request(mut vm, '(define held #f) (${name} ${arg} (lambda (p)
			(set! held p) (if (output-port? p) (display "buffered" p) 0) (exit 7)))', 7, false)
		if name != 'call-with-input-file' {
			assert os.read_file(path) or { panic(err) } == 'buffered'
		}
	}
}

fn test_outer_after_can_supersede_exit_after_the_file_binding_was_removed() {
	dir := exit_file_directory()
	defer { os.rmdir_all(dir) or {} }
	for emergency in [false, true] {
		mut vm := new()
		path := os.join_path(dir, emergency.str())
		vm.define('path', string_value(path)) or { panic(err) }
		name := if emergency { 'emergency-exit' } else { 'exit' }
		exit_file_request(mut vm, '(define held #f) (define after-open #f)
			(dynamic-wind (lambda () 0)
			 (lambda () (call-with-output-file path (lambda (p)
			  (set! held p) (display "buffered" p) (exit 1))))
			 (lambda () (set! after-open (output-port-open? held)) (${name} 2)))', 2, emergency)
		assert exit_file_eval(mut vm, 'after-open').is_true()
		assert !exit_file_eval(mut vm, '(output-port-open? held)').is_true()
		assert os.read_file(path) or { panic(err) } == 'buffered'
	}
}

fn test_after_cancellation_keeps_call_with_file_open_and_callback_continuation_usable() {
	dir := exit_file_directory()
	defer { os.rmdir_all(dir) or {} }
	mut vm := new_with_options(Options{
		exit_handler: fn (mut _vm VM, _request ExitRequest) ! {
			return failure('cancelled exit reached hook')
		}
	}) or { panic(err) }
	path := os.join_path(dir, 'cancelled')
	vm.define('path', string_value(path)) or { panic(err) }
	assert exit_file_eval(mut vm, '(define held #f) (define saved #f) (define cancel-once #t)
		(call/cc (lambda (cancel)
		 (dynamic-wind (lambda () 0)
		  (lambda () (call-with-output-file path (lambda (p)
		   (set! held p) (display "a" p)
		   (if (call/cc (lambda (k) (set! saved k) #t)) (exit 7)
		    (begin (display "b" p) 42)))))
		  (lambda () (if cancel-once (begin (set! cancel-once #f) (cancel 42)) 0)))))').as_integer() or { panic(err) } == 42
	assert exit_file_eval(mut vm, '(output-port-open? held)').is_true()
	assert isnil(vm.ports.bindings)
	gc_collect()
	assert exit_file_eval(mut vm, '(saved #f)').as_integer() or { panic(err) } == 42
	assert !exit_file_eval(mut vm, '(output-port-open? held)').is_true()
	assert os.read_file(path) or { panic(err) } == 'ab'
}

fn test_saved_outer_after_continuation_replays_exit_cleanup_after_gc() {
	dir := exit_file_directory()
	defer { os.rmdir_all(dir) or {} }
	mut vm := new()
	path := os.join_path(dir, 'replayed')
	vm.define('path', string_value(path)) or { panic(err) }
	exit_file_request(mut vm, '(define held #f) (define after-k #f) (define hooks 0)
		(dynamic-wind (lambda () 0)
		 (lambda () (call-with-output-file path (lambda (p)
		  (set! held p) (display "buffered" p) (exit 23))))
		 (lambda () (call/cc (lambda (k) (set! after-k k) 0)) (set! hooks (+ hooks 1))))', 23, false)
	for count in [2, 3, 4] {
		gc_collect()
		exit_file_request(mut vm, '(after-k 0)', 23, false)
		assert exit_file_eval(mut vm, 'hooks').as_integer() or { panic(err) } == count
		assert !exit_file_eval(mut vm, '(output-port-open? held)').is_true()
	}
	assert os.read_file(path) or { panic(err) } == 'buffered'
}

fn test_native_reentry_propagates_exit_files_and_after_cancellation() {
	dir := exit_file_directory()
	defer { os.rmdir_all(dir) or {} }
	for cancel in [false, true] {
		mut vm := new()
		vm.define('outer-path', string_value(os.join_path(dir, 'outer-${cancel}'))) or { panic(err) }
		vm.define('inner-path', string_value(os.join_path(dir, 'inner-${cancel}'))) or { panic(err) }
		vm.register('nested-file-exit', fn (mut vm VM, _args []Value) !Value {
			return vm.eval('(call-with-output-file inner-path (lambda (p)
			 (set! inner p) (display "i" p) (exit 17)))')
		}) or { panic(err) }
		source := '(define outer #f) (define inner #f)
		 (call/cc (lambda (cancel)
		  (dynamic-wind (lambda () 0)
		   (lambda () (call-with-output-file outer-path (lambda (p)
		    (set! outer p) (display "o" p) (nested-file-exit))))
		   (lambda () ${if cancel { '(cancel 42)' } else { '0' }}))))'
		if cancel {
			assert exit_file_eval(mut vm, source).as_integer() or { panic(err) } == 42
			assert exit_file_eval(mut vm, '(and (output-port-open? outer) (output-port-open? inner))').is_true()
			exit_file_eval(mut vm, '(display "k" outer) (display "k" inner) (close-output-port outer) (close-output-port inner)')
		} else {
			exit_file_request(mut vm, source, 17, false)
			assert !exit_file_eval(mut vm, '(or (output-port-open? outer) (output-port-open? inner))').is_true()
		}
		assert isnil(vm.ports.bindings)
		assert os.read_file(os.join_path(dir, 'inner-${cancel}')) or { panic(err) } == if cancel {
			'ik'
		} else {
			'i'
		}
		assert os.read_file(os.join_path(dir, 'outer-${cancel}')) or { panic(err) } == if cancel {
			'ok'
		} else {
			'o'
		}
	}
}

fn test_failure_in_outer_after_closes_file_already_unbound_by_pending_exit() {
	dir := exit_file_directory()
	defer { os.rmdir_all(dir) or {} }
	mut vm := new()
	path := os.join_path(dir, 'failed-after')
	vm.define('path', string_value(path)) or { panic(err) }
	if _ := vm.eval('(define held #f) (dynamic-wind (lambda () 0)
		(lambda () (call-with-output-file path (lambda (p) (set! held p) (display "buffered" p) (exit 7))))
		(lambda () (car 3)))') {
		assert false
	} else {
		assert err is EvalError
	}
	assert !exit_file_eval(mut vm, '(output-port-open? held)').is_true()
	assert os.read_file(path) or { panic(err) } == 'buffered'
}

fn test_caught_native_exit_winding_failure_preserves_the_parent_file_extent() {
	dir := exit_file_directory()
	defer { os.rmdir_all(dir) or {} }
	mut vm := new()
	vm.define('outer-path', string_value(os.join_path(dir, 'parent'))) or { panic(err) }
	vm.define('inner-path', string_value(os.join_path(dir, 'child'))) or { panic(err) }
	vm.register('caught-inner-failure', fn (mut vm VM, _args []Value) !Value {
		if _ := vm.eval('(dynamic-wind (lambda () 0)
		 (lambda () (call-with-output-file inner-path (lambda (p)
		  (set! inner p) (display "i" p) (exit 7))))
		 (lambda () (car 3)))') {
			assert false
		} else {
			assert err is EvalError
		}
		assert vm.eval('(output-port-open? outer)')!.is_true()
		assert !vm.eval('(output-port-open? inner)')!.is_true()
		return integer(42)
	}) or { panic(err) }
	assert exit_file_eval(mut vm, '(define outer #f) (define inner #f)
	 (call-with-output-file outer-path (lambda (p)
	  (set! outer p) (display "o" p) (caught-inner-failure) (display "k" p) 42))').as_integer() or { panic(err) } == 42
	assert os.read_file(os.join_path(dir, 'parent')) or { panic(err) } == 'ok'
	assert os.read_file(os.join_path(dir, 'child')) or { panic(err) } == 'i'
	assert isnil(vm.ports.bindings)
}
