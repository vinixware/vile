module scheme

import arena

@[heap]
struct UsageStatsProbe {
mut:
	peak   i64
	shrunk i64
}

fn test_sampled_usage_can_shrink_and_miss_a_temporary_peak() {
	mut probe := &UsageStatsProbe{}
	mut region := arena.new(chunk_size: 1024 * 1024)
	defer { region.free() }
	region_ref := &region
	work := fn [mut probe, region_ref] (mut _vm VM) !Value {
		// Exercise the standard allocator's documented latest-allocation shrink.
		// No VM value points at this raw test buffer, and it remains arena owned.
		buffer := unsafe { malloc(128 * 1024) }
		probe.peak = i64(region_ref.used())
		_ := unsafe { realloc_data(buffer, 128 * 1024, 8) }
		probe.shrunk = i64(region_ref.used())
		return integer(42)
	}
	region.push()
	defer { region.pop() }
	mut vm := new()
	limit := i64(region.used()) + 32768
	value := vm.with_arena_usage_limit(&region, limit, work) or { panic(err.msg()) }
	assert value.whole() == 42
	assert probe.peak > limit && probe.shrunk < limit && probe.shrunk < probe.peak
	assert region.capacity() >= 1024 * 1024 && region.used() < region.capacity()
	assert isnil(vm.system.evaluation)
}

struct UsageExport {
	text  string
	limit i64
	used  i64
}

fn usage_export_borrowed(region &arena.Arena) UsageExport {
	region.push()
	defer { region.pop() }
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 4 }) or { panic(err.msg()) }
	limit := i64(region.used()) + 128 * 1024
	if _ := vm.with_arena_usage_limit(region, limit, fn (mut vm VM) !Value {
		return vm.eval('(let loop ((n 0)) (cons n n) (loop (+ n 1)))')
	}) {
		panic('allocating loop unexpectedly returned')
	} else {
		assert err is ArenaUsageLimitRequest
		if err is ArenaUsageLimitRequest {
			return UsageExport{ text: err.msg(), limit: err.limit, used: err.used }
		}
		panic(err.msg())
	}
}

fn test_usage_request_text_exports_after_pop_and_survives_repeated_reset_free() {
	mut region := arena.new()
	mut capacity := 0
	mut retained := ''
	mut steady_used := 0
	mut first_capacity := 0
	for index in 0 .. 24 {
		borrowed := usage_export_borrowed(&region)
		assert borrowed.used > borrowed.limit
		text := borrowed.text.clone()
		if index == 0 { first_capacity = region.capacity() }
		assert region.capacity() <= first_capacity * 4
		// Reset retains the largest chunk, so the next scope can need a
		// second growth before its working set fits that retained chunk.
		if index == 8 {
			capacity = region.capacity()
			steady_used = region.used()
		}
		if index > 8 {
			assert region.capacity() == capacity && region.used() == steady_used
		}
		region.reset()
		assert region.used() == 0
		assert text.contains('arena usage limit exceeded')
		if index == 0 { retained = text } else { unsafe { text.free() } }
	}
	region.free()
	assert retained.contains('bytes used; limit')
	unsafe { retained.free() }
}

fn test_usage_scope_preserves_foreign_procedure_error_and_vm_ownership() {
	mut other := new()
	foreign := other.eval('(lambda () 42)') or { panic(err.msg()) }
	work := fn [foreign] (mut vm VM) !Value {
		return vm.call(foreign, [])
	}
	mut region := arena.new()
	defer { region.free() }
	region.push()
	defer { region.pop() }
	mut vm := new()
	if _ := vm.with_arena_usage_limit(&region, i64(region.used()) + 65536, work) {
		assert false
	} else {
		assert err is EvalError && err.msg().contains('another VM')
	}
	assert isnil(vm.system.evaluation) && vm.active.len == 0
	assert other.call(foreign, []) or { panic(err.msg()) }.whole() == 42
	mut uninitialized := VM{}
	if _ := uninitialized.with_arena_usage_limit(&region, 0, fn (mut _vm VM) !Value {
		return integer(1)
	}) {
		assert false
	} else {
		assert err is EvalError && err.msg().contains('uninitialized VM')
	}
}
