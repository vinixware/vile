module scheme

import arena
import context

fn nested_usage_bloat() { _ := []u8{len: 2 * 1024 * 1024} }

fn test_nested_arena_limits_check_all_ancestors_and_restore_parent_pointer() {
	for inner_smaller in [false, true] {
		work := fn [inner_smaller] (mut vm VM) !Value {
			parent := vm.system.evaluation
			inner := parent.limit + if inner_smaller { -256 * 1024 } else { 512 * 1024 }
			if _ := vm.with_arena_usage_limit(parent.region, inner, fn (mut vm VM) !Value {
				nested_usage_bloat()
				return vm.eval('42')
			}) {
				assert false
			} else {
				// Both are over: the innermost node wins, even with a larger limit.
				assert err is ArenaUsageLimitRequest
				if err is ArenaUsageLimitRequest {
					assert err.limit == inner
				}
			}
			assert voidptr(vm.system.evaluation) == voidptr(parent)
			return vm.eval('42')
		}
		mut region := arena.new()
		region.push()
		mut vm := new()
		outer := i64(region.used()) + if inner_smaller { 512 * 1024 } else { 32768 }
		if _ := vm.with_arena_usage_limit(&region, outer, work) {
			assert false
		} else {
			assert err is ArenaUsageLimitRequest
			if err is ArenaUsageLimitRequest {
				assert err.limit == outer
			}
		}
		assert isnil(vm.system.evaluation) && vm.active.len == 0
		region.pop()
		region.free()
	}
	// Only the smaller parent is exceeded, so a larger child cannot bypass it.
	mut region := arena.new()
	defer { region.free() }
	region.push()
	defer { region.pop() }
	mut vm := new()
	limit := i64(region.used()) + 32768
	if _ := vm.with_arena_usage_limit(&region, limit, fn (mut vm VM) !Value {
		return vm.with_arena_usage_limit(vm.system.evaluation.region, i64(vm.system.evaluation.region.used()) + 4 * 1024 * 1024, fn (mut vm VM) !Value {
			nested_usage_bloat()
			return vm.eval('42')
		})
	}) {
		assert false
	} else {
		assert err is ArenaUsageLimitRequest
		if err is ArenaUsageLimitRequest {
			assert err.limit == limit
		}
	}
}

fn test_nested_private_arena_allocations_are_excluded_and_parent_need_not_be_current_at_poll() {
	mut outer := arena.new()
	defer { outer.free() }
	outer.push()
	defer { outer.pop() }
	mut vm := new()
	limit := i64(outer.used()) + 65536
	result := vm.with_arena_usage_limit(&outer, limit, fn (mut vm VM) !Value {
		parent := vm.system.evaluation
		mut child := arena.new()
		child.push()
		child_limit := i64(child.used()) + 4 * 1024 * 1024
		value := vm.with_arena_usage_limit(&child, child_limit, fn (mut vm VM) !Value {
			nested_usage_bloat()
			vm.check_entry_control()!
			return integer(42)
		}) or { panic(err) }
		assert voidptr(vm.system.evaluation) == voidptr(parent)
		assert child.used() > 1024 * 1024 && parent.region.used() < parent.limit
		child.pop()
		child.free()
		return value
	}) or { panic(err) }
	assert result.whole() == 42 && isnil(vm.system.evaluation)
}

fn test_mixed_cancellation_and_usage_controls_use_innermost_first_precedence() {
	for usage_inner in [false, true] {
		mut background := context.background()
		mut ctx, cancel := context.with_cancel(mut background)
		defer { cancel() }
		mut region := arena.new()
		region_ref := &region
		inner_work := fn [cancel] (mut vm VM) !Value {
			nested_usage_bloat()
			cancel()
			return vm.eval('42')
		}
		usage_work := fn [inner_work, region_ref] (mut vm VM) !Value {
			return vm.with_arena_usage_limit(region_ref, i64(region_ref.used()) + 65536, inner_work)
		}
		context_work := fn [mut ctx, inner_work] (mut vm VM) !Value {
			return vm.with_context(mut ctx, inner_work)
		}
		region.push()
		mut vm := new()
		if usage_inner {
			if _ := vm.with_context(mut ctx, usage_work) {
				assert false
			} else {
				assert err is ArenaUsageLimitRequest
			}
		} else {
			if _ := vm.with_arena_usage_limit(&region, i64(region.used()) + 65536, context_work) {
				assert false
			} else {
				assert err is CancellationRequest
			}
		}
		assert isnil(vm.system.evaluation) && vm.active.len == 0
		assert vm.eval('42') or { panic(err) }.whole() == 42
		region.pop()
		region.free()
	}
}

fn test_disabled_usage_scope_preserves_ancestor_checks_and_allocates_no_node() {
	mut region := arena.new()
	defer { region.free() }
	region.push()
	defer { region.pop() }
	mut vm := new()
	limit := i64(region.used()) + 65536
	if _ := vm.with_arena_usage_limit(&region, limit, fn (mut vm VM) !Value {
		parent := vm.system.evaluation
		nested_usage_bloat()
		return vm.with_arena_usage_limit(parent.region, 0, fn (mut vm VM) !Value {
			vm.define('disabled-work-ran', integer(1))!
			return integer(1)
		})
	}) {
		assert false
	} else {
		assert err is ArenaUsageLimitRequest
	}
	if _ := vm.lookup('disabled-work-ran') {
		assert false
	} else {
		assert err is EvalError
	}
	assert isnil(vm.system.evaluation)
}

fn test_saved_continuations_observe_current_usage_scope_not_expired_one() {
	mut region := arena.new()
	defer { region.free() }
	region.push()
	defer { region.pop() }
	mut vm := new()
	vm.with_arena_usage_limit(&region, i64(region.used()) + 65536, fn (mut vm VM) !Value {
		return vm.eval('(define usage-saved #f) (+ 40 (call/cc (lambda (k) (set! usage-saved k) 2)))')
	}) or { panic(err) }
	assert vm.call(vm.lookup('usage-saved') or { panic(err) }, [integer(3)]) or { panic(err) }.whole() == 43
	if _ := vm.with_arena_usage_limit(&region, i64(region.used()) + 65536, fn (mut vm VM) !Value {
		nested_usage_bloat()
		return vm.call(vm.lookup('usage-saved')!, [integer(4)])
	}) {
		assert false
	} else {
		assert err is ArenaUsageLimitRequest
	}
	assert vm.call(vm.lookup('usage-saved') or { panic(err) }, [integer(4)]) or { panic(err) }.whole() == 44
}

fn test_disabled_usage_scope_postcheck_and_canceled_parent_still_apply() {
	mut background := context.background()
	mut ctx, cancel := context.with_cancel(mut background)
	defer { cancel() }
	mut region := arena.new()
	defer { region.free() }
	region_ref := &region
	cancel_work := fn [cancel, region_ref] (mut vm VM) !Value {
		cancel()
		return vm.with_arena_usage_limit(region_ref, 0, fn (mut _vm VM) !Value {
			return failure('disabled work ignored canceled parent')
		})
	}
	region.push()
	defer { region.pop() }
	mut vm := new()
	if _ := vm.with_arena_usage_limit(&region, i64(region.used()) + 65536, fn (mut vm VM) !Value {
		parent := vm.system.evaluation
		return vm.with_arena_usage_limit(parent.region, 0, fn (mut vm VM) !Value {
			assert vm.system.evaluation.kind == .arena_usage && isnil(vm.system.evaluation.previous)
			nested_usage_bloat()
			return integer(42)
		})
	}) {
		assert false
	} else {
		assert err is ArenaUsageLimitRequest
	}
	if _ := vm.with_context(mut ctx, cancel_work) {
		assert false
	} else {
		assert err is CancellationRequest
	}
	assert isnil(vm.system.evaluation)
}

struct UsageHostFailure {
	Error
	token int
}

fn (failure &UsageHostFailure) msg() string { return 'original usage host failure' }

fn test_nested_usage_scope_preserves_original_error_exit_and_exact_parent_restoration() {
	for original in [IError(UsageHostFailure{ token: 73 }), IError(ExitRequest{ status: 7 })] {
		inner_work := fn [original] (mut _vm VM) !Value {
			nested_usage_bloat()
			return original
		}
		outer_work := fn [inner_work] (mut vm VM) !Value {
			parent := vm.system.evaluation
			if _ := vm.with_arena_usage_limit(parent.region, i64(parent.region.used()) + 128 * 1024, inner_work) {
				assert false
			} else {
				assert voidptr(vm.system.evaluation) == voidptr(parent)
				return err
			}
			return integer(0)
		}
		mut region := arena.new()
		region.push()
		mut vm := new()
		if _ := vm.with_arena_usage_limit(&region, i64(region.used()) + 65536, outer_work) {
			assert false
		} else {
			if original is ExitRequest {
				assert err is ExitRequest
				if err is ExitRequest {
					assert err.status == 7
				}
			} else {
				assert err is UsageHostFailure
				if err is UsageHostFailure {
					assert err.token == 73
				}
			}
		}
		assert isnil(vm.system.evaluation) && vm.active.len == 0
		region.pop()
		region.free()
	}
}

fn test_child_arena_limit_can_be_caught_before_free_without_canceling_live_parent() {
	mut outer := arena.new()
	defer { outer.free() }
	outer.push()
	defer { outer.pop() }
	mut vm := new()
	value := vm.with_arena_usage_limit(&outer, i64(outer.used()) + 65536, fn (mut vm VM) !Value {
		parent := vm.system.evaluation
		mut child := arena.new()
		child.push()
		if _ := vm.with_arena_usage_limit(&child, i64(child.used()) + 32768, fn (mut _vm VM) !Value {
			nested_usage_bloat()
			return integer(1)
		}) {
			assert false
		} else {
			assert err is ArenaUsageLimitRequest
		}
		assert voidptr(vm.system.evaluation) == voidptr(parent)
		child.pop()
		child.free()
		return vm.eval('42')
	}) or { panic(err) }
	assert value.whole() == 42 && isnil(vm.system.evaluation)
}
