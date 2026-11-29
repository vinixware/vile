module main

import scheme

fn public_cc_receiver(mut vm scheme.VM, args []scheme.Value) !scheme.Value {
	scheme.check_arity('receiver', args.len, 1, 1)!
	return vm.call(args[0], [scheme.integer(42)])
}

fn test_native_callbacks_preserve_scheme_nonlocal_control() {
	mut vm := scheme.new()
	mut after := [0]
	vm.register('jump-back', fn [mut after] (mut vm scheme.VM, args []scheme.Value) !scheme.Value {
		vm.call(args[0], [scheme.integer(42)]) or {
			if scheme.is_control_transfer(err) { return err }
			return error('unexpected ordinary callback error: ${err}')
		}
		after[0]++
		return scheme.integer(-1)
	}) or { panic(err) }
	value := vm.eval('(call/cc (lambda (k) (jump-back k)))') or { panic(err) }
	assert value.as_integer() or { panic(err) } == 42
	assert after[0] == 0
	vm.register('receiver', public_cc_receiver) or { panic(err) }
	call_cc := vm.lookup('call-with-current-continuation') or { panic(err) }
	receiver := vm.lookup('receiver') or { panic(err) }
	assert vm.call(call_cc, [receiver]) or { panic(err) }.as_integer() or { panic(err) } == 42
	assert vm.eval('(+ 20 22)') or { panic(err) }.as_integer() or { panic(err) } == 42
}

fn test_host_retained_continuation_owns_its_source_and_survives_gc() {
	mut vm := scheme.new()
	source := '(call/cc (lambda (k) k))'.clone()
	continuation := vm.eval(source) or { panic(err) }
	unsafe { source.free() }
	gc_collect()
	for n in 0 .. 20 {
		value := vm.call(continuation, [scheme.integer(n)]) or { panic(err) }
		assert value.as_integer() or { panic(err) } == n
	}
}
