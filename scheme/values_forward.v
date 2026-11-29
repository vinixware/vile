module scheme

// A tail values call can return its arguments directly to the private consumer
// bridge. No packet is published or retained. The existing apply loop handles
// the consumer, including values consumers, without adding V stack recursion.
@[direct_array_access]
fn (mut m Machine) forward_values_to_consumer(vm &VM, call_base int, argc int) bool {
	// Preserve the bridge instruction and its consumer application. Near a
	// positive limit, leave the original packet path and each denied boundary.
	if argc < 2 || (vm.options.max_steps > 0 && vm.options.max_steps - m.steps < 2)
		|| !isnil(vm.owner.bounded_files)
		|| (!isnil(vm.system) && !isnil(vm.system.evaluation))
		|| m.frames.len == 0 || m.base <= 0 { return false }
	$if vile_native ? {
		// Preserve the optional backend's admission and counter protocol.
		if !isnil(vm.native_execution_scope) { return false }
	}
	frame := m.frames[m.frames.len - 1]
	if voidptr(frame.function) != voidptr(&call_values_bridge_function)
		|| frame.ip != 3 || m.base != frame.base + 1 { return false }
	first := m.stack[call_base + 1]
	end := m.base + argc
	for i in 0 .. argc {
		container_store_validated(mut m.stack, m.base + i, m.stack[call_base + 1 + i])
	}
	for i in end .. m.stack.len { container_store_validated(mut m.stack, i, Value{}) }
	// Temporarily hide the remaining arguments from finish_call's truncation.
	// This private buffer and its capacity stay owned and rooted. finish_call
	// neither invokes callbacks nor grows the reserved stack/frame buffers.
	unsafe { m.stack.len = m.base }
	m.finish_call(first)
	unsafe { m.stack.len = end }
	// Account for the consumed bridge instruction. The next apply iteration
	// charges the consumer application exactly as the original bridge does.
	m.steps++
	m.origin = call_values_bridge_function.instructions[3].origin
	m.ip++
	return true
}
