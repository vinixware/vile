module scheme

fn test_tail_scope_recycling_stops_at_live_callers_and_preserves_pending_values() {
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 32 }) or { panic(err) }
	for source, expected in {
		'run(n):={loop():={if n==0 {42} else {x:=n\nn=x - 1\nloop}}\nloop}\nrun(10001)':                        '42'
		'inner(n):={if n==0 {42} else {x:=n\ninner(x - 1)}}\nouter():={x:=20\ny:=inner(1001)\nx+y+x}\nouter()': '82'
		'run(n):={if n==0 {42} else {x:=n\n{y:=x - 1\nrun(y)}}}\nrun(10001)':                                   '42'
	} {
		value := vm.eval_alt(source) or { panic('${source}: ${err}') }
		assert write(value) or { panic(err) } == expected
	}
}

fn test_tail_scope_recycling_preserves_closures_promises_and_multishot_continuations() {
	mut vm := new_with_options(Options{ max_steps: 0 }) or { panic(err) }
	for expression, consumer in {
		'fn(){x}':             'fn(f){f()}'
		'case-lambda(((),x))': 'fn(f){f()}'
		'delay(x)':            'force'
	} {
		source := 'saved:=list()\nrun(n):={if n==0 {map(${consumer},saved)} else {x:=n\n{saved=cons(${expression},saved)\nrun(n - 1)}}}\nrun(3)'
		value := vm.eval_alt(source) or { panic('${source}: ${err}') }
		assert write(value) or { panic(err) } == '(1 2 3)'
	}
	first := vm.eval_alt('k:=#f\nrun(n):={if n==0 {42} else {x:=call/cc(fn(c){if n==2 {k=c}\nn})\nrun(x - 1)}}\nrun(3)') or { panic(err) }
	assert first.whole() == 42
	for _ in 0 .. 3 {
		gc_collect()
		assert vm.call(vm.lookup('k') or { panic(err) }, [integer(2)]) or { panic(err) }.whole() == 42
		assert vm.active.len == 0
	}
}

fn test_tail_scope_cache_stops_at_non_tail_edges_escaped_ancestors_and_callee_parent() {
	live := &Environment{ slots: [integer(42)] }
	abandoned := &Environment{ parent: live, slots: [integer(20)], tail_parent: false }
	current := &Environment{ parent: abandoned, tail_parent: true }
	mut machine := Machine{ env: current }
	machine.release_tail_parents(unsafe { nil })
	assert machine.cached == 1
	assert live.slots[0].whole() == 42
	assert voidptr(machine.spares[1]) == voidptr(abandoned)
	assert !abandoned.tail_parent && !current.tail_parent

	for keep in [true, false] {
		parent := &Environment{ slots: [integer(42)], escaped: !keep }
		child := &Environment{ parent: parent, tail_parent: true }
		mut other := Machine{ env: child }
		other.release_tail_parents(if keep { parent } else { unsafe { &Environment(nil) } })
		assert other.cached == 0 && parent.slots[0].whole() == 42
	}
}

fn test_detached_bridges_clear_stale_tail_scope_metadata_in_cached_activations() {
	parent := &Environment{ slots: [integer(42)] }
	old := &Environment{ parent: parent, slots: [integer(20)], escaped: true }
	stale := &Environment{ slots: [integer(0)], tail_parent: true }
	mut machine := Machine{ env: old, cached: 1 }
	machine.spares[1] = stale
	detached := machine.detach_bridge()
	assert voidptr(detached) == voidptr(stale)
	assert !detached.tail_parent
	assert voidptr(detached.parent) == voidptr(parent)
	assert detached.slots[0].whole() == 20
	machine.finish_call(integer(1))
	assert parent.slots[0].whole() == 42
}

fn test_tail_scope_with_no_environment_retires_its_abandoned_chain_before_entry() {
	mut vm := new()
	ancestor := &Environment{ slots: [integer(42)], tail_parent: false }
	current := &Environment{ parent: ancestor, slots: [integer(20)], tail_parent: true }
	function := &Function{ code: &Code{} }
	mut machine := Machine{ env: current, stack: [payload_value(.scope_function, function)] }
	machine.call_scope(mut vm, 0, true) or { panic(err) }
	assert isnil(machine.env)
	assert machine.cached == 2
	assert !current.tail_parent && !ancestor.tail_parent
}
