module scheme

import arena

fn usage_entry_allocate(mut vm VM) !Value {
	buffer := owned_bytevector([]u8{len: 2 * 1024 * 1024})
	vm.define('held-allocation', buffer)!
	vm.define('allocation-finished', integer(1))!
	return buffer
}

fn usage_public_entry(mut vm VM, mode int) !Value {
	return match mode {
		0 { vm.call(vm.lookup('entry-effect')!, [])! }
		1 { vm.eval('(')! }
		2 { vm.eval_alt('f(')! }
		3 { vm.eval_in('(', integer(0))! }
		4 { vm.eval_alt_in('f(', integer(0))! }
		5 { vm.eval_file('/\x00')! }
		6 { vm.eval_file_as('/\x00', .vile)! }
		7 { vm.eval_file_in('/\x00', integer(0))! }
		else { vm.eval_value(integer(42), integer(0))! }
	}
}

fn test_arena_usage_preflights_every_public_entry_before_work_including_native_reentry() {
	for mode in 0 .. 9 {
		for reentry in [false, true] {
			reenter := fn [mode] (mut vm VM, _args []Value) !Value {
				usage_entry_allocate(mut vm)!
				return usage_public_entry(mut vm, mode)
			}
			work := fn [mode, reentry] (mut vm VM) !Value {
				if reentry { return vm.eval('(usage-entry-reentry)') }
				usage_entry_allocate(mut vm)!
				// Management remains available after the target exceeds its limit.
				vm.define('management-worked', integer(42))!
				port := vm.open_output_string()!
				vm.close_output_port(port)!
				return usage_public_entry(mut vm, mode)
			}
			mut region := arena.new()
			region.push()
			mut vm := new()
			vm.define('entry-effect-ran', integer(0)) or { panic(err) }
			vm.register('entry-effect', fn (mut vm VM, _args []Value) !Value {
				vm.define('entry-effect-ran', integer(1))!
				return integer(1)
			}) or { panic(err) }
			vm.register('usage-entry-reentry', reenter) or { panic(err) }
			limit := i64(region.used()) + 1024 * 1024
			if _ := vm.with_arena_usage_limit(&region, limit, work) {
				assert false, '${mode}/${reentry}'
			} else {
				assert err is ArenaUsageLimitRequest, '${mode}/${reentry}: ${err.msg()}'
				if err is ArenaUsageLimitRequest {
					assert err.limit == limit && err.used > limit
				}
			}
			assert vm.lookup('entry-effect-ran') or { panic(err) }.whole() == 0
			assert vm.lookup('allocation-finished') or { panic(err) }.whole() == 1
			assert isnil(vm.system.evaluation) && vm.active.len == 0
			assert vm.eval('42') or { panic(err) }.whole() == 42
			region.pop()
			region.free()
		}
	}
}

fn test_arena_usage_detects_large_source_clone_parse_overshoot_before_evaluation() {
	for alt in [false, true] {
		// Source belongs to the outer host. The entry's independent source copy
		// and parser/compiler allocations belong to the measured VM region.
		source := (if alt { 'parse-effect=1\n' } else { '(define parse-effect 1)\n' }) + ' '.repeat(256 * 1024)
		work := fn [source, alt] (mut vm VM) !Value {
			return if alt { vm.eval_alt(source)! } else { vm.eval(source)! }
		}
		mut region := arena.new()
		region.push()
		mut vm := new()
		vm.define('parse-effect', integer(0)) or { panic(err) }
		limit := i64(region.used()) + 32768
		if _ := vm.with_arena_usage_limit(&region, limit, work) {
			assert false
		} else {
			assert err is ArenaUsageLimitRequest
			if err is ArenaUsageLimitRequest {
				assert err.used >= source.len && err.used > limit
			}
		}
		assert vm.lookup('parse-effect') or { panic(err) }.whole() == 0
		assert isnil(vm.system.evaluation) && vm.active.len == 0
		region.pop()
		region.free()
	}
}

fn test_arena_usage_work_only_postcheck_detects_overshoot_but_keeps_original_error() {
	mut region := arena.new()
	defer { region.free() }
	region.push()
	defer { region.pop() }
	mut vm := new()
	limit := i64(region.used()) + 65536
	if _ := vm.with_arena_usage_limit(&region, limit, fn (mut vm VM) !Value {
		usage_entry_allocate(mut vm)!
		return integer(42)
	}) {
		assert false
	} else {
		assert err is ArenaUsageLimitRequest && is_control_transfer(err)
		if err is ArenaUsageLimitRequest {
			assert err.limit == limit && err.used > limit
		}
	}
	assert vm.lookup('allocation-finished') or { panic(err) }.whole() == 1
	assert isnil(vm.system.evaluation)
}

struct UsageEntryFailure {
	Error
	token int
}

fn (error &UsageEntryFailure) msg() string { return 'native usage failure' }

fn test_final_native_failure_after_usage_overshoot_preserves_its_original_type() {
	mut region := arena.new()
	defer { region.free() }
	region.push()
	defer { region.pop() }
	mut vm := new()
	vm.register('native-usage-failure', fn (mut vm VM, _args []Value) !Value {
		usage_entry_allocate(mut vm)!
		return UsageEntryFailure{ token: 79 }
	}) or { panic(err) }
	if _ := vm.with_arena_usage_limit(&region, i64(region.used()) + 65536, fn (mut vm VM) !Value {
		return vm.call(vm.lookup('native-usage-failure')!, [])
	}) {
		assert false
	} else {
		assert err is UsageEntryFailure
		if err is UsageEntryFailure {
			assert err.token == 79
		}
	}
	assert isnil(vm.system.evaluation) && vm.active.len == 0
}

fn test_empty_evaluations_and_file_reads_use_control_checks_in_both_frontends() {
	for alt in [false, true] {
		empty_work := fn [alt] (mut vm VM) !Value {
			return if alt { vm.eval_alt('')! } else { vm.eval('')! }
		}
		over_work := fn [alt] (mut vm VM) !Value {
			usage_entry_allocate(mut vm)!
			return if alt { vm.eval_alt('')! } else { vm.eval('')! }
		}
		mut region := arena.new()
		region.push()
		mut vm := new()
		result := vm.with_arena_usage_limit(&region, i64(region.used()) + 65536, empty_work) or { panic(err) }
		assert result.tag == .unspecified
		if _ := vm.with_arena_usage_limit(&region, i64(region.used()) + 65536, over_work) {
			assert false
		} else {
			assert err is ArenaUsageLimitRequest
		}
		assert isnil(vm.system.evaluation) && vm.active.len == 0
		region.pop()
		region.free()
	}
}
