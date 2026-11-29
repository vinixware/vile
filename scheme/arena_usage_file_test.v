module scheme

import arena
import os
import time

fn file_usage_overrun(mut vm VM, _args []Value) !Value {
	vm.define('retained-usage-buffer', owned_bytevector([]u8{len: 2 * 1024 * 1024}))!
	vm.define('native-finished', integer(1))!
	return unspecified()
}

fn test_usage_abort_closes_managed_files_restores_bindings_and_skips_user_winders() {
	path := os.join_path(os.temp_dir(), 'vile-usage-output-${os.getpid()}-${time.sys_mono_now()}')
	defer { os.rm(path) or {} }
	for mode in 0 .. 3 {
		work := fn [mode] (mut vm VM) !Value {
			return vm.eval(match mode {
				0 {
					'(dynamic-wind (lambda () (set! wind-log (cons \'before wind-log)))
				 (lambda () (call-with-output-file path (lambda (p) (set! held p) (display "buffered" p) (usage-overrun))))
				 (lambda () (set! wind-log (cons \'after wind-log))))'
				}
				1 {
					'(dynamic-wind (lambda () 0)
				 (lambda () (call-with-output-file path (lambda (p) (set! held p) (display "buffered" p) (exit 7))))
				 (lambda () (usage-overrun) (set! after-native #t)))'
				}
				else {
					'(with-output-to-file path (lambda () (set! held (current-output-port)) (display "buffered") (usage-overrun)))'
				}
			})
		}
		mut region := arena.new()
		region.push()
		mut vm := new_with_options(Options{
			exit_handler: fn (mut vm VM, _request ExitRequest) ! {
				vm.define('exit-handler-ran', integer(1))!
			}
		}) or { panic(err) }
		vm.define('path', string_value(path)) or { panic(err) }
		vm.eval("(define held #f) (define wind-log '()) (define after-native #f)") or { panic(err) }
		vm.register('usage-overrun', file_usage_overrun) or { panic(err) }
		base := vm.open_output_string() or { panic(err) }
		vm.set_output_port(base) or { panic(err) }
		mut descriptors := 0
		$if linux {
			descriptors = os.ls('/proc/self/fd') or { panic(err) }.len
		}
		limit := i64(region.used()) + 1024 * 1024
		if _ := vm.with_arena_usage_limit(&region, limit, work) {
			assert false
		} else {
			assert err is ArenaUsageLimitRequest && is_control_transfer(err), err.msg()
			if err is ArenaUsageLimitRequest {
				assert err.limit == limit && err.used > limit
			}
		}
		assert vm.lookup('native-finished') or { panic(err) }.whole() == 1
		held := vm.lookup('held') or { panic(err) }
		assert held.output_pointer().closed && !held.output_pointer().file.is_opened
		assert os.read_file(path) or { panic(err) } == 'buffered'
		assert eqv(vm.current_output_port() or { panic(err) }, base)
		assert isnil(vm.ports.bindings) && isnil(vm.system.evaluation) && vm.active.len == 0
		assert !vm.lookup('after-native') or { panic(err) }.is_true()
		if mode == 0 {
			assert write(vm.eval('wind-log') or { panic(err) }) or { panic(err) } == '(before)'
		}
		if _ := vm.lookup('exit-handler-ran') {
			assert false
		} else {
			assert err is EvalError
		}
		$if linux {
			assert os.ls('/proc/self/fd') or { panic(err) }.len == descriptors
		}
		region.pop()
		region.free()
	}
}

fn test_usage_request_keeps_precedence_when_managed_file_flush_fails() {
	$if linux {
		if !os.exists('/dev/full') { return }
		mut region := arena.new()
		defer { region.free() }
		region.push()
		defer { region.pop() }
		mut vm := new()
		vm.eval('(define held #f)') or { panic(err) }
		vm.register('usage-overrun', file_usage_overrun) or { panic(err) }
		limit := i64(region.used()) + 1024 * 1024
		if _ := vm.with_arena_usage_limit(&region, limit, fn (mut vm VM) !Value {
			return vm.eval('(call-with-output-file "/dev/full" (lambda (p) (set! held p) (display "buffered" p) (usage-overrun)))')
		}) {
			assert false
		} else {
			assert err is ArenaUsageLimitRequest, err.msg()
		}
		port := vm.lookup('held') or { panic(err) }
		assert port.output_pointer().closed && !port.output_pointer().file.is_opened
		assert isnil(vm.system.evaluation) && vm.active.len == 0 && isnil(vm.ports.bindings)
	}
}

fn test_large_file_read_overshoot_stops_before_any_top_level_definition() {
	for alt in [false, true] {
		source := (if alt { 'file-effect=1\n' } else { '(define file-effect 1)\n' }) + ' '.repeat(256 * 1024)
		path := os.join_path(os.temp_dir(), 'vile-usage-read-${os.getpid()}-${time.sys_mono_now()}' + if alt {
			'.vile'
		} else {
			'.scm'
		})
		os.write_file(path, source) or { panic(err) }
		work := fn [path] (mut vm VM) !Value {
			return vm.eval_file(path)
		}
		mut region := arena.new()
		region.push()
		mut vm := new()
		vm.define('file-effect', integer(0)) or { panic(err) }
		if _ := vm.with_arena_usage_limit(&region, i64(region.used()) + 32768, work) {
			assert false
		} else {
			assert err is ArenaUsageLimitRequest
		}
		assert vm.lookup('file-effect') or { panic(err) }.whole() == 0
		assert isnil(vm.system.evaluation) && vm.active.len == 0
		region.pop()
		region.free()
		os.rm(path) or { panic(err) }
	}
}
