module scheme

import arena
import os
import time

fn resource_limit_dir() string {
	dir := os.join_path(os.vtmp_dir(), 'vile-resource-${os.getpid()}-${time.sys_mono_now()}')
	os.mkdir_all(dir) or { panic(err) }
	return dir
}

fn resource_limit_error(err IError, used u64, limit u64) {
	assert is_control_transfer(err), err.msg()
	if err is ResourceLimitRequest {
		assert err.kind == .open_files
		assert err.used == used && err.limit == limit && err.requested == 1
		assert err.msg().contains('open file limit exceeded')
	} else {
		assert false, err.msg()
	}
}

fn resource_limit_open(mut vm VM, kind string, path string) !Value {
	return match kind {
		'input' { vm.open_input_file(path)! }
		'output' { vm.open_output_file(path)! }
		'binary-input' { vm.open_file_input_port(path, FilePortOptions{})! }
		'binary-output' { vm.open_file_output_port(path, no_fail: true, buffer_mode: .none)! }
		'duplex' { vm.open_file_input_output_port(path, no_fail: true, buffer_mode: .none)! }
		else { return failure('unknown resource test operation') }
	}
}

fn test_owned_file_quota_configuration_default_and_negative() {
	dir := resource_limit_dir()
	defer { os.rmdir_all(dir) or {} }
	if _ := new_with_options(Options{ max_open_files: -1 }) {
		assert false
	}
	mut unlimited := new()
	a := unlimited.open_output_file(os.join_path(dir, 'a')) or { panic(err) }
	b := unlimited.open_output_file(os.join_path(dir, 'b')) or { panic(err) }
	unlimited.close_port(a) or { panic(err) }
	unlimited.close_port(b) or { panic(err) }
}

fn test_zero_owned_file_quota_precedes_creation_and_truncation_for_every_constructor() {
	dir := resource_limit_dir()
	defer { os.rmdir_all(dir) or {} }
	path := os.join_path(dir, 'preserved')
	mut vm := new_with_options(Options{ max_open_files: 0 }) or { panic(err) }
	for kind in ['input', 'output', 'binary-input', 'binary-output', 'duplex'] {
		os.write_file(path, 'preserved bytes') or { panic(err) }
		if _ := resource_limit_open(mut vm, kind, path) {
			assert false, kind
		} else {
			resource_limit_error(err, 0, 0)
		}
		assert os.read_file(path) or { panic(err) } == 'preserved bytes'
		missing := os.join_path(dir, 'missing-${kind}')
		if _ := resource_limit_open(mut vm, kind, missing) {
			assert false, kind
		} else {
			resource_limit_error(err, 0, 0)
		}
		assert !os.exists(missing)
	}
	assert vm.eval('(+ 20 22)') or { panic(err) }.whole() == 42
}

fn test_every_owned_constructor_holds_one_slot_until_close() {
	dir := resource_limit_dir()
	defer { os.rmdir_all(dir) or {} }
	source := os.join_path(dir, 'source')
	blocked := os.join_path(dir, 'blocked')
	mut vm := new_with_options(Options{ max_open_files: 1 }) or { panic(err) }
	for kind in ['input', 'output', 'binary-input', 'binary-output', 'duplex'] {
		os.write_file(source, 'source') or { panic(err) }
		os.write_file(blocked, 'do not truncate') or { panic(err) }
		port := resource_limit_open(mut vm, kind, source) or { panic(err) }
		if _ := vm.open_output_file(blocked) {
			assert false, kind
		} else {
			resource_limit_error(err, 1, 1)
		}
		assert os.read_file(blocked) or { panic(err) } == 'do not truncate'
		vm.close_port(port) or { panic(err) }
		vm.close_port(port) or { panic(err) }
		again := vm.open_input_file(blocked) or { panic(err) }
		vm.close_port(again) or { panic(err) }
	}
}

fn test_owned_file_open_errors_release_reservations() {
	dir := resource_limit_dir()
	defer { os.rmdir_all(dir) or {} }
	path := os.join_path(dir, 'existing')
	os.write_file(path, 'existing') or { panic(err) }
	mut vm := new_with_options(Options{ max_open_files: 1 }) or { panic(err) }
	for kind in ['input', 'output', 'binary-input', 'binary-output', 'duplex'] {
		if _ := resource_limit_open(mut vm, kind, os.join_path(dir, 'no-directory', 'file')) {
			assert false, kind
		} else {
			assert err !is ResourceLimitRequest, err.msg()
		}
		port := vm.open_input_file(path) or { panic(err) }
		vm.close_input_port(port) or { panic(err) }
	}
	for _ in 0 .. 20 {
		if _ := vm.open_file_output_port(path, FilePortOptions{}) {
			assert false
		}
		held := vm.open_input_file(path) or { panic(err) }
		vm.close_port(held) or { panic(err) }
	}
}

fn test_duplex_halves_share_one_reservation_until_both_close() {
	dir := resource_limit_dir()
	defer { os.rmdir_all(dir) or {} }
	path := os.join_path(dir, 'combined')
	mut vm := new_with_options(Options{ max_open_files: 1 }) or { panic(err) }
	for input_first in [false, true] {
		p := vm.open_file_input_output_port(path, no_fail: true) or { panic(err) }
		if input_first {
			vm.close_input_port(p) or { panic(err) }
		} else {
			vm.close_output_port(p) or { panic(err) }
		}
		if _ := vm.open_input_file(path) {
			assert false
		} else {
			resource_limit_error(err, 1, 1)
		}
		if input_first {
			vm.close_output_port(p) or { panic(err) }
		} else {
			vm.close_input_port(p) or { panic(err) }
		}
		again := vm.open_input_file(path) or { panic(err) }
		vm.close_port(again) or { panic(err) }
	}
}

fn test_zero_quota_allows_borrowed_stdio_and_memory_ports() {
	mut vm := new_with_options(Options{ max_open_files: 0 }) or { panic(err) }
	vm.standard_input_port() or { panic(err) }
	vm.standard_output_port() or { panic(err) }
	value := vm.eval('(list (read-char (open-input-string "a")) (get-output-string (open-output-string)))') or { panic(err) }
	assert write(value) or { panic(err) } == '(#\\a "")'
}

fn test_file_quota_is_independent_between_vms() {
	dir := resource_limit_dir()
	defer { os.rmdir_all(dir) or {} }
	path := os.join_path(dir, 'file')
	mut left := new_with_options(Options{ max_open_files: 1 }) or { panic(err) }
	mut right := new_with_options(Options{ max_open_files: 1 }) or { panic(err) }
	a := left.open_output_file(path) or { panic(err) }
	b := right.open_input_file(path) or { panic(err) }
	left.close_port(a) or { panic(err) }
	if _ := right.open_input_file(path) {
		assert false
	} else {
		resource_limit_error(err, 1, 1)
	}
	if _ := left.close_port(b) {
		assert false, 'cross-VM close succeeded'
	}
	if _ := right.open_input_file(path) {
		assert false
	} else {
		resource_limit_error(err, 1, 1)
	}
	right.close_port(b) or { panic(err) }
	again := right.open_input_file(path) or { panic(err) }
	right.close_port(again) or { panic(err) }
}

fn resource_path_literal(path string) string {
	return write(string_value(path)) or { panic(err) }
}

fn resource_eval_mode(mut vm VM, source string, alternate bool) !Value {
	if alternate { return vm.eval_alt(source) }
	return vm.eval(source)
}

fn test_owned_file_quota_applies_to_source_reads_and_preserves_request_type() {
	dir := resource_limit_dir()
	defer { os.rmdir_all(dir) or {} }
	source := os.join_path(dir, 'source.scm')
	os.write_file(source, '42') or { panic(err) }
	mut zero := new_with_options(Options{ max_open_files: 0 }) or { panic(err) }
	if _ := zero.eval_file(source) {
		assert false
	} else {
		resource_limit_error(err, 0, 0)
	}
	for alternate in [false, true] {
		code := if alternate {
			'include(${resource_path_literal(source)})'
		} else {
			'(include ${resource_path_literal(source)})'
		}
		if _ := resource_eval_mode(mut zero, code, alternate) {
			assert false
		} else {
			resource_limit_error(err, 0, 0)
		}
	}
	mut limited := new_with_options(Options{ max_open_files: 1 }) or { panic(err) }
	held := limited.open_input_file(source) or { panic(err) }
	if _ := limited.eval_file(source) {
		assert false
	} else {
		resource_limit_error(err, 1, 1)
	}
	limited.close_port(held) or { panic(err) }
	assert limited.eval_file(source) or { panic(err) }.whole() == 42
}

fn test_transient_source_reads_release_before_nested_includes_and_execution() {
	dir := resource_limit_dir()
	defer { os.rmdir_all(dir) or {} }
	os.write_file(os.join_path(dir, 'defs.scm'), '(define answer 42)') or { panic(err) }
	for extension in ['scm', 'vile'] {
		path := os.join_path(dir, 'start.${extension}')
		code := if extension == 'scm' {
			'(include "defs.scm") answer'
		} else {
			'include("defs.scm")\nanswer'
		}
		os.write_file(path, code) or { panic(err) }
		mut vm := new_with_options(Options{ max_open_files: 1 }) or { panic(err) }
		assert vm.eval_file(path) or { panic(err) }.whole() == 42
		output := os.join_path(dir, 'out-${extension}')
		vm.define('destination', string_value(output)) or { panic(err) }
		vm.eval('(call-with-output-file destination (lambda (p) (display answer p)))') or { panic(err) }
		assert os.read_file(output) or { panic(err) } == '42'
	}
}

fn test_library_import_and_probe_obey_quota_without_hiding_host_requests() {
	dir := resource_limit_dir()
	defer { os.rmdir_all(dir) or {} }
	os.mkdir_all(os.join_path(dir, 'limited')) or { panic(err) }
	path := os.join_path(dir, 'limited', 'example.scm')
	os.write_file(path, '(define-library (limited example) (export answer) (import (scheme base)) (begin (define answer 42)))') or { panic(err) }
	for probe in [false, true] {
		mut vm := new_with_options(Options{ max_open_files: 0 }) or { panic(err) }
		vm.add_library_path(dir) or { panic(err) }
		code := if probe {
			'(cond-expand ((library (limited example)) 42) (else 17))'
		} else {
			'(import (limited example)) answer'
		}
		if _ := vm.eval(code) {
			assert false
		} else {
			resource_limit_error(err, 0, 0)
		}
		assert vm.eval('(cond-expand ((library (scheme base)) 42) (else 17))') or { panic(err) }.whole() == 42
	}
	mut vm := new_with_options(Options{ max_open_files: 1 }) or { panic(err) }
	vm.add_library_path(dir) or { panic(err) }
	assert vm.eval('(import (limited example)) answer') or { panic(err) }.whole() == 42
	held := vm.open_input_file(path) or { panic(err) }
	// A registered library requires no descriptor, even at full capacity.
	assert vm.eval('(cond-expand ((library (limited example)) 42) (else 17))') or { panic(err) }.whole() == 42
	vm.close_port(held) or { panic(err) }
}

fn test_invalid_library_probe_and_missing_source_release_capacity() {
	dir := resource_limit_dir()
	defer { os.rmdir_all(dir) or {} }
	os.mkdir_all(os.join_path(dir, 'invalid')) or { panic(err) }
	path := os.join_path(dir, 'invalid', 'example.scm')
	os.write_file(path, '(this is not a library)') or { panic(err) }
	mut vm := new_with_options(Options{ max_open_files: 1 }) or { panic(err) }
	vm.add_library_path(dir) or { panic(err) }
	assert vm.eval('(cond-expand ((library (invalid example)) 42) (else 17))') or { panic(err) }.whole() == 17
	if _ := vm.eval_file(os.join_path(dir, 'missing.scm')) {
		assert false
	} else {
		assert err !is ResourceLimitRequest
	}
	held := vm.open_input_file(path) or { panic(err) }
	vm.close_port(held) or { panic(err) }
}

fn test_transcoded_ports_retain_one_underlying_file_charge() {
	dir := resource_limit_dir()
	defer { os.rmdir_all(dir) or {} }
	path := os.join_path(dir, 'text')
	os.write_file(path, 'text') or { panic(err) }
	mut vm := new_with_options(Options{ max_open_files: 1 }) or { panic(err) }
	for kind in ['input', 'output', 'duplex'] {
		options := FilePortOptions{ no_fail: true, transcoder: transcoder_value(.utf8, .none, .raise) }
		p := match kind {
			'input' { vm.open_file_input_port(path, options) or { panic(err) } }
			'output' { vm.open_file_output_port(path, options) or { panic(err) } }
			else { vm.open_file_input_output_port(path, options) or { panic(err) } }
		}
		if _ := vm.open_input_file(path) {
			assert false
		} else {
			resource_limit_error(err, 1, 1)
		}
		vm.close_port(p) or { panic(err) }
		q := vm.open_input_file(path) or { panic(err) }
		vm.close_port(q) or { panic(err) }
	}
}

fn test_transcoded_duplex_half_close_keeps_capacity_charged() {
	dir := resource_limit_dir()
	defer { os.rmdir_all(dir) or {} }
	path := os.join_path(dir, 'text')
	mut vm := new_with_options(Options{ max_open_files: 1 }) or { panic(err) }
	for input_first in [false, true] {
		p := vm.open_file_input_output_port(path,
			no_fail:    true
			transcoder: transcoder_value(.utf8, .none, .raise)
		) or { panic(err) }
		if input_first {
			vm.close_input_port(p) or { panic(err) }
		} else {
			vm.close_output_port(p) or { panic(err) }
		}
		if _ := vm.open_input_file(path) {
			assert false
		} else {
			resource_limit_error(err, 1, 1)
		}
		vm.close_port(p) or { panic(err) }
		q := vm.open_input_file(path) or { panic(err) }
		vm.close_port(q) or { panic(err) }
	}
}

fn resource_quota_reentry(mut vm VM, _args []Value) !Value {
	return vm.eval('(open-output-file blocked)')
}

fn test_quota_abort_across_native_reentry_closes_managed_file_and_skips_winders() {
	dir := resource_limit_dir()
	defer { os.rmdir_all(dir) or {} }
	path := os.join_path(dir, 'outer')
	blocked := os.join_path(dir, 'blocked')
	os.write_file(blocked, 'keep') or { panic(err) }
	mut vm := new_with_options(Options{ max_open_files: 1 }) or { panic(err) }
	vm.define('path', string_value(path)) or { panic(err) }
	vm.define('blocked', string_value(blocked)) or { panic(err) }
	vm.register('quota-reenter', resource_quota_reentry) or { panic(err) }
	vm.eval('(define before #f) (define after #f) (define held #f)') or { panic(err) }
	if _ := vm.eval('(dynamic-wind (lambda () (set! before #t))
  (lambda () (call-with-output-file path (lambda (p) (set! held p) (display "saved" p) (quota-reenter))))
  (lambda () (set! after #t)))') {
		assert false
	} else {
		resource_limit_error(err, 1, 1)
	}
	assert vm.lookup('before') or { panic(err) }.is_true()
	assert !vm.lookup('after') or { panic(err) }.is_true()
	assert vm.lookup('held') or { panic(err) }.output_pointer().closed
	assert os.read_file(path) or { panic(err) } == 'saved'
	assert os.read_file(blocked) or { panic(err) } == 'keep'
	assert vm.active.len == 0
	q := vm.open_input_file(blocked) or { panic(err) }
	vm.close_port(q) or { panic(err) }
	assert vm.eval('(+ 20 22)') or { panic(err) }.whole() == 42
}

fn test_unmanaged_continuation_escape_stays_charged_until_explicit_close() {
	dir := resource_limit_dir()
	defer { os.rmdir_all(dir) or {} }
	path := os.join_path(dir, 'file')
	mut vm := new_with_options(Options{ max_open_files: 1 }) or { panic(err) }
	vm.define('path', string_value(path)) or { panic(err) }
	assert vm.eval('(define held #f) (call/cc (lambda (out)
  (call-with-output-file path (lambda (p) (set! held p) (out 42)))))') or { panic(err) }.whole() == 42
	held := vm.lookup('held') or { panic(err) }
	// call-with-file closes on normal return; a retained escaped port stays live.
	assert !held.output_pointer().closed
	if _ := vm.open_input_file(path) {
		assert false
	} else {
		resource_limit_error(err, 1, 1)
	}
	vm.close_port(held) or { panic(err) }
	q := vm.open_input_file(path) or { panic(err) }
	vm.close_port(q) or { panic(err) }
}

fn test_managed_continuation_escape_releases_capacity() {
	dir := resource_limit_dir()
	defer { os.rmdir_all(dir) or {} }
	path := os.join_path(dir, 'managed')
	mut vm := new_with_options(Options{ max_open_files: 1 }) or { panic(err) }
	vm.define('path', string_value(path)) or { panic(err) }
	assert vm.eval('(define held #f) (call/cc (lambda (out)
  (with-output-to-file path (lambda () (set! held (current-output-port)) (out 42)))))') or { panic(err) }.whole() == 42
	assert vm.lookup('held') or { panic(err) }.output_pointer().closed
	q := vm.open_input_file(path) or { panic(err) }
	vm.close_port(q) or { panic(err) }
}

fn test_finalizer_releases_only_its_own_reservation_once() {
	dir := resource_limit_dir()
	defer { os.rmdir_all(dir) or {} }
	path := os.join_path(dir, 'file')
	mut vm := new_with_options(Options{ max_open_files: 1 }) or { panic(err) }
	p := vm.open_output_file(path) or { panic(err) }
	original := p.output_pointer().stream
	finalize_port_file(original, unsafe { nil })
	q := vm.open_output_file(path) or { panic(err) }
	finalize_port_file(original, unsafe { nil })
	if _ := vm.open_input_file(path) {
		assert false
	} else {
		resource_limit_error(err, 1, 1)
	}
	vm.close_port(p) or { panic(err) }
	vm.close_port(q) or { panic(err) }
	again := vm.open_input_file(path) or { panic(err) }
	vm.close_port(again) or { panic(err) }
}

fn test_close_flush_failure_releases_capacity() {
	$if !linux {
		return
	}
	if !os.exists('/dev/full') { return }
	dir := resource_limit_dir()
	defer { os.rmdir_all(dir) or {} }
	path := os.join_path(dir, 'file')
	os.write_file(path, '') or { panic(err) }
	mut vm := new_with_options(Options{ max_open_files: 1 }) or { panic(err) }
	for encoded in [false, true] {
		raw := vm.open_file_output_port('/dev/full', no_create: true, no_truncate: true) or { panic(err) }
		stream := raw.output_pointer().stream
		p := if encoded {
			vm.transcoded_port(raw, transcoder_value(.utf8, .none, .raise)) or { panic(err) }
		} else {
			raw
		}
		if encoded {
			port_put_string(mut vm, [p, string_value('pending')]) or { panic(err) }
		} else {
			vm.write_u8(p, 65) or { panic(err) }
		}
		if _ := vm.close_port(p) {
			assert false
		}
		assert !stream.file.is_opened
		q := vm.open_input_file(path) or { panic(err) }
		vm.close_port(q) or { panic(err) }
		vm.close_port(p) or { panic(err) }
	}
}

fn resource_guard_round(mut vm VM) ! {
	mut reservation := vm.reserve_file_resource()!
	defer { reservation.rollback() }
}

fn test_reservation_success_path_keeps_arena_usage_flat() {
	mut region := arena.new()
	region.push()
	mut vm := new_with_options(Options{ max_open_files: 1 }) or { panic(err) }
	for _ in 0 .. 32 { resource_guard_round(mut vm) or { panic(err) } }
	before := region.used()
	for _ in 0 .. 10000 { resource_guard_round(mut vm) or { panic(err) } }
	assert region.used() == before
	region.pop()
	region.free()
}

fn test_borrowed_file_streams_release_parent_owned_budget_before_arena_reset() {
	dir := resource_limit_dir()
	defer { os.rmdir_all(dir) or {} }
	path := os.join_path(dir, 'file')
	mut parent := arena.new()
	parent.push()
	mut vm := new_with_options(Options{ max_open_files: 1 }) or { panic(err) }
	parent.pop()
	mut child := arena.new()
	for _ in 0 .. 8 {
		child.push()
		p := vm.open_output_file(path) or { panic(err) }
		vm.close_port(p) or { panic(err) }
		child.pop()
		child.reset()
	}
	child.free()
	parent.push()
	p := vm.open_output_file(path) or { panic(err) }
	vm.close_port(p) or { panic(err) }
	parent.pop()
	parent.free()
}

struct ResourceConstructorProbe {
mut:
	descriptor int = -1
}

fn resource_fail_after_open(mut vm VM, path string, mut probe ResourceConstructorProbe) ! {
	mut reservation := vm.reserve_file_resource()!
	defer { reservation.rollback() }
	mut stream := &PortFileStream{ raw: true }
	reservation.attach(mut stream)
	stream.file = os.open_file(path, 'wb')!
	probe.descriptor = stream.file.fd
	return failure('injected post-open failure')
}

fn resource_fail_before_stream(mut vm VM) ! {
	mut reservation := vm.reserve_file_resource()!
	defer { reservation.rollback() }
	return failure('injected pre-stream failure')
}

fn test_constructor_rollback_releases_reserved_and_opened_resources() {
	dir := resource_limit_dir()
	defer { os.rmdir_all(dir) or {} }
	path := os.join_path(dir, 'file')
	mut vm := new_with_options(Options{ max_open_files: 1 }) or { panic(err) }
	if _ := resource_fail_before_stream(mut vm) {
		assert false
	} else {
		assert err.msg().contains('injected pre-stream')
	}
	mut probe := ResourceConstructorProbe{}
	if _ := resource_fail_after_open(mut vm, path, mut probe) {
		assert false
	} else {
		assert err.msg().contains('injected post-open')
	}
	assert probe.descriptor >= 0
	// No intervening descriptor acquisition can reuse this number.
	if _ := file_write_bytes(probe.descriptor, [u8(90)]) {
		assert false
	} else {
		assert err.code() != 0
	}
	port := vm.open_output_file(path) or { panic(err) }
	vm.close_port(port) or { panic(err) }
}

fn resource_budget_worker(mut budget FileResourceBudget) bool {
	for _ in 0 .. 10000 {
		budget.acquire() or { return false }
		budget.release()
	}
	return true
}

fn test_resource_budget_is_atomic_for_finalizer_and_host_threads() {
	mut budget := &FileResourceBudget{ limit: 4 }
	mut threads := []thread bool{cap: 4}
	for _ in 0 .. 4 { threads << spawn resource_budget_worker(mut budget) }
	for worker in threads {
		assert worker.wait()
	}
	assert budget.used.load() == 0
}

fn test_resource_budget_maximum_integer_boundary_is_checked_before_increment() {
	mut budget := &FileResourceBudget{ limit: u64(max_int) }
	budget.used.store(u64(max_int) - 1)
	budget.acquire() or { panic(err) }
	assert budget.used.load() == u64(max_int)
	if _ := budget.acquire() {
		assert false
	} else {
		resource_limit_error(err, u64(max_int), u64(max_int))
	}
	budget.release()
	assert budget.used.load() == u64(max_int) - 1
}
