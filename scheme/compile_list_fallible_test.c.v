module scheme

import reader

#flag -I @VMODROOT/scheme/testdata/arena_fail_control
#include "deny_calloc.h"

fn C.arena_deny_calloc_once()

fn test_scratch_control_oom_returns_typed_error_and_preserves_budget_and_cache() {
	mut vm := new_with_options(compile_list_limits: CompileListLimits{}) or { panic(err) }
	doc := reader.read_all('(a b)') or { panic(err) }
	mut code := vm.new_code(doc, vm.next_context(), unsafe { nil }, '')
	scope := code.enter_list_scratch()
	defer { code.leave_list_scratch(scope) }
	C.arena_deny_calloc_once()
	if _ := code.nodes(doc.forms[0]) {
		panic('injected allocation failure was ignored')
	} else {
		if err is ResourceLimitRequest {
			assert err.kind == .compile_list_allocation
		} else {
			panic(err)
		}
	}
	assert code.list_scratch == none
	assert vm.compile_list_usage() or { panic('missing budget') } == CompileListUsage{}
	assert doc.forms[0] !in code.lists
	nodes := code.nodes(doc.forms[0]) or { panic(err) }
	assert nodes.len == 2
}
