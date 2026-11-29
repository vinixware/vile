module scheme

import reader

// Closing a transferred resource owns its final release even if flushing
// fails. Only the error path allocates this queue; ordinary dispatch is unchanged.
// No nested VM.call is needed to execute a Scheme closer.
@[heap]
struct CustomCloseFailure {
	original      IError
	leases        []&CustomPortLease
	exit_recovery &Continuation = unsafe { nil }
mut:
	index     int
	in_flight bool
}

const custom_close_failure_bridge_code = [
	Instruction{ op: .port_error_close_step, origin: reader.no_node }
	Instruction{ op: .port_error_close_collect, origin: reader.no_node }
	Instruction{ op: .jump, a: 0, origin: reader.no_node }
]!

const custom_close_failure_bridge = Function{
	code:         unsafe { nil }
	params:       1
	slot_count:   1
	instructions: unsafe { static_bridge_instructions(&custom_close_failure_bridge_code[0], custom_close_failure_bridge_code.len) }
}

fn (mut m Machine) begin_custom_close_failure(owner &Owner, err IError) bool {
	mut leases := []&CustomPortLease{}
	mut cursor := WindRef{m.wind}
	for !isnil(cursor.value) {
		frame := cursor.value
		if frame.after.tag == .port_operation {
			lease := custom_port_lease(frame.after)
			resource := lease.resource
			if lease.closing && !lease.close_attempted && !isnil(resource.output_adapter)
				&& (isnil(resource.duplex) || resource.closed)
				&& resource.close.is_callable() && voidptr(resource.active) == voidptr(lease)
				&& resource.active_context == m.context {
				leases << lease
			}
		}
		cursor = WindRef{frame.parent}
	}
	if leases.len == 0 { return false }
	original := m.located(err)
	// The failure bridge abandons call frames. Preserve the committed exit's
	// collector before doing so, including when its optional closer captures.
	state := &CustomCloseFailure{ original: original, leases: leases, exit_recovery: m.process_exit_cleanup_recovery(owner) }
	// Failed code cannot run again by falling through from cleanup. Captured
	// activations already own their snapshots and remain independently usable.
	m.truncate(0)
	for i in 0 .. m.frames.len { container_store_validated(mut m.frames, i, CallFrame{}) }
	unsafe { m.frames.len = 0 }
	m.release_bridge_sites(-1)
	m.env = &Environment{ slots: [payload_value(.port_operation, state)] }
	m.function = &custom_close_failure_bridge
	m.ip = 0
	m.base = 0
	m.origin = reader.no_node
	m.finished = false
	m.parameters = m.parameter_base
	m.close_failure = state
	return true
}

fn (mut m Machine) step_custom_close_failure(mut vm VM) ! {
	mut state := unsafe { &CustomCloseFailure(m.env.slots[0].pointer()) }
	m.close_failure = state
	for state.index < state.leases.len {
		mut lease := state.leases[state.index]
		if lease.close_attempted {
			state.index++
			continue
		}
		lease.close_attempted = true
		if !claim_custom_combined_close(lease) {
			state.index++
			continue
		}
		state.in_flight = true
		m.push(lease.resource.close)
		m.apply(mut vm, 0, false)!
		return
	}
	return state.original
}

fn (mut m Machine) collect_custom_close_failure() {
	m.pop_value()
	mut state := unsafe { &CustomCloseFailure(m.env.slots[0].pointer()) }
	if m.env.escaped {
		mut scope := m.detach_bridge()
		state = &CustomCloseFailure{ ...state, leases: unsafe { state.leases } }
		scope.slots[0] = payload_value(.port_operation, state)
	}
	state.in_flight = false
	state.index++
	m.close_failure = state
}
