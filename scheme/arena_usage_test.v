module scheme

import arena

fn usage_allocate(mut _vm VM, args []Value) !Value {
	check_arity('usage-allocate', args.len, 1, 1)!
	return owned_bytevector([]u8{len: allocation_count(args[0], 1)!})
}

fn usage_effect(mut vm VM, _args []Value) !Value {
	vm.define('effect-ran', integer(1))!
	return integer(42)
}

fn usage_work_effect(mut vm VM) !Value {
	return usage_effect(mut vm, [])
}

fn usage_assert_request(err IError, limit i64) {
	assert err is ArenaUsageLimitRequest, err.msg()
	if err is ArenaUsageLimitRequest {
		assert err.limit == limit
		assert err.used > err.limit
		assert err.msg().contains('arena usage limit exceeded')
	}
	assert is_control_transfer(err)
}

fn test_arena_usage_limit_validation_absolute_existing_usage_and_scope_restoration() {
	mut region := arena.new()
	defer { region.free() }
	mut other := arena.new()
	defer { other.free() }
	region.push()
	defer { region.pop() }
	mut vm := new()
	vm.define('effect-ran', integer(0)) or { panic(err) }
	for limit in [i64(-1), -10] {
		if _ := vm.with_arena_usage_limit(&region, limit, usage_work_effect) {
			assert false
		} else {
			assert err.msg().contains('nonnegative')
		}
	}
	for limit in [i64(0), 1000000] {
		if _ := vm.with_arena_usage_limit(&other, limit, usage_work_effect) {
			assert false
		} else {
			assert err.msg().contains('current arena')
		}
	}
	assert vm.lookup('effect-ran') or { panic(err) }.whole() == 0
	assert region.used() > 1
	if _ := vm.with_arena_usage_limit(&region, 1, usage_work_effect) {
		assert false
	} else {
		usage_assert_request(err, 1)
	}
	assert vm.lookup('effect-ran') or { panic(err) }.whole() == 0
	assert isnil(vm.system.evaluation)
	assert vm.eval('(+ 20 22)') or { panic(err) }.whole() == 42
}

fn usage_noop(mut _vm VM) !Value { return integer(42) }

fn test_disabled_arena_limit_adds_no_controller_or_allocation() {
	mut region := arena.new()
	defer { region.free() }
	region.push()
	defer { region.pop() }
	mut vm := new()
	before := region.used()
	for _ in 0 .. 1000 {
		assert vm.with_arena_usage_limit(&region, 0, usage_noop) or { panic(err) }.whole() == 42
	}
	assert region.used() == before
	assert isnil(vm.system)
}

fn test_enabled_usage_scope_setup_allocates_only_its_controller_after_lazy_state_warmup() {
	mut region := arena.new(chunk_size: 1024 * 1024)
	defer { region.free() }
	region.push()
	defer { region.pop() }
	mut vm := new()
	vm.with_arena_usage_limit(&region, max_i64, usage_noop) or { panic(err) }
	before := region.used()
	vm.with_arena_usage_limit(&region, max_i64, usage_noop) or { panic(err) }
	delta := region.used() - before
	assert delta >= int(sizeof(EvaluationControl))
	// Two pointer widths cover the arena's standard alignment padding. An
	// implicit channel constructor would allocate several additional objects.
	assert delta <= int(sizeof(EvaluationControl)) + 2 * int(sizeof(voidptr))
}

fn test_arena_limit_checks_successful_final_native_and_reports_observed_overshoot() {
	mut region := arena.new()
	defer { region.free() }
	region.push()
	defer { region.pop() }
	mut vm := new()
	vm.register('usage-allocate', usage_allocate) or { panic(err) }
	callee := vm.lookup('usage-allocate') or { panic(err) }
	limit := i64(region.used()) + 4096
	if _ := vm.with_arena_usage_limit(&region, limit, fn (mut vm VM) !Value {
		return vm.call(vm.lookup('usage-allocate')!, [integer(128 * 1024)])
	}) {
		assert false
	} else {
		usage_assert_request(err, limit)
		if err is ArenaUsageLimitRequest {
			assert err.used >= 128 * 1024
		}
	}
	assert vm.active.len == 0 && isnil(vm.system.evaluation)
	assert vm.call(callee, [integer(1)]) or { panic(err) }.bytevector_items() or { panic(err) }.len == 1
}

fn test_arena_limit_catches_allocating_tail_loop_without_instruction_budget() {
	mut region := arena.new()
	defer { region.free() }
	region.push()
	defer { region.pop() }
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 4 }) or { panic(err) }
	limit := i64(region.used()) + 1024 * 1024
	if _ := vm.with_arena_usage_limit(&region, limit, fn (mut vm VM) !Value {
		return vm.eval('(let loop ((i 0)) (cons i i) (loop (+ i 1)))')
	}) {
		assert false
	} else {
		usage_assert_request(err, limit)
	}
	assert vm.active.len == 0 && isnil(vm.system.evaluation)
	assert vm.eval('(+ 20 22)') or { panic(err) }.whole() == 42
}

fn test_arena_control_polls_allocate_nothing_below_or_at_threshold_and_count_used_not_capacity() {
	mut region := arena.new(chunk_size: 65536)
	defer { region.free() }
	region.push()
	defer { region.pop() }
	mut vm := new()
	_ := vm.with_arena_usage_limit(&region, i64(region.used()) + 4096, usage_noop) or { panic(err) }
	region.pop()
	observed := i64(region.used())
	assert observed < region.capacity()
	// @[heap] receiver promotion allocates the private controllers. Construct
	// them in the host allocator so an exact-threshold poll has no hidden setup.
	control := &EvaluationControl{ kind: .arena_usage, region: &region, limit: observed }
	too_small := &EvaluationControl{ kind: .arena_usage, region: &region, limit: observed - 1 }
	region.push()
	before := region.used()
	assert before == observed
	for _ in 0 .. 10000 { control.check_control() or { panic(err) } }
	assert region.used() == before

	if _ := too_small.check_control() {
		assert false
	} else {
		usage_assert_request(err, observed - 1)
		if err is ArenaUsageLimitRequest {
			assert err.used == before
		}
	}
}

fn test_arena_limit_error_and_exit_precedence_restore_previous_scope() {
	mut region := arena.new()
	defer { region.free() }
	region.push()
	defer { region.pop() }
	mut vm := new()
	limit := i64(region.used()) + 4096
	if _ := vm.with_arena_usage_limit(&region, limit, fn (mut _vm VM) !Value {
		_ := owned_bytevector([]u8{len: 128 * 1024})
		return failure('original callback failure')
	}) {
		assert false
	} else {
		assert err.msg() == 'original callback failure'
	}
	assert isnil(vm.system.evaluation)
	if _ := vm.with_arena_usage_limit(&region, i64(region.used()) + 4096, fn (mut _vm VM) !Value {
		_ := owned_bytevector([]u8{len: 128 * 1024})
		return ExitRequest{ status: 7 }
	}) {
		assert false
	} else {
		assert err is ExitRequest
		if err is ExitRequest {
			assert err.status == 7
		}
	}
	assert isnil(vm.system.evaluation)
}
