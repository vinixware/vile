module scheme

import arena

// Static host work avoids making V capturing callbacks in a short VM arena.
fn quota_lowercase_large_text(mut vm VM) !Value {
	return vm.call(vm.lookup('string-downcase')!, [vm.lookup('large-text')!])
}

fn quota_square_large_complex(mut vm VM) !Value {
	value := vm.lookup('huge')!
	return vm.call(vm.lookup('*')!, [value, value])
}

fn test_arena_usage_samples_final_unicode_output_and_releases_private_scratch() {
	mut region := arena.new()
	defer { region.free() }
	region.push()
	defer { region.pop() }
	mut vm := new()
	text := vm.eval('(make-string 32768 (integer->char 65))') or { panic(err.msg()) }
	vm.define('large-text', text) or { panic(err.msg()) }
	before := i64(region.used())
	limit := before + 4096
	if _ := vm.with_arena_usage_limit(&region, limit, quota_lowercase_large_text) {
		assert false
	} else {
		assert err is ArenaUsageLimitRequest, err.msg()
		if err is ArenaUsageLimitRequest {
			assert err.limit == limit
			assert err.used - before >= 32768
		}
		assert is_control_transfer(err)
	}
	assert vm.active.len == 0 && isnil(vm.system.evaluation)
	assert text.as_string() or { panic(err.msg()) } == 'A'.repeat(32768)
	result := quota_lowercase_large_text(mut vm) or { panic(err.msg()) }
	assert result.as_string() or { panic(err.msg()) } == 'a'.repeat(32768)
}

fn test_arena_usage_samples_exact_complex_big_arithmetic_and_restores_normal_calls() {
	mut region := arena.new()
	defer { region.free() }
	region.push()
	defer { region.pop() }
	mut vm := new()
	value := vm.eval('(make-rectangular (expt 2 100000) 1)') or { panic(err.msg()) }
	vm.define('huge', value) or { panic(err.msg()) }
	before := i64(region.used())
	limit := before + 4096
	if _ := vm.with_arena_usage_limit(&region, limit, quota_square_large_complex) {
		assert false
	} else {
		assert err is ArenaUsageLimitRequest, err.msg()
		if err is ArenaUsageLimitRequest {
			assert err.limit == limit
			assert err.used - before >= 25000
		}
		assert is_control_transfer(err)
	}
	assert vm.active.len == 0 && isnil(vm.system.evaluation)
	assert vm.eval('(+ 20 22)') or { panic(err.msg()) }.whole() == 42
	assert vm.eval('(= (imag-part huge) 1)') or { panic(err.msg()) }.is_true()
}
