module scheme

import reader

const goops_equal_bridge_code = [
	Instruction{ op: .goops_equal_init, origin: reader.no_node }
	Instruction{ op: .goops_equal_step, origin: reader.no_node }
	Instruction{ op: .goops_equal_resume, origin: reader.no_node }
	Instruction{ op: .jump, a: 1, origin: reader.no_node }
]!

const goops_equal_bridge = Function{
	code:         unsafe { nil }
	params:       3
	slot_count:   4
	instructions: unsafe { static_bridge_instructions(&goops_equal_bridge_code[0], goops_equal_bridge_code.len) }
}

fn (mut m Machine) start_goops_equal() {
	m.env.slots[3] = payload_value(.goops_equal_cursor, &ComparisonCursor{})
}

fn (mut m Machine) step_goops_equal(mut vm VM) ! {
	mut cursor := unsafe { &ComparisonCursor(m.env.slots[3].pointer()) }
	result := cursor.compare(m.env.slots[0], m.env.slots[1], true)
	if result.leaf.a.tag == .unspecified
		|| voidptr(vm.goops_class_for(result.leaf.a)!) != voidptr(vm.goops_class_for(result.leaf.b)!) {
		cursor.release()
		m.finish_call(boolean(result.equal))
		return
	}
	m.push(m.env.slots[2])
	m.push(result.leaf.a)
	m.push(result.leaf.b)
	m.apply(mut vm, 2, false)!
}

fn (mut m Machine) resume_goops_equal() {
	mut cursor := unsafe { &ComparisonCursor(m.env.slots[3].pointer()) }
	if !m.pop_value().is_true() {
		if !m.env.escaped { cursor.release() }
		m.finish_call(boolean(false))
		return
	}
	if m.env.escaped {
		mut scope := m.detach_bridge()
		scope.slots[3] = payload_value(.goops_equal_cursor, &ComparisonCursor{
			pending: cursor.pending.clone()
			seen: ComparedPairs{ keys: cursor.seen.keys.clone(), used: cursor.seen.used }
		})
	}
	// Two identical immediates resume the walk at its saved position.
	m.env.slots[0] = unspecified()
	m.env.slots[1] = unspecified()
}
