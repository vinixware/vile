module scheme

import arena
import reader

fn attempt_list_scope_cleanup(mut code Code, scope CompileListScope, mut result BoundedResult) {
	defer {
		if message := recover() {
			result.exhausted = arena.allocation_failure() or { panic(message) }
		}
	}
	code.leave_list_scratch(scope)
}

fn test_compiler_list_cleanup_needs_no_new_allocation_and_restores_outer_budget() {
	mut code := &Code{ doc: reader.Document{} }
	mut budget := &CompileListBudget{ usage: CompileListUsage{ live_bytes: 8, peak_bytes: 16, total_bytes: 16 } }
	code.list_budget = budget
	scope := code.enter_list_scratch()
	code.list_budget.usage = CompileListUsage{ live_bytes: 16, peak_bytes: 16, total_bytes: 16 }
	mut jobs := []reader.NodeId{}
	code.reserve_list_nodes(mut jobs)
	jobs << reader.NodeId(42)
	code.lists[reader.NodeId(1)] = jobs
	mut owner := arena.new(limits: arena.ChunkLimits{ max_live_bytes: 0 })
	defer { owner.free() }
	mut result := BoundedResult{}
	owner.push()
	attempt_list_scope_cleanup(mut code, scope, mut result)
	restored := owner.is_current()
	owner.pop()
	// Permit the old implementation to release its leaked work arena before
	// reporting the failed assertion outside the denied allocator.
	if result.exhausted != none { code.leave_list_scratch(scope) }
	assert restored
	assert result.exhausted == none
	assert code.list_scratch == none
	assert code.lists.len == 0
	assert code.list_budget.usage == CompileListUsage{ live_bytes: 8, peak_bytes: 16, total_bytes: 16 }
	// The same code object can enter another compilation after cleanup.
	next := code.enter_list_scratch()
	jobs = []reader.NodeId{}
	code.reserve_list_nodes(mut jobs)
	jobs << reader.NodeId(43)
	code.lists[reader.NodeId(2)] = jobs
	code.leave_list_scratch(next)
	assert code.lists.len == 0
}
