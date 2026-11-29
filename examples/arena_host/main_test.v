module main

import arena
import os
import scheme
import time

fn test_repeated_scopes_reuse_capacity_and_export_owned_results() {
	mut region := arena.new()
	defer { region.free() }
	mut first_capacity := 0
	mut largest_capacity := 0
	mut steady_capacity := 0
	mut steady_used := 0
	mut steady_retained := 0
	for i in 0 .. 64 {
		borrowed := evaluate_borrowed(&region, '(define (square x) (* x x)) (list "λ" (square 7))')
		assert !region.is_current()
		assert region.owns(borrowed.text.str)
		result := export_result(borrowed)
		assert !region.owns(result.text.str)
		assert result.kind == .value
		capacity := region.capacity()
		if i == 0 { first_capacity = capacity }
		if capacity > largest_capacity { largest_capacity = capacity }
		// Reset keeps the largest chunk, not all chunks from a scope. A
		// smaller allocation workload can therefore need another warmup pass.
		assert capacity <= first_capacity * 4
		if i == 32 {
			steady_capacity = capacity
			steady_used = region.used()
		} else if i > 32 {
			assert capacity == steady_capacity
			assert region.used() == steady_used
		}
		region.reset()
		assert region.used() == 0
		assert region.capacity() <= capacity
		if i == 32 {
			steady_retained = region.capacity()
		} else if i > 32 {
			assert region.capacity() == steady_retained
		}
		assert result.text == '("λ" 49)'
		unsafe { result.text.free() }
	}
	assert first_capacity > 0 && largest_capacity > 0 && steady_retained > 0
}

fn test_error_text_and_exit_metadata_are_exported_before_free() {
	for source in ['(car 3)', '(exit -7)', '(emergency-exit 23)', '('] {
		mut region := arena.new()
		result := evaluate(&region, source)
		region.free()
		assert !arena.active()
		match source {
			'(exit -7)' {
				assert result.kind == .exit_request
				assert result.status == -7
				assert !result.emergency
				assert result.text == 'Scheme exit requested (-7)'
			}
			'(emergency-exit 23)' {
				assert result.kind == .exit_request
				assert result.status == 23
				assert result.emergency
				assert result.text == 'Scheme emergency exit requested (23)'
			}
			else {
				assert result.kind == .failure
				assert result.text.len > 0
			}
		}
		unsafe { result.text.free() }
	}
}

fn test_nested_regions_restore_allocator_and_copy_into_the_enclosing_region() {
	mut outer := arena.new()
	mut inner := arena.new()
	defer { outer.free() }
	defer { inner.free() }
	outer.push()
	outer_text := 'outer'.clone()
	assert outer.owns(outer_text.str)
	result := evaluate(&inner, '(list "inner" 42)')
	assert outer.is_current()
	assert outer.owns(result.text.str)
	assert !inner.owns(result.text.str)
	inner.reset()
	assert result.text == '("inner" 42)'
	assert outer_text == 'outer'
	outer.pop()
	exported := result.text.clone()
	outer.reset()
	assert exported == '("inner" 42)'
	unsafe { exported.free() }
}

fn exercise_live_values(region &arena.Arena) !string {
	region.push()
	defer { region.pop() }
	mut vm := scheme.new()
	assert region.owns(vm)
	mut source := '(define make (lambda (x) (lambda (y) (list "retained" (+ x y)))))'.clone()
	vm.eval(source)!
	// eval owns its source. Mutating the host buffer cannot change the closure.
	unsafe { vmemset(source.str, ` `, source.len) }
	closure := vm.eval('(make 20)')!
	assert scheme.write(vm.call(closure, [scheme.integer(22)])!)! == '("retained" 42)'
	vm.eval('(define saved #f) (+ 100 (call/cc (lambda (k) (set! saved k) 1)))')!
	continuation := vm.lookup('saved')!
	for n in [2, 3, 4] {
		assert vm.call(continuation, [scheme.integer(n)])!.as_integer()! == n + 100
	}
	vm.register('host-reenter', fn (mut vm scheme.VM, args []scheme.Value) !scheme.Value {
		scheme.check_arity('host-reenter', args.len, 1, 1)!
		return vm.call(vm.lookup('make')!, args)
	})!
	created := vm.eval('(host-reenter 30)')!
	return scheme.write(vm.call(created, [scheme.integer(12)])!)
}

fn test_sources_closures_continuations_and_native_reentry_live_until_reset() {
	mut region := arena.new()
	defer { region.free() }
	borrowed := exercise_live_values(&region) or { panic(err) }
	assert !region.is_current()
	owned := borrowed.clone()
	region.reset()
	assert owned == '("retained" 42)'
	unsafe { owned.free() }
}

// A fixed buffer makes it impossible for this host-owned writer to grow an
// array in the arena and retain that allocation after the arena is reset.
@[heap]
struct HostWriter {
mut:
	bytes [128]u8
	len   int
}

fn (mut writer HostWriter) write(bytes []u8) !int {
	if writer.len + bytes.len > writer.bytes.len { return error('host buffer full') }
	for byte in bytes {
		writer.bytes[writer.len] = byte
		writer.len++
	}
	return bytes.len
}

fn write_in_region(region &arena.Arena, mut writer HostWriter) ! {
	region.push()
	defer { region.pop() }
	mut vm := scheme.new()
	port := vm.output_port(writer, scheme.OutputOptions{})!
	vm.set_output_port(port)!
	vm.eval('(display "borrowed λ")')!
	vm.close_output_port(port)!
}

fn test_borrowed_writer_outlives_region_and_owns_its_storage() {
	mut writer := &HostWriter{}
	mut region := arena.new()
	defer { region.free() }
	write_in_region(&region, mut writer) or { panic(err) }
	region.reset()
	assert writer.bytes[..writer.len].bytestr() == 'borrowed λ'
	writer.write('!'.bytes()) or { panic(err) }
	assert writer.bytes[..writer.len].bytestr() == 'borrowed λ!'
	unsafe { free(writer) }
}

fn managed_file_scope(region &arena.Arena, path string, action string) HostResult {
	region.push()
	defer { region.pop() }
	mut vm := scheme.new()
	vm.define('path', scheme.string_value(path)) or { return borrowed_failure(err) }
	vm.eval('(define held #f)') or { return borrowed_failure(err) }
	value := vm.eval('(with-output-to-file path (lambda () (set! held (current-output-port)) (display "flushed") ${action}))') or {
		result := borrowed_failure(err)
		// Even emergency exit must release private file extents before reset.
		if _ := vm.eval('(display "too late" held)') {
			panic('file extent remained open after ${action}')
		}
		return result
	}
	if _ := vm.eval('(display "too late" held)') {
		panic('file extent remained open after ${action}')
	}
	return HostResult{ text: scheme.write(value) or { return borrowed_failure(err) } }
}

fn test_managed_file_extents_close_before_bulk_memory_cleanup() {
	path := os.join_path(os.temp_dir(), 'vile-arena-${os.getpid()}-${time.sys_mono_now()}')
	defer { os.rm(path) or {} }
	mut region := arena.new()
	defer { region.free() }
	mut descriptors_before := 0
	$if linux {
		descriptors_before = os.ls('/proc/self/fd') or { panic(err) }.len
	}
	for action in ['42', '(car 3)', '(exit 7)', '(emergency-exit 9)'] {
		result := export_result(managed_file_scope(&region, path, action))
		region.reset()
		$if linux {
			assert os.ls('/proc/self/fd') or { panic(err) }.len == descriptors_before
		}
		assert os.read_file(path) or { panic(err) } == 'flushed'
		match action {
			'42' {
				assert result.kind == .value && result.text == '42'
			}
			'(car 3)' {
				assert result.kind == .failure
			}
			else {
				assert result.kind == .exit_request
			}
		}
		unsafe { result.text.free() }
	}
}
