module scheme

import arena
import reader

// CompileListLimits bounds the payload of decoded syntax lists. Live includes
// all overlapping compilation scopes on this VM. Total accumulates from the
// first user compilation. Zero permits empty lists only, and none is unlimited.
pub struct CompileListLimits {
pub:
	max_live_bytes  ?u64
	max_total_bytes ?u64
}

// CompileListUsage counts successfully reserved NodeId payload bytes.
pub struct CompileListUsage {
pub:
	live_bytes  u64
	peak_bytes  u64
	total_bytes u64
}

struct CompileListBudget {
	limits CompileListLimits
mut:
	usage CompileListUsage
}

// compile_list_usage returns the current counters if compile_list_limits was configured.
pub fn (vm &VM) compile_list_usage() ?CompileListUsage {
	if isnil(vm.compile_list_budget) { return none }
	return vm.compile_list_budget.usage
}

struct CompileListScope {
	previous         ?arena.Arena
	previous_budget  &CompileListBudget = unsafe { nil }
	previous_enabled bool
	initial_live     u64
}

fn (mut code Code) enter_list_scratch() CompileListScope {
	mut budget := code.list_budget
	if !isnil(code.compiler_vm) { budget = unsafe { (&VM(code.compiler_vm)).compile_list_budget } }
	scope := CompileListScope{
		previous: code.list_scratch
		previous_budget: code.list_budget
		previous_enabled: code.list_scratch_enabled
		initial_live: if isnil(budget) { u64(0) } else { budget.usage.live_bytes }
	}
	code.list_scratch = none
	code.list_scratch_enabled = true
	code.list_budget = budget
	return scope
}

fn (mut code Code) leave_list_scratch(scope CompileListScope) {
	code.release_list_scratch(scope.previous, scope.previous_enabled)
	if !isnil(code.list_budget) {
		usage := code.list_budget.usage
		code.list_budget.usage = CompileListUsage{ ...usage, live_bytes: scope.initial_live }
	}
	code.list_budget = scope.previous_budget
}

const compile_list_oom = ResourceLimitRequest{ kind: .compile_list_allocation, requested: 0 }

// Count first so each unique nonempty list needs exactly one reservation and
// no intermediate copies. The caller already checked labelled spines for cycles.
fn (mut code Code) budgeted_list_nodes(id reader.NodeId) ![]reader.NodeId {
	mut length := 0
	mut current := id
	for {
		node := code.node(current)!
		if node.kind == .empty_list { break }
		if node.kind != .pair { return failure('expected a proper syntax list') }
		length++
		current = node.cdr
	}
	if length == 0 { return []reader.NodeId{} }
	if length > max_int / int(sizeof(reader.NodeId)) { return &compile_list_oom }
	bytes := length * int(sizeof(reader.NodeId))
	mut budget := code.list_budget
	usage := budget.usage
	live_limit := budget.limits.max_live_bytes or { ~u64(0) }
	total_limit := budget.limits.max_total_bytes or { ~u64(0) }
	if u64(bytes) > live_limit - usage.live_bytes {
		return ResourceLimitRequest{ kind: .compile_list_live_bytes, used: usage.live_bytes, limit: live_limit, requested: u64(bytes) }
	}
	if u64(bytes) > total_limit - usage.total_bytes {
		return ResourceLimitRequest{ kind: .compile_list_total_bytes, used: usage.total_bytes, limit: total_limit, requested: u64(bytes) }
	}
	if code.list_scratch == none {
		code.list_scratch = arena.try_new(chunk_size: 1024) or { return &compile_list_oom }
	}
	storage := code.list_scratch or { return &compile_list_oom }
	data := unsafe { storage.allocator().try_calloc(bytes) } or { return &compile_list_oom }
	live := usage.live_bytes + u64(bytes)
	budget.usage = CompileListUsage{
		live_bytes: live
		peak_bytes: if live > usage.peak_bytes { live } else { usage.peak_bytes }
		total_bytes: usage.total_bytes + u64(bytes)
	}
	mut nodes := []reader.NodeId{}
	// Borrow the aligned arena block directly. A list view is immutable after
	// publication and its map entry is dropped before the arena is freed.
	unsafe {
		nodes.data = data
		nodes.cap = length
		nodes.len = length
		nodes.flags = .nofree | .nogrow
	}
	current = id
	for i in 0 .. length {
		node := code.node(current)!
		unsafe { (&reader.NodeId(data))[i] = node.car }
		current = node.cdr
	}
	code.lists[id] = nodes
	return nodes
}
