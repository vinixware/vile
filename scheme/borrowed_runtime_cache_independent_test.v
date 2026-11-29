module scheme

import arena

fn review_borrowed_nested_active_growth(mut vm VM, _args []Value) !Value {
	mut temporary := arena.new(chunk_size: 1048576)
	temporary.push()
	answer := vm.eval('42')!
	temporary.pop()
	temporary.free()
	// The outer machine remains active after the inner allocation scope dies.
	assert answer.as_integer()! == 42
	return integer(42)
}

fn test_independent_nested_borrowed_active_growth_restores_the_live_outer_buffer() {
	mut vm := new()
	vm.register('borrowed-entry', review_borrowed_nested_active_growth) or { panic(err.msg()) }
	// Force the inner entry to need a new buffer while one outer entry is live.
	vm.active = []&Machine{cap: 1}
	assert (vm.eval('(borrowed-entry)') or { panic(err.msg()) }).as_integer() or { panic(err.msg()) } == 42
	assert vm.active.len == 0
	assert (vm.eval('43') or { panic(err.msg()) }).as_integer() or { panic(err.msg()) } == 43
}

fn test_independent_persistent_function_first_closed_cache_use_in_borrowed_region() {
	mut vm := new()
	// The function and its child code belong to persistent host storage, but the
	// capture-free child's Procedure has not yet been materialized or cached.
	vm.eval('(define (factory) ((lambda () 42)))') or { panic(err.msg()) }
	mut temporary := arena.new(chunk_size: 1048576)
	temporary.push()
	answer := vm.eval('(factory)') or { panic(err.msg()) }
	assert answer.as_integer() or { panic(err.msg()) } == 42
	temporary.pop()
	temporary.free()
	gc_collect()
	assert (vm.eval('(factory)') or { panic(err.msg()) }).as_integer() or { panic(err.msg()) } == 42
}

fn test_independent_persistent_return_bridge_first_use_in_borrowed_region() {
	mut vm := new()
	// Prewarm only the state container and public procedures, keeping the lazy
	// return-only Function/instruction array cold until the borrowed invocation.
	vm.system_state()
	vm.eval('(define (callee) 42)
  (define (f) (let () (return (callee))) missing)') or { panic(err.msg()) }
	assert isnil(vm.system.return_function)
	mut temporary := arena.new(chunk_size: 1048576)
	temporary.push()
	answer := vm.eval('(f)') or { panic(err.msg()) }
	assert answer.as_integer() or { panic(err.msg()) } == 42
	temporary.pop()
	temporary.free()
	gc_collect()
	assert (vm.eval('(f)') or { panic(err.msg()) }).as_integer() or { panic(err.msg()) } == 42
}
