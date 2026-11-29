module scheme

import reader

fn (b &Builder) loop_scope(name string) !&Scope {
	mut cursor := ScopeRef{b.scope}
	for !isnil(cursor.value) {
		match cursor.value.return_boundary {
			.loop { return cursor.value }
			.function { return failure('${name} cannot cross a procedure boundary') }
			.deferred { return failure('${name} cannot cross a delayed expression') }
			.none {}
		}
		cursor = ScopeRef{cursor.value.parent}
	}
	return failure('${name} is only valid inside a loop')
}

fn (mut b Builder) break_form(arguments []reader.NodeId, origin reader.NodeId) ! {
	check_arity('break', arguments.len, 0, 0)!
	mut target := b.loop_scope('break')!
	reserve_loop_exit(mut target)!
	// The loop wrapper owns this state for the whole loop, rather than adding
	// marker slots or instructions to each iteration's activation.
	b.constant(unspecified(), origin)
	b.emit(.early_return, b.binding_depth(target.function)!, target.exit_slot, origin)
}

fn reserve_loop_exit(mut target Scope) ! {
	if target.exit_slot < 0 {
		if target.function.slot_count > 2147483647 - exit_state_slots {
			return failure('loop exit state exceeds the local slot range')
		}
		target.exit_slot = i32(target.function.slot_count)
		target.function.slot_count += exit_state_slots
	}
}

fn (mut b Builder) continue_form(arguments []reader.NodeId, origin reader.NodeId) ! {
	check_arity('continue', arguments.len, 0, 0)!
	mut target := b.loop_scope('continue')!
	reserve_loop_exit(mut target)!
	if target.exit_slot != target.function.params + 1 {
		return failure('invalid private loop exit layout')
	}
	target.continue_used = true
	depth := b.binding_depth(target.function)!
	if depth < 1 { return failure('continue is outside the iteration body') }
	// Capture the wrapper too, preserving every helper and the current
	// iteration environment on the path to it, including zero-slot scopes.
	b.emit(.loop_continue, depth, target.exit_slot, origin)
}

@[direct_array_access]
fn (mut m Machine) continue_loop(mut vm VM, depth int, slot int) ! {
	iteration := m.env.ancestor(depth - 1)
	target := iteration.parent
	count := int(target.slots[slot].whole())
	base := int(target.slots[slot + 1].whole())
	if u64(target.slots[slot + 5].whole()) != m.logical_context || count > m.frames.len {
		return failure('continue target is outside the active invocation')
	}
	function := target.slots[slot - 1].procedure_pointer().function
	resume := function.instructions.last()
	wind := wind_pointer(target.slots[slot + 2])
	parameters := parameter_binding_pointer(target.slots[slot + 3])
	parameter_base := parameter_binding_pointer(target.slots[slot + 4])
	if same_wind(m.wind, wind) || m.parameter_only_exit(wind) {
		m.release_loop_scopes(iteration)
		for i in count .. m.frames.len { container_store_validated(mut m.frames, i, CallFrame{}) }
		unsafe { m.frames.len = count }
		m.release_bridge_sites(count)
		m.truncate(base)
		m.env = iteration
		m.function = function
		m.ip = int(resume.a)
		m.base = base
		m.parameters = parameters
		m.parameter_base = parameter_base
		m.wind = wind
		return
	}
	// A winding callback may retain and replay this transfer. Its immutable
	// destination keeps the current iteration and discards partial step args.
	escape_environment(iteration)
	for i in 0 .. count { escape_environment(m.frames[i].env) }
	mut sites := m.bridge_sites.len
	for sites > 0 && m.bridge_sites[sites - 1].depth > count { sites-- }
	destination := &Continuation{
		owner:          vm.owner
		context:        m.logical_context
		wind:           wind
		function:       function
		env:            iteration
		ip:             int(resume.b)
		base:           base
		origin:         m.origin
		stack:          copy_values(m.stack, 0, base)
		frames:         copy_container_range(m.frames, 0, count)
		bridge_sites:   copy_container_range(m.bridge_sites, 0, sites)
		parameters:     parameters
		parameter_base: parameter_base
	}
	if !m.transfer(mut vm, destination, unspecified())! {
		return ContinuationTransfer{ continuation: destination, result: unspecified() }
	}
}
