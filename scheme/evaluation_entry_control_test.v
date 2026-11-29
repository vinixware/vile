module scheme

import context

@[heap]
struct EvaluationEntryProbe {
mut:
	calls int
}

fn test_canceled_scope_rejects_new_native_call_before_side_effects() {
	mut background := context.background()
	mut ctx, cancel := context.with_cancel(mut background)
	defer { cancel() }
	mut probe := &EvaluationEntryProbe{}
	mut vm := new()
	vm.define('touched', integer(0)) or { panic(err) }
	vm.register('touch-native', fn [mut probe] (mut vm VM, _args []Value) !Value {
		probe.calls++
		vm.define('touched', integer(1))!
		return integer(99)
	}) or { panic(err) }
	if _ := vm.with_context(mut ctx, fn [cancel] (mut vm VM) !Value {
		cancel()
		return vm.call(vm.lookup('touch-native')!, [])
	}) {
		assert false
	} else {
		assert err is CancellationRequest, err.msg()
	}
	assert probe.calls == 0
	assert vm.lookup('touched') or { panic(err) }.whole() == 0
	assert isnil(vm.system.evaluation) && vm.active.len == 0
}

fn canceled_execution_entry(mut vm VM, mode int) !Value {
	return match mode {
		0 { vm.call(vm.lookup('touch-native')!, [])! }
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

fn test_canceled_public_entries_precede_parsing_files_and_argument_validation() {
	for mode in 0 .. 9 {
		for native_reentry in [false, true] {
			mut background := context.background()
			mut ctx, cancel := context.with_cancel(mut background)
			defer { cancel() }
			mut probe := &EvaluationEntryProbe{}
			mut vm := new()
			vm.register('touch-native', fn [mut probe] (mut _vm VM, _args []Value) !Value {
				probe.calls++
				return integer(99)
			}) or { panic(err) }
			vm.register('canceled-reentry', fn [cancel, mode] (mut vm VM, _args []Value) !Value {
				cancel()
				return canceled_execution_entry(mut vm, mode)
			}) or { panic(err) }
			if _ := vm.with_context(mut ctx, fn [cancel, mode, native_reentry] (mut vm VM) !Value {
				if native_reentry { return vm.eval('(canceled-reentry)') }
				cancel()
				// Host management and private resource cleanup must remain usable.
				vm.define('managed-after-cancel', integer(42))!
				port := vm.open_output_string()!
				vm.close_output_port(port)!
				assert vm.lookup('managed-after-cancel')!.whole() == 42
				return canceled_execution_entry(mut vm, mode)
			}) {
				assert false, '${mode}/${native_reentry}'
			} else {
				assert err is CancellationRequest, '${mode}/${native_reentry}: ${err.msg()}'
			}
			assert probe.calls == 0
			assert isnil(vm.system.evaluation) && vm.active.len == 0
			assert vm.eval('42') or { panic(err) }.whole() == 42
		}
	}
}
