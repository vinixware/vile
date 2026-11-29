module main

import arena
import os
import scheme

fn require(ok bool, message string) {
	if !ok { panic(message) }
}

fn quota(err IError, used u64, limit u64) {
	require(scheme.is_control_transfer(err), 'quota request lost its type')
	if err is scheme.ResourceLimitRequest {
		require(err.kind == .open_files && err.used == used && err.limit == limit && err.requested == 1, 'wrong quota values')
	} else {
		panic(err)
	}
}

fn open_kind(mut vm scheme.VM, kind string, path string, options scheme.FilePortOptions) !scheme.Value {
	return match kind {
		'input' { vm.open_input_file(path)! }
		'output' { vm.open_output_file(path)! }
		'binary-input' { vm.open_file_input_port(path, options)! }
		'binary-output' { vm.open_file_output_port(path, options)! }
		'duplex' { vm.open_file_input_output_port(path, options)! }
		else { return error('unknown test operation') }
	}
}

fn files(directory string) {
	path := os.join_path(directory, 'preserved')
	os.write_file(path, 'keep') or { panic(err) }
	mut zero := scheme.new_with_options(scheme.Options{ max_open_files: 0 }) or { panic(err) }
	for kind in ['input', 'output', 'binary-input', 'binary-output', 'duplex'] {
		if _ := open_kind(mut zero, kind, path, no_fail: true) {
			panic('zero quota bypassed')
		} else {
			quota(err, 0, 0)
		}
		require(os.read_file(path) or { panic(err) } == 'keep', 'rejected open changed file')
	}
	zero.standard_input_port() or { panic(err) }
	zero.standard_output_port() or { panic(err) }
	mut vm := scheme.new_with_options(scheme.Options{ max_open_files: 1 }) or { panic(err) }
	for kind in ['input', 'output', 'binary-input', 'binary-output', 'duplex'] {
		p := open_kind(mut vm, kind, path, no_fail: true) or { panic(err) }
		if _ := vm.open_input_file(path) {
			panic('one-slot quota bypassed')
		} else {
			quota(err, 1, 1)
		}
		vm.close_port(p) or { panic(err) }
		vm.close_port(p) or { panic(err) }
	}
	native := vm.eval('(native-transcoder)') or { panic(err) }
	for kind in ['binary-input', 'binary-output', 'duplex'] {
		p := open_kind(mut vm, kind, path, no_fail: true, transcoder: native) or { panic(err) }
		if kind == 'duplex' { vm.close_input_port(p) or { panic(err) } }
		if _ := vm.open_input_file(path) {
			panic('transcoded file lost its charge')
		} else {
			quota(err, 1, 1)
		}
		vm.close_port(p) or { panic(err) }
	}
	if _ := vm.open_input_file(os.join_path(directory, 'missing')) {
		panic('missing file opened')
	} else {
		require(err !is scheme.ResourceLimitRequest, 'failed open leaked a slot')
	}
	p := vm.open_input_file(path) or { panic(err) }
	vm.close_port(p) or { panic(err) }
}

fn sources(directory string) {
	path := os.join_path(directory, 'entry.scm')
	os.write_file(os.join_path(directory, 'defs.scm'), '(define answer 42)') or { panic(err) }
	os.write_file(path, '(include "defs.scm") answer') or { panic(err) }
	mut zero := scheme.new_with_options(scheme.Options{ max_open_files: 0 }) or { panic(err) }
	if _ := zero.eval_file(path) {
		panic('source quota bypassed')
	} else {
		quota(err, 0, 0)
	}
	mut vm := scheme.new_with_options(scheme.Options{ max_open_files: 1 }) or { panic(err) }
	require(vm.eval_file(path) or { panic(err) }.as_integer() or { panic(err) } == 42, 'nested source read retained its slot')
	p := vm.open_input_file(path) or { panic(err) }
	if _ := vm.eval_file(path) {
		panic('source reader exceeded quota')
	} else {
		quota(err, 1, 1)
	}
	vm.close_port(p) or { panic(err) }
	require(vm.eval_file(path) or { panic(err) }.as_integer() or { panic(err) } == 42, 'source quota did not recover')
}

fn nested(mut vm scheme.VM, _args []scheme.Value) !scheme.Value {
	return vm.eval('(open-output-file path)')
}

fn control(directory string) {
	path := os.join_path(directory, 'controlled')
	mut vm := scheme.new_with_options(scheme.Options{ max_open_files: 1 }) or { panic(err) }
	vm.define('path', scheme.string_value(path)) or { panic(err) }
	vm.register('nested', nested) or { panic(err) }
	vm.eval('(define held #f) (define after #f)') or { panic(err) }
	if _ := vm.eval('(dynamic-wind (lambda () 0)
  (lambda () (with-output-to-file path (lambda () (set! held (current-output-port)) (display "saved") (nested))))
  (lambda () (set! after #t)))') {
		panic('reentry quota bypassed')
	} else {
		quota(err, 1, 1)
	}
	require(scheme.write(vm.eval('(list (output-port-open? held) after)') or { panic(err) }) or { panic(err) } == '(#f #f)', 'managed cleanup failed')
	require(os.read_file(path) or { panic(err) } == 'saved', 'cleanup did not flush')
	p := vm.open_input_file(path) or { panic(err) }
	vm.close_port(p) or { panic(err) }
}

@[manualfree]
fn main() {
	require(os.args.len == 2, 'pass fixture directory')
	mut region := arena.new()
	region.push()
	files(os.args[1])
	sources(os.args[1])
	control(os.args[1])
	region.pop()
	region.free()
	println('file resource quotas passed')
}
