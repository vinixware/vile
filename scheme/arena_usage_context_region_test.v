module scheme

import arena
import context

struct UsageStaticContext {
	signal chan int
mut:
	done_queries int
	err_queries  int
	reason       string
}

fn (mut ctx UsageStaticContext) done() chan int {
	ctx.done_queries++
	return ctx.signal
}

fn (mut ctx UsageStaticContext) err() IError {
	ctx.err_queries++
	return error(ctx.reason)
}

fn usage_static_context_work(mut vm VM) !Value { return vm.eval('42') }

fn test_static_context_adapters_survive_256_freed_vm_regions_without_closure_prewarm() {
	// This file creates no capturing V callbacks and never initializes their
	// global registry. The context adapter itself must likewise use no closure.
	mut custom := UsageStaticContext{ reason: 'live reason after repeated scopes' }
	mut background := context.background()
	for _ in 0 .. 256 {
		mut region := arena.new()
		region.push()
		mut vm := new()
		assert vm.with_context(mut custom, usage_static_context_work) or { panic(err) }.whole() == 42
		assert vm.with_context(mut background, usage_static_context_work) or { panic(err) }.whole() == 42
		assert isnil(vm.system.evaluation) && vm.active.len == 0
		region.pop()
		region.reset()
		assert region.used() == 0
		region.free()
	}
	assert custom.done_queries == 256 && custom.err_queries == 0
	custom.reason = 'current mutable reason'
	mut signal := custom.signal
	signal.close()
	mut region := arena.new()
	region.push()
	mut vm := new()
	if _ := vm.with_context(mut custom, usage_static_context_work) {
		assert false
	} else {
		assert err is CancellationRequest
		assert err.msg().contains('current mutable reason')
	}
	assert custom.err_queries == 1 && isnil(vm.system.evaluation)
	region.pop()
	region.free()
	// Construct the standard canceled interface in host storage after the
	// unseeded static-loop proof. Its error dispatch must preserve the interface.
	mut canceled, cancel := context.with_cancel(mut background)
	defer { cancel() }
	cancel()
	for _ in 0 .. 64 {
		mut canceled_region := arena.new()
		canceled_region.push()
		mut canceled_vm := new()
		if _ := canceled_vm.with_context(mut canceled, usage_static_context_work) {
			assert false
		} else {
			assert err is CancellationRequest
			assert err.msg().contains('context canceled')
		}
		assert isnil(canceled_vm.system.evaluation)
		canceled_region.pop()
		canceled_region.free()
	}
}
