module scheme

// Only bytecode indexes are retained. A recognized function owns this small
// sidecar in its original compilation domain, never in a caller's borrowed arena.
struct IntegerTailPlan {
	recurrence int
	on_true bool
}

fn integer_tail_operand_shape(ins Instruction) bool {
	return ins.op in [.constant, .local, .global, .global_reference]
}

fn integer_tail_expression_shape(function &Function, pc int) bool {
	if pc < 0 || pc + 3 >= function.instructions.len { return false }
	instructions := function.instructions
	return instructions[pc].op in [.global, .global_reference]
		&& integer_tail_operand_shape(instructions[pc + 1])
		&& integer_tail_operand_shape(instructions[pc + 2])
		&& instructions[pc + 3].op == .call && instructions[pc + 3].a == 2
}

// A syntactic call can target cons or an arbitrary user procedure. Do not
// allocate a loop plan for an operator already known to be unsupported: that
// would repeat a rejected fast-path probe on every ordinary tail iteration.
// Runtime guards still read the live operators; this is admission, not binding
// specialization. Unresolved operators keep the original VM path.
fn (function &Function) integer_tail_initial_operator(vm &VM, pc int, comparison bool) bool {
	ins := function.instructions[pc]
	slot := function.global_slots[int(ins.a)]
	if slot < 0 { return false }
	value := vm.globals[slot]
	if value.tag != .procedure { return false }
	p := value.procedure_pointer()
	if p.mode != .primitive || !isnil(p.env) || voidptr(p.owner) != voidptr(vm.owner) { return false }
	return if comparison {
		p.primitive in [.num_eq, .less, .greater, .less_equal, .greater_equal]
	} else {
		p.primitive in [.add, .subtract, .multiply]
	}
}

fn (mut function Function) prepare_integer_tail_loop() {
	if !isnil(function.integer_tail) || function.params != 2 || function.slot_count != 2 || function.rest
		|| !isnil(function.star) || function.goops_next_slot >= 0 || function.goops_needs_next
		|| isnil(function.code) || function.code.allocation_owner != v_arena_current()
		|| function.instructions.len < 15 { return }
	// Bounded compilation and execution keep their complete allocation protocol.
	if isnil(function.code.compiler_vm) { return }
	vm := unsafe { &VM(function.code.compiler_vm) }
	if !isnil(vm.owner.bounded_files) { return }
	if !integer_tail_expression_shape(function, 0) || function.instructions[4].op != .jump_false { return }
	if !function.integer_tail_initial_operator(vm, 0, true) { return }
	for arm in 0 .. 2 {
		recurrence := if arm == 0 { 5 } else { int(function.instructions[4].a) }
		if recurrence < 5 || recurrence + 9 >= function.instructions.len { continue }
		self := function.instructions[recurrence]
		last := function.instructions[recurrence + 9]
		if self.op !in [.global, .global_reference, .local] || last.op != .tail_call || last.a != 2
			|| !integer_tail_expression_shape(function, recurrence + 1)
			|| !integer_tail_expression_shape(function, recurrence + 5) { continue }
		if !function.integer_tail_initial_operator(vm, recurrence + 1, false)
			|| !function.integer_tail_initial_operator(vm, recurrence + 5, false) { continue }
		function.integer_tail = &IntegerTailPlan{recurrence, recurrence == 5}
		return
	}
}

// Unresolved bindings and uninitialized/noninteger operands retain normal VM
// resolution and diagnostics. In particular, a deferred global_reference is
// accepted by compile-time shape matching but declined here until the existing
// resolver patches that instruction to a stable global. Cross-namespace and
// hygienic fallbacks remain on the VM. No temporary array or retained handle.
@[inline]
fn (m &Machine) integer_tail_load(vm &VM, pc int) Value {
	ins := m.function.instructions[pc]
	return match ins.op {
		.constant { m.function.constants[int(ins.a)] }
		.local { m.env.ancestor(int(ins.a)).slots[int(ins.b)] }
		.global {
			slot := m.function.global_slots[int(ins.a)]
			if slot < 0 { return unspecified() }
			vm.globals[slot]
		}
		else { unspecified() }
	}
}

struct IntegerTailOperand {
	slot int = -1
	value i64
}

@[inline]
fn (operand IntegerTailOperand) get(a i64, b i64) i64 {
	return if operand.slot == 0 { a } else if operand.slot == 1 { b } else { operand.value }
}

@[inline]
fn integer_tail_condition(p Primitive, a i64, b i64) bool {
	return match p {
		.num_eq { a == b }
		.less { a < b }
		.greater { a > b }
		.less_equal { a <= b }
		.greater_equal { a >= b }
		else { false }
	}
}

// Enter at the existing PlainMachineLoop closure-entry transition, before its
// first opcode is fetched or charged. Single-step and controlled loops do not
// enter here. Each complete iteration keeps all19 original virtual charges.
// All other loads are guarded once: a complete recurrence has no callbacks,
// allocation, publication or mutation of any captured/global binding.
// Keep its validation and temporaries outside the ordinary dispatcher, as for
// other complete handlers, instead of enlarging the per-instruction hot path.
@[noinline]
fn (mut m Machine) fuse_integer_tail_loop(vm &VM) bool {
	$if vile_native ? {
		if !isnil(vm.native_execution_scope) { return false }
	}
	if !isnil(vm.owner.bounded_files) || isnil(m.env) || m.env.escaped || m.env.tail_parent
		|| m.stack.len != m.base || m.env.slots.len != 2
		|| m.goops_pending_next.tag != .unspecified { return false }
	plan := m.function.integer_tail
	self := m.integer_tail_load(vm, plan.recurrence)
	if self.tag != .procedure { return false }
	p := self.procedure_pointer()
	if p.mode != .closure || voidptr(p.owner) != voidptr(vm.owner)
		|| voidptr(p.function) != voidptr(m.function)
		|| voidptr(p.env) != voidptr(m.env.parent) || voidptr(p.env) == voidptr(m.env) { return false }
	mut operations := [3]Primitive{}
	mut operands := [6]IntegerTailOperand{}
	for i in 0 .. 3 {
		pc := if i == 0 { 0 } else { plan.recurrence + 1 + (i - 1) * 4 }
		operator := m.integer_tail_load(vm, pc)
		if operator.tag != .procedure { return false }
		primitive := operator.procedure_pointer()
		if primitive.mode != .primitive || !isnil(primitive.env)
			|| voidptr(primitive.owner) != voidptr(vm.owner) { return false }
		if i == 0 {
			if primitive.primitive !in [.num_eq, .less, .greater, .less_equal, .greater_equal] { return false }
		} else if primitive.primitive !in [.add, .subtract, .multiply] { return false }
		operations[i] = primitive.primitive
		for j in 0 .. 2 {
			ins := m.function.instructions[pc + 1 + j]
			value := m.integer_tail_load(vm, pc + 1 + j)
			if value.tag != .integer { return false }
			operands[i * 2 + j] = IntegerTailOperand{
				slot: if ins.op == .local && ins.a == 0 { int(ins.b) } else { -1 }
				value: value.whole()
			}
		}
	}
	a, b := m.env.slots[0], m.env.slots[1]
	if a.tag != .integer || b.tag != .integer { return false }
	mut state := IntegerTailKernelState{left: a.whole(), right: b.whole(), steps: m.steps}
	match operations[1] {
		.add { integer_tail_choose_right[IntegerTailAdd](operations[2], mut state,
			operations[0], unsafe { &operands }, plan.on_true, vm.options.max_steps) }
		.subtract { integer_tail_choose_right[IntegerTailSubtract](operations[2], mut state,
			operations[0], unsafe { &operands }, plan.on_true, vm.options.max_steps) }
		.multiply { integer_tail_choose_right[IntegerTailMultiply](operations[2], mut state,
			operations[0], unsafe { &operands }, plan.on_true, vm.options.max_steps) }
		else { return false }
	}
	// No callbacks, allocation or escaped locations can observe this prefix.
	// Publish its final parameters and charges once; an incomplete next
	// iteration retains the original VM path and its precise error location.
	if state.advanced {
		m.env.slots[0] = integer(state.left)
		m.env.slots[1] = integer(state.right)
		m.steps = state.steps
		m.origin = m.function.instructions[plan.recurrence + 9].origin
		m.ip = 0
	}
	return state.advanced
}
