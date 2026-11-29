module scheme

// A frame identifies one dynamic extent, even when callbacks happen to be
// identical. Persistent parent links are shared by continuation snapshots.
@[heap]
struct WindFrame {
	parent &WindFrame = unsafe { nil }
	depth  int
	before Value
	after  Value
}

struct WindRef {
	value &WindFrame = unsafe { nil }
}

struct WindBeforeEntry {}
struct WindBodyEntry {}
struct WindAfterEntry {}
struct WindTransferEntry {}

@[inline]
fn (mut m Machine) apply_wind_callback[T](mut vm VM) ! {
	$if vile_native ? {
		if !isnil(vm.native_execution_scope) {
			m.apply(mut vm, 0, false)!
			return
		}
	}
	// Reuse the ordinary closure entry without changing the dynamic extent or
	// bridge state. Bounded owners and controlled evaluation keep full entry.
	if isnil(vm.owner.bounded_files) && (isnil(vm.system) || isnil(vm.system.evaluation))
		&& m.enter_cached_closure[T](vm, 0, false) {
		return
	}
	m.apply(mut vm, 0, false)!
}

@[inline]
fn same_wind(a &WindFrame, b &WindFrame) bool {
	return voidptr(a) == voidptr(b)
}

fn wind_pointer(value Value) &WindFrame {
	return unsafe { &WindFrame(value.pointer()) }
}

fn (mut vm VM) install_wind_primitive() {
	function := &Function{
		code:         unsafe { nil }
		params:       3
		slot_count:   5
		instructions: [
			bridge_instruction(.wind_init, 0, 0),
			bridge_instruction(.wind_enter, 0, 0),
			bridge_instruction(.wind_leave, 0, 0),
			bridge_instruction(.wind_finish, 0, 0),
			bridge_instruction(.ret, 0, 0),
		]
	}
	vm.bind_global('dynamic-wind', procedure_value(&Procedure{ mode: .closure, name: 'dynamic-wind', owner: vm.owner, function: function }))
}

fn (mut m Machine) start_wind(mut vm VM) ! {
	for i in 0 .. 3 {
		if !m.env.slots[i].is_callable() {
			return failure('dynamic-wind needs three procedures')
		}
	}
	frame := &WindFrame{
		parent: m.wind
		depth:  if isnil(m.wind) { 1 } else { m.wind.depth + 1 }
		before: m.env.slots[0]
		after:  m.env.slots[2]
	}
	// Allocate the identity before invoking before: its saved continuations
	// must reuse this extent rather than construct another frame on resumption.
	m.env.slots[3] = payload_value(.wind_frame, frame)
	m.env.slots[0] = unspecified()
	m.env.slots[2] = unspecified()
	m.push(frame.before)
	m.apply_wind_callback[WindBeforeEntry](mut vm)!
}

fn (mut m Machine) enter_wind(mut vm VM) ! {
	m.pop_value()
	if m.env.escaped { m.detach_bridge() }
	frame := wind_pointer(m.env.slots[3])
	body := m.env.slots[1]
	m.env.slots[1] = unspecified()
	m.wind = frame
	m.push(body)
	m.apply_wind_callback[WindBodyEntry](mut vm)!
}

fn (mut m Machine) leave_wind(mut vm VM) ! {
	result := m.pop_value()
	// Result storage is private control state. A continuation saved in the
	// body or a previous after invocation must retain its own pending answer.
	if m.env.escaped { m.detach_bridge() }
	m.env.slots[4] = result
	frame := wind_pointer(m.env.slots[3])
	m.wind = frame.parent
	m.push(frame.after)
	m.apply_wind_callback[WindAfterEntry](mut vm)!
}

fn (mut m Machine) finish_wind() {
	m.pop_value()
	m.finish_call(m.env.slots[4])
}

fn (mut m Machine) start_wind_transfer(mut vm VM, target &Continuation, result Value, destination &WindFrame) ! {
	function := if isnil(vm.wind_transfer_function) { &wind_transfer_bridge_function } else { vm.wind_transfer_function }
	site := m.error_site()
	common := common_wind(m.wind, destination)
	common_depth := if isnil(common) { 0 } else { common.depth }
	exiting := if isnil(m.wind) { 0 } else { m.wind.depth - common_depth }
	entering := if isnil(destination) { 0 } else { destination.depth - common_depth }
	if !isnil(site.function) { m.reserve_buffer(vm, .bridge_sites, 1)! }
	m.reserve_buffer(vm, .stack, entering + 1)!
	mut scope := m.checked_activation_for(vm, function, unsafe { nil }, false)!
	scope.slots[0] = payload_value(.wind_plan, target)
	scope.slots[1] = result
	scope.slots[2] = payload_value(.wind_frame, destination)
	// The old continuation is abandoned. Keep only the destination and answer;
	// snapshots already own their stacks and protect captured environments.
	m.truncate(0)
	for i in 0 .. m.frames.len { container_store_validated(mut m.frames, i, CallFrame{}) }
	unsafe { m.frames.len = 0 }
	m.release_bridge_sites(-1)
	if !isnil(site.function) { m.bridge_sites << BridgeSite{site, 0} }
	vm.wind_transfer_function = function
	m.function = function
	m.env = scope
	m.base = 0
	m.ip = 0
	m.finished = false
	// Push inner-to-outer, then consume from the other end. Progress lives in
	// this invocation's operand stack, so capture preserves it by value without
	// copying or mutating a shared cursor. Preparing and traversing is O(depth),
	// with no separate path array or per-callback transition allocation.
	mut cursor := WindRef{destination}
	for !same_wind(cursor.value, common) {
		m.push(payload_value(.wind_frame, cursor.value))
		cursor = WindRef{cursor.value.parent}
	}
	m.push(integer(exiting))
}

fn common_wind(a &WindFrame, b &WindFrame) &WindFrame {
	mut left := WindRef{a}
	mut right := WindRef{b}
	for !same_wind(left.value, right.value) {
		if isnil(left.value) || isnil(right.value) {
			return unsafe { nil }
		} else if left.value.depth >= right.value.depth {
			left = WindRef{left.value.parent}
		} else {
			right = WindRef{right.value.parent}
		}
	}
	return left.value
}

fn (mut m Machine) step_wind_transfer(mut vm VM) ! {
	target := unsafe { &Continuation(m.env.slots[0].pointer()) }
	result := m.env.slots[1]
	context := vm.continuation_target(target.context)
	// Native reentry is an entry boundary: leave this entry's extents before
	// propagating to its active parent, which then winds its own Scheme stack.
	destination := if context != 0 && context != m.context {
		unsafe { &WindFrame(nil) }
	} else {
		target.wind
	}
	// A saved continuation in a winder may later resume in another host entry.
	// Rebuild only if its destination's active-parent status has changed.
	if !same_wind(destination, wind_pointer(m.env.slots[2])) {
		m.start_wind_transfer(mut vm, target, result, destination)!
		return
	}
	exiting := int(m.stack.last().whole())
	if exiting == 0 && m.stack.len == 1 && (context == 0 || context == m.context) {
		m.reserve_restore_buffers(vm, target)!
	}
	m.pop_value()
	// Different host entries can inherit different parameter bases even when
	// both wind chains end at nil. Switch bases after source exit callbacks and
	// before destination entry callbacks, which must observe the target base.
	if exiting == 0 && isnil(m.wind) && (context == 0 || context == m.context) {
		m.parameter_base = target.parameter_base
		m.parameters = target.parameter_base
	}
	if exiting == 0 && m.stack.len == 0 {
		if context != 0 && context != m.context {
			return ContinuationTransfer{ continuation: target, result: result }
		}
		m.restore(target, result)
		return
	}
	if exiting > 0 {
		frame := m.wind
		m.wind = frame.parent
		if frame.after.tag == .port_operation {
			custom_port_lease(frame.after).release(m.context)
			m.push(integer(exiting - 1))
			m.ip = 0
			return
		}
		if frame.after.tag == .parameter_context {
			m.parameters = parameter_binding_pointer(frame.after)
			m.push(integer(exiting - 1))
			m.ip = 0
			return
		}
		m.push(integer(exiting - 1))
		m.push(nil_value())
		m.push(frame.after)
	} else {
		marker := m.pop_value()
		frame := wind_pointer(marker)
		if frame.before.tag == .port_operation {
			custom_port_lease(frame.before).enter(m.context)!
			m.wind = frame
			m.push(integer(0))
			m.ip = 0
			return
		}
		if frame.before.tag == .parameter_context {
			m.parameters = parameter_binding_pointer(frame.before)
			m.wind = frame
			m.push(integer(0))
			m.ip = 0
			return
		}
		// Before runs outside the new extent. The operand marker is captured
		// with its callback, without mutating a shared transition cursor.
		m.push(integer(0))
		m.push(marker)
		m.push(frame.before)
	}
	m.apply_wind_callback[WindTransferEntry](mut vm)!
}

fn (mut m Machine) resume_wind_transfer() {
	m.pop_value()
	marker := m.pop_value()
	if marker.tag == .wind_frame { m.wind = wind_pointer(marker) }
}
