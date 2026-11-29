module main

import scheme

pub struct HostContext {
mut:
	signal chan int
	reason string
}

pub fn (mut ctx HostContext) done() chan int { return ctx.signal }

pub fn (mut ctx HostContext) err() IError { return error(ctx.reason) }

fn test_external_custom_context_adapter_borrows_the_original_host_object() {
	mut ctx := &HostContext{ reason: 'old host reason' }
	mut vm := scheme.new()
	vm.register('stop-host', fn [mut ctx] (mut _vm scheme.VM, _args []scheme.Value) !scheme.Value {
		ctx.reason = 'new host reason'
		ctx.signal.close()
		return scheme.unspecified()
	}) or { panic(err) }
	if _ := vm.with_context(mut ctx, fn (mut vm scheme.VM) !scheme.Value {
		return vm.eval('(stop-host) 99')
	}) {
		assert false
	} else {
		assert err is scheme.CancellationRequest
		assert scheme.is_control_transfer(err)
		assert err.msg() == 'evaluation canceled: new host reason'
	}
	assert ctx.reason == 'new host reason'
	assert vm.eval('42') or { panic(err) }.as_integer() or { panic(err) } == 42
}
