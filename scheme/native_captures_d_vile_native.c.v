module scheme

import math

// These are borrowed only during inspection or a synchronous native entry.
// Plans retain lexical selectors and alias indices, never these environments.
struct NativeCaptureCell {
	env &Environment = unsafe { nil }
	slot int
}

fn native_capture_cell(p &Procedure, depth int, slot int) ?NativeCaptureCell {
	mut cursor := EnvironmentRef{value: p.env}
	for _ in 1 .. depth {
		if isnil(cursor.value) { return none }
		cursor = EnvironmentRef{value: cursor.value.parent}
	}
	if isnil(cursor.value) || slot < 0 || slot >= cursor.value.slots.len { return none }
	return NativeCaptureCell{env: cursor.value, slot: slot}
}

fn native_capture_layout(mut vm VM, graph NativeGraph) ![]NativeCapture {
	mut captures := []NativeCapture{}
	mut cells := []NativeCaptureCell{}
	for ni, node in graph.nodes {
		f := node.function
		depths := native_stack_depths(f)!
		for pc, ins in f.instructions {
			if depths[pc] < 0 { continue }
			if ins.op in [.global, .global_reference] {
				slot := native_global_slot(mut vm, f, ins)!
				value := if slot >= 0 { vm.globals[slot] } else { vm.pristine_standard(-slot - 2) }
				if value.tag != .procedure {
					captures << NativeCapture{node: ni, slot: slot, pc: pc, alias: captures.len}
					cells << NativeCaptureCell{}
				}
			} else if ins.op in [.local, .assign_local] && ins.a > 0 {
				cell := native_capture_cell(node.procedure.procedure_pointer(), int(ins.a), int(ins.b)) or {
					return error('missing native capture cell')
				}
				value := cell.env.slots[cell.slot]
				target := if value.tag == .procedure { native_procedure_target(graph, ni, value) } else { -1 }
				if value.tag == .procedure && target < 0 { return error('missing native captured procedure') }
				mut alias := captures.len
				if graph.writes_captures {
					for i, previous in cells {
						if voidptr(previous.env) == voidptr(cell.env) && previous.slot == cell.slot {
							alias = captures[i].alias
							break
						}
					}
				}
				captures << NativeCapture{node: ni, depth: int(ins.a), slot: int(ins.b), target: target, alias: alias}
				cells << cell
				if ins.op == .assign_local { captures[alias].written = true }
			}
		}
	}
	if captures.len != graph.captures { return error('inconsistent native capture layout') }
	// Read-only providers may stop sharing a cell on a later entry. Unlike
	// writable aliases, that partition is intentionally not guarded, so merge
	// read-only loads only when their lexical selector itself is identical.
	for i, capture in captures {
		if capture.depth == 0 || captures[capture.alias].written { continue }
		mut alias := i
		for j in 0 .. i {
			previous := captures[j]
			if previous.node == capture.node && previous.depth == capture.depth && previous.slot == capture.slot {
				alias = previous.alias
				break
			}
		}
		captures[i] = NativeCapture{...capture, alias: alias}
	}
	return captures
}

fn native_capture_entry_worthwhile(graph NativeGraph, captures []NativeCapture) bool {
	// Alias checks, refreshing captures and committing them cost more than a
	// tiny straight-line mutator. Keep those roots on the VM path; the same
	// helper remains eligible inside a larger native graph or a loop.
	if !graph.writes_captures || graph.nodes.len > 1 || graph.instructions > 8 + 2 * captures.len {
		return true
	}
	for capture in captures { if capture.target >= 0 { return true } }
	for pc, instruction in graph.nodes[0].function.instructions {
		if instruction.op in [.jump, .jump_false, .and_jump, .or_jump] && instruction.a <= pc { return true }
	}
	return false
}

// Validate the alias partition involving writable cells on every entry. Two
// read-only cells may change aliasing freely; either aliasing a writable cell
// unexpectedly, or ceasing to alias its canonical cell, requires VM execution.
fn (mut scope NativeScope) prepare_capture_writes(plan &NativePlan, providers &Value) bool {
	for i in plan.capture_writes {
		selector := plan.captures[i]
		p := unsafe { providers[selector.node] }.procedure_pointer()
		cell := native_capture_cell(p, selector.depth, selector.slot) or { return false }
		// Written indices enumerate the validated layout (at most 1024 cells).
		unsafe { scope.capture_cells[i] = cell }
		value := cell.env.slots[selector.slot]
		if value.tag !in [.integer, .real, .boolean, .nil, .unspecified] { return false }
	}
	for selector in plan.captures {
		if selector.depth == 0 { continue }
		p := unsafe { providers[selector.node] }.procedure_pointer()
		cell := native_capture_cell(p, selector.depth, selector.slot) or { return false }
		for i in plan.capture_writes {
			canonical := unsafe { scope.capture_cells[i] }
			aliases := voidptr(cell.env) == voidptr(canonical.env) && cell.slot == canonical.slot
			if aliases != (selector.alias == i) { return false }
		}
	}
	return true
}

fn (scope &NativeScope) capture_writes_valid() bool {
	if isnil(scope.capture_plan) { return true }
	for i in scope.capture_plan.capture_writes {
		x := scope.capture_values[i]
		if x.k !in [i64(1), i64(2), i64(3), i64(5), i64(7)] || (x.k == 3 && x.x != 0) { return false }
	}
	return true
}

fn (mut scope NativeScope) commit_capture_writes() {
	if isnil(scope.capture_plan) { return }
	// Every value was validated before the first publication. Scalars retain no
	// heap/arena references, so the existing validated store cannot fail midway.
	for i in scope.capture_plan.capture_writes {
		x := scope.capture_values[i]
		value := match x.k {
			1 { integer(x.x) }
			2 { boolean(x.x != 0) }
			3 { nil_value() }
			5 { unspecified() }
			7 { real(math.f64_from_bits(u64(x.x))) }
			else { panic('invalid validated native capture') }
		}
		cell := scope.capture_cells[i]
		mut env := cell.env
		container_store_validated(mut env.slots, cell.slot, value)
	}
}
