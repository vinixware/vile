module scheme

import math
import os
import time

fn system_text(mut vm VM, source string) string {
	return write(vm.eval(source) or { panic('${source}: ${err}') }) or { panic(err) }
}

fn test_command_line_owns_host_data_and_returns_fresh_spines_with_immutable_strings() {
	mut command := ['program'.clone(), 'λ two words'.clone(), ''.clone()]
	mut vm := new_with_options(Options{ arguments: command }) or { panic(err) }
	for mut arg in command {
		unsafe { arg.free() }
	}
	unsafe { command.free() }
	gc_collect()
	assert system_text(mut vm, '(command-line)') == '("program" "λ two words" "")'
	vm.eval('(define first (command-line)) (set-car! first "changed") (set-cdr! first (list))') or { panic(err) }
	assert system_text(mut vm, '(command-line)') == '("program" "λ two words" "")'
	for source in ['(string-set! (car (command-line)) 0 #\\x)',
		'(string-fill! (cadr (command-line)) #\\x)'] {
		if _ := vm.eval(source) {
			assert false, source
		}
	}
	assert system_text(mut vm, '(command-line)') == '("program" "λ two words" "")'
	mut empty := new_with_options(Options{ arguments: []string{} }) or { panic(err) }
	assert system_text(mut empty, '(command-line)') == '()'
	mut defaults := new()
	assert isnil(defaults.system)
	assert defaults.eval('(length (command-line))') or { panic(err) }.as_integer() or { panic(err) } == os.args.len
	assert !isnil(defaults.system)
	assert defaults.system.arguments_ready
}

fn test_environment_overrides_are_owned_and_distinguish_empty_from_missing() {
	mut variables := {
		'key'.clone():   'λ value'.clone()
		'empty'.clone(): ''.clone()
	}
	mut vm := new_with_options(Options{ environment: variables }) or { panic(err) }
	for key, value in variables {
		unsafe {
			key.free()
			value.free()
		}
	}
	unsafe { variables.free() }
	gc_collect()
	assert system_text(mut vm, '(list (get-environment-variable "key") (get-environment-variable "empty") (get-environment-variable "absent"))') == '("λ value" "" #f)'
	assert system_text(mut vm, '(define env (get-environment-variables)) (list (length env) (cdr (assoc "key" env)) (cdr (assoc "empty" env)))') == '(2 "λ value" "")'
	for source in ['(set-car! env 0)', '(set-cdr! env (list))', '(set-car! (car env) 0)',
		'(set-cdr! (car env) 0)', '(string-set! (get-environment-variable "key") 0 #\\x)',
		'(string-set! (car (car env)) 0 #\\x)', '(string-set! (cdr (assoc "key" env)) 0 #\\x)'] {
		if _ := vm.eval(source) {
			assert false, source
		}
	}
	mut empty := new_with_options(Options{ environment: map[string]string{} }) or { panic(err) }
	assert system_text(mut empty, '(get-environment-variables)') == '()'
}

fn test_default_environment_queries_are_live_and_only_read_the_test_variable() {
	key := 'VILE_SYSTEM_TEST_${os.getpid()}_${time.sys_mono_now()}'
	defer { os.unsetenv(key) }
	mut vm := new()
	assert system_text(mut vm, '(get-environment-variable "${key}")') == '#f'
	os.setenv(key, '', true)
	assert system_text(mut vm, '(get-environment-variable "${key}")') == '""'
	os.setenv(key, 'first', true)
	vm.eval('(define saved (get-environment-variable "${key}"))') or { panic(err) }
	os.setenv(key, 'second λ', true)
	gc_collect()
	assert system_text(mut vm, '(list saved (get-environment-variable "${key}") (cdr (assoc "${key}" (get-environment-variables))))') == '("first" "second λ" "second λ")'
	os.unsetenv(key)
	assert system_text(mut vm, '(get-environment-variable "${key}")') == '#f'
}

fn test_system_strings_reject_invalid_utf8_and_nul_paths_before_os_calls() {
	bad := [u8(0xff)].bytestr()
	mut vm := new_with_options(Options{
		arguments:   [bad]
		environment: {
			'bad': bad
		}
	}) or { panic(err) }
	for source in ['(command-line)', '(get-environment-variable "bad")', '(get-environment-variables)'] {
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err.msg().contains('UTF-8')
		}
	}
	for name in ['get-environment-variable', 'file-exists?', 'delete-file'] {
		proc := vm.lookup(name) or { panic(err) }
		for text in [bad, 'prefix\x00suffix'] {
			if _ := vm.call(proc, [string_value(text)]) {
				assert false, name
			}
		}
	}
}

fn test_file_operations_use_process_paths_and_preserve_source_errors() {
	dir := os.join_path(os.temp_dir(), 'vile-system-${os.getpid()}-${time.sys_mono_now()}')
	os.mkdir_all(dir) or { panic(err) }
	defer { os.rmdir_all(dir) or {} }
	path := os.join_path(dir, 'λ file.txt')
	mut vm := new()
	vm.define('path', string_value(path)) or { panic(err) }
	assert system_text(mut vm, '(file-exists? path)') == '#f'
	os.write_file(path, 'test') or { panic(err) }
	assert system_text(mut vm, '(file-exists? path)') == '#t'
	assert vm.eval('(delete-file path)') or { panic(err) }.kind() == .unspecified
	assert !os.exists(path)
	if _ := vm.eval('\n(delete-file path)') {
		assert false
	} else {
		assert err is EvalError
		if err is EvalError {
			assert err.line == 2
		}
	}
	assert system_text(mut vm, '(file-exists? path)') == '#f'
}

fn test_time_uses_exact_monotonic_nanosecond_jiffies_and_configurable_tai_offset() {
	mut vm := new_with_options(Options{ tai_utc_offset: 123.0 }) or { panic(err) }
	assert system_text(mut vm, '(jiffies-per-second)') == '1000000000'
	before := utc_seconds() + 123.0
	seconds := vm.eval('(current-second)') or { panic(err) }
	assert seconds.kind() == .real
	value := seconds.as_real() or { panic(err) }
	assert value >= before && value <= utc_seconds() + 123.0
	mut previous := i64(-1)
	for _ in 0 .. 100 {
		jiffy := vm.call(vm.lookup('current-jiffy') or { panic(err) }, []) or { panic(err) }
		assert jiffy.kind() == .integer
		current := jiffy.as_integer() or { panic(err) }
		assert current >= previous
		previous = current
	}
	state := vm.system_state()
	assert u64(previous) <= time.sys_mono_now() - state.jiffy_origin
	mut defaults := new()
	default_second := defaults.eval('(current-second)') or { panic(err) }.as_real() or { panic(err) }
	assert math.abs(default_second - utc_seconds()) < 1000.0
	for offset in [math.nan(), math.inf(1), math.inf(-1)] {
		if _ := new_with_options(Options{ tai_utc_offset: offset }) {
			assert false
		}
	}
}

fn test_system_exports_and_both_frontends_share_the_same_runtime() {
	mut vm := new_with_options(Options{
		arguments:   ['test']
		environment: {
			'VILE_TEST': '42'
		}
	}) or { panic(err) }
	assert system_text(mut vm, '(import (scheme process-context) (scheme time) (scheme file))
		(list (command-line) (get-environment-variable "VILE_TEST") (jiffies-per-second) (procedure? exit) (procedure? delete-file))') == '(("test") "42" 1000000000 #t #t)'
	assert write(vm.eval_alt('[command-line(),get-environment-variable("VILE_TEST"),jiffies-per-second()]') or { panic(err) }) or { panic(err) } == '#(("test") "42" 1000000000)'
	for source in ['(command-line 1)', '(get-environment-variable)', '(get-environment-variable 1)',
		'(get-environment-variables 1)', '(file-exists? 1)', '(delete-file)', '(current-second 1)',
		'(current-jiffy 1)', '(jiffies-per-second 1)'] {
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err is EvalError
		}
		assert vm.active.len == 0
	}
}
