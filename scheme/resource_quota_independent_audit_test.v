module scheme

import os
import time
import arena

fn quota_audit_directory() string {
	path := os.join_path(os.vtmp_dir(), 'quota-audit-${os.getpid()}-${time.sys_mono_now()}')
	os.mkdir_all(path) or { panic(err) }
	return path
}

fn test_quota_audit_call_with_file_escape_retains_charge_until_explicit_close() {
	directory := quota_audit_directory()
	defer { os.rmdir_all(directory) or {} }
	path := os.join_path(directory, 'retained')
	mut vm := new_with_options(Options{ max_open_files: 1 }) or { panic(err) }
	vm.define('path', string_value(path)) or { panic(err) }
	result := vm.eval('(define retained #f)
 (call/cc (lambda (escape) (call-with-output-file path
  (lambda (p) (set! retained p) (display "saved" p) (escape 42)))))') or { panic(err) }
	assert result.whole() == 42
	port := vm.lookup('retained') or { panic(err) }
	assert !port.output_pointer().closed
	assert vm.owner.file_budget.used.load() == 1
	if _ := vm.open_input_file(path) {
		assert false
	} else {
		assert err is ResourceLimitRequest
	}
	vm.close_port(port) or { panic(err) }
	assert vm.owner.file_budget.used.load() == 0
	assert os.read_file(path) or { panic(err) } == 'saved'
	available := vm.open_input_file(path) or { panic(err) }
	vm.close_port(available) or { panic(err) }
}

fn test_quota_audit_managed_with_file_escape_releases_charge() {
	directory := quota_audit_directory()
	defer { os.rmdir_all(directory) or {} }
	path := os.join_path(directory, 'managed')
	mut vm := new_with_options(Options{ max_open_files: 1 }) or { panic(err) }
	vm.define('path', string_value(path)) or { panic(err) }
	result := vm.eval('(define retained #f)
 (call/cc (lambda (escape) (with-output-to-file path
  (lambda () (set! retained (current-output-port)) (display "saved") (escape 42)))))') or { panic(err) }
	assert result.whole() == 42
	port := vm.lookup('retained') or { panic(err) }
	assert port.output_pointer().closed
	assert vm.owner.file_budget.used.load() == 0
	assert os.read_file(path) or { panic(err) } == 'saved'
	available := vm.open_input_file(path) or { panic(err) }
	vm.close_port(available) or { panic(err) }
}

fn test_quota_audit_guard_rolls_back_attached_stream_and_close_error_exactly_once() {
	mut vm := new_with_options(Options{ max_open_files: 1 }) or { panic(err) }
	mut before_open := vm.reserve_file_resource() or { panic(err) }
	mut unopened := &PortFileStream{ raw: true }
	before_open.attach(mut unopened)
	before_open.rollback()
	before_open.rollback()
	assert vm.owner.file_budget.used.load() == 0
	mut failed_close := vm.reserve_file_resource() or { panic(err) }
	mut invalid := &PortFileStream{
		file:            os.File{ fd: -1, is_opened: true }
		raw:             true
		descriptor_only: true
	}
	failed_close.attach(mut invalid)
	failed_close.rollback()
	assert !invalid.file.is_opened
	assert isnil(invalid.file_budget)
	assert vm.owner.file_budget.used.load() == 0
	finalize_port_file(invalid, unsafe { nil })
	assert vm.owner.file_budget.used.load() == 0
}

fn quota_audit_counter_worker(mut budget FileResourceBudget) int {
	mut acquired := 0
	for _ in 0 .. 1000 {
		budget.acquire() or {
			assert err is ResourceLimitRequest
			if err is ResourceLimitRequest {
				assert err.used == budget.limit
			}
			continue
		}
		assert budget.used.load() <= budget.limit
		budget.release()
		acquired++
	}
	return acquired
}

fn test_quota_audit_atomic_budget_remains_bounded_under_concurrent_reservations() {
	mut budget := new_file_resource_budget(3)
	mut workers := []thread int{}
	for _ in 0 .. 8 { workers << spawn quota_audit_counter_worker(mut budget) }
	mut total := 0
	for worker in workers { total += worker.wait() }
	assert total > 0
	assert budget.used.load() == 0
}

fn quota_audit_detached_stream(path string) (&PortFileStream, &FileResourceBudget) {
	mut vm := new_with_options(Options{ max_open_files: 1 }) or { panic(err) }
	port := vm.open_output_file(path) or { panic(err) }
	return port.output_pointer().stream, vm.owner.file_budget
}

fn test_quota_audit_stream_retains_budget_without_retaining_vm() {
	directory := quota_audit_directory()
	defer { os.rmdir_all(directory) or {} }
	stream, budget := quota_audit_detached_stream(os.join_path(directory, 'detached'))
	gc_collect()
	assert stream.file_budget == budget
	assert budget.used.load() == 1
	$if gcboehm ? {
		assert C.GC_base(stream) == voidptr(stream)
		assert C.GC_base(budget) == voidptr(budget)
	}
	finalize_port_file(stream, unsafe { nil })
	assert budget.used.load() == 0
	finalize_port_file(stream, unsafe { nil })
	assert budget.used.load() == 0
}

fn test_quota_audit_closed_binary_alias_does_not_release_transcoded_live_stream() {
	directory := quota_audit_directory()
	defer { os.rmdir_all(directory) or {} }
	path := os.join_path(directory, 'transcoded')
	os.write_file(path, 'data') or { panic(err) }
	mut vm := new_with_options(Options{ max_open_files: 1 }) or { panic(err) }
	for kind in ['input', 'output', 'duplex'] {
		raw := match kind {
			'input' { vm.open_file_input_port(path, FilePortOptions{}) or { panic(err) } }
			'output' { vm.open_file_output_port(path, no_fail: true) or { panic(err) } }
			else { vm.open_file_input_output_port(path, no_fail: true) or { panic(err) } }
		}
		text := vm.transcoded_port(raw, transcoder_value(.utf8, .none, .raise)) or { panic(err) }
		vm.close_port(raw) or { panic(err) }
		gc_collect()
		assert vm.owner.file_budget.used.load() == 1
		if _ := vm.open_input_file(path) {
			assert false
		} else {
			assert err is ResourceLimitRequest
		}
		vm.close_port(text) or { panic(err) }
		assert vm.owner.file_budget.used.load() == 0
	}
}

fn test_quota_audit_heap_budget_survives_gc_and_closed_child_arena_reset() {
	directory := quota_audit_directory()
	defer { os.rmdir_all(directory) or {} }
	path := os.join_path(directory, 'child-arena')
	mut vm := new_with_options(Options{ max_open_files: 1 }) or { panic(err) }
	budget := vm.owner.file_budget
	mut region := arena.new(chunk_size: 8192)
	region.push()
	port := vm.open_output_file(path) or { panic(err) }
	stream := port.output_pointer().stream
	assert region.owns(stream)
	region.pop()
	gc_collect()
	$if gcboehm ? {
		assert C.GC_base(stream) != voidptr(stream)
		assert C.GC_base(budget) == voidptr(budget)
	}
	assert stream.file_budget == budget
	assert budget.used.load() == 1
	vm.close_port(port) or { panic(err) }
	assert budget.used.load() == 0
	region.reset()
	region.free()
	gc_collect()
	again := vm.open_output_file(path) or { panic(err) }
	vm.close_port(again) or { panic(err) }
	assert budget.used.load() == 0
}
