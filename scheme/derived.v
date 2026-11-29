module scheme

import reader

fn (mut b Builder) case_form(nodes []reader.NodeId, tail bool, origin reader.NodeId) ! {
	check_arity('case', nodes.len - 1, 2, -1)!
	b.expression(nodes[1], false)
	mut ends := []int{}
	mut completed := false
	for index in 2 .. nodes.len {
		start := b.function.instructions.len
		next, receiver := b.case_clause(nodes, index, tail, origin) or {
			b.function.instructions.trim(start)
			b.fault_error(err, nodes[index])
			completed = true
			break
		}
		if next < 0 {
			completed = true
			break
		}
		ends << b.emit(.jump, 0, 0, origin)
		b.patch(next, b.function.instructions.len)
		if receiver { b.emit(.drop, 0, 0, origin) }
	}
	if !completed {
		b.emit(.drop, 0, 0, origin)
		b.constant(unspecified(), origin)
	}
	for end in ends { b.patch(end, b.function.instructions.len) }
}

fn (mut b Builder) case_clause(nodes []reader.NodeId, index int, tail bool, origin reader.NodeId) !(int, bool) {
	clause := b.code.nodes(nodes[index])!
	if clause.len < 2 { return failure('case clause needs datums and a body') }
	receiver := b.code.node(clause[1])!.kind == .symbol && b.keyword_name(clause[1])! == '=>'
	if receiver && clause.len != 3 { return failure('case => clause needs exactly one receiver') }
	head := b.code.node(clause[0])!
	if head.kind == .symbol && b.keyword_name(clause[0])! == 'else' {
		if index != nodes.len - 1 { return failure('case else must be last') }
		b.case_result(clause, receiver, tail, origin)
		return -1, false
	}
	ids := b.code.nodes(clause[0])!
	mut datums := []Value{cap: ids.len}
	for id in ids { datums << b.code.datum(id)! }
	constant := b.function.constants.len
	b.function.constants << literal_value(vector(datums))
	// The key stays on the operand stack across failed clauses. Matching uses
	// the VM's equivalence predicate, independent of any user binding of eqv?.
	// Preserve one key only for receiver clauses. Failed clauses discard the
	// duplicate at their jump target; ordinary case keeps its existing bytecode.
	if receiver { b.emit(.duplicate, 0, 0, origin) }
	next := b.emit(.case_match, 0, constant, origin)
	if !receiver {
		b.sequence(clause[1..], tail)
	} else {
		b.expression(clause[2], false)
		b.emit(.swap, 0, 0, origin)
		b.application(1, tail, origin)
	}
	return next, receiver
}

fn (mut b Builder) case_result(clause []reader.NodeId, receiver bool, tail bool, origin reader.NodeId) {
	if receiver {
		b.expression(clause[2], false)
		b.emit(.swap, 0, 0, origin)
		b.application(1, tail, origin)
	} else {
		b.emit(.drop, 0, 0, origin)
		b.sequence(clause[1..], tail)
	}
}

fn (mut b Builder) do_form(nodes []reader.NodeId, tail bool, origin reader.NodeId) ! {
	check_arity('do', nodes.len - 1, 2, -1)!
	bindings := b.code.nodes(nodes[1])!
	termination := b.code.nodes(nodes[2])!
	if termination.len == 0 { return failure('do needs a termination test') }
	mut names := []string{cap: bindings.len}
	mut initializers := []reader.NodeId{cap: bindings.len}
	mut steps := []reader.NodeId{cap: bindings.len}
	// Empty binding names carry effect-only steps in lowered for loops. They
	// need no initializer, parameter or slot; ordinary do allocates no index list.
	mut effects := []int{}
	mut seen := map[string]bool{}
	for binding in bindings {
		parts := b.code.nodes(binding)!
		if parts.len > 0 && b.code.node(parts[0])!.kind == .empty_list {
			if parts.len != 2 { return failure('effect-only do binding needs exactly one step') }
			effects << steps.len
			steps << parts[1]
			continue
		}
		if parts.len < 2 || parts.len > 3 {
			return failure('do binding needs a name, initializer, and optional step')
		}
		name := b.code.variable(parts[0])!
		if b.code.binding_key(name) in seen { return failure('duplicate do binding ${name}') }
		seen[b.code.binding_key(name)] = true
		names << name
		initializers << parts[1]
		steps << if parts.len == 3 { parts[2] } else { parts[0] }
	}
	// A private recursive procedure provides fresh binding locations whenever
	// an iteration escapes. Ordinary iterations reuse the VM's tail activation.
	// The empty internal identifier cannot collide with a source identifier.
	mut function := &Function{ code: b.code, params: names.len }
	mut scope := new_compile_scope(Scope{ parent: b.scope, function: function, return_boundary: .loop })
	function.slot_count = names.len
	loop_slot := scope.declare('')
	mut wrapper := Builder{ code: b.code, function: function, scope: scope, return_tail: b.return_tail && tail }
	loop_function := &Function{ code: b.code, params: names.len }
	mut loop_scope := new_compile_scope(Scope{ parent: scope, function: loop_function })
	for name in names { loop_scope.declare(name) }
	mut inner := Builder{ code: b.code, function: loop_function, scope: loop_scope, return_tail: b.return_tail && tail }
	inner.expression(termination[0], false)
	commands := inner.emit(.jump_false, 0, 0, origin)
	inner.sequence(termination[1..], true)
	inner.emit(.ret, 0, 0, origin)
	inner.patch(commands, loop_function.instructions.len)
	for command in nodes[3..] {
		inner.expression(command, false)
		inner.emit(.drop, 0, 0, command)
	}
	advance := loop_function.instructions.len
	inner.load('', origin)!
	// All step expressions read the old iteration's bindings before the tail
	// application installs their values together in the next activation.
	mut effect_index := 0
	for index, step in steps {
		inner.expression(step, false)
		if effect_index < effects.len && effects[effect_index] == index {
			inner.emit(.drop, 0, 0, step)
			effect_index++
		}
	}
	inner.application(names.len, true, origin)
	if scope.continue_used {
		// Only winding restoration pushes a value. A cold landing pad removes
		// it before the normal step sequence; ordinary iterations never reach it.
		landing := inner.emit(.drop, 0, 0, origin)
		inner.emit(.jump, advance, 0, origin)
		inner.emit(.ret, advance, landing, origin)
	} else {
		inner.emit(.ret, 0, 0, origin)
	}
	wrapper.make_closure(loop_function, origin)
	wrapper.emit(.define_local, 0, loop_slot, origin)
	wrapper.emit(.drop, 0, 0, origin)
	wrapper.emit(.local, 0, loop_slot, origin)
	for index in 0 .. names.len { wrapper.emit(.local, 0, index, origin) }
	for index in 0 .. names.len {
		wrapper.constant(unspecified(), origin)
		wrapper.emit(.define_local, 0, index, origin)
		wrapper.emit(.drop, 0, 0, origin)
	}
	wrapper.application(names.len, true, origin)
	wrapper.emit(.ret, 0, 0, origin)
	wrapper.prepend_exit_mark(scope)
	b.make_closure(function, origin)
	for initializer in initializers { b.expression(initializer, false) }
	b.application(names.len, tail, origin)
}
