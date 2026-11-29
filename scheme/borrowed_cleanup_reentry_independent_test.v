module scheme

import arena

fn review_borrowed_failing_entry(mut vm VM, _args []Value) !Value {
	mut temporary := arena.new(chunk_size: 1048576)
	temporary.push()
	if _ := vm.eval('(car 0)') {
		assert false
	} else {
		assert err is EvalError
	}
	temporary.pop()
	temporary.free()
	return integer(42)
}

fn test_independent_inner_borrowed_failure_restores_live_outer_active_storage() {
	mut vm := new()
	vm.register('borrowed-failure', review_borrowed_failing_entry) or { panic(err.msg()) }
	vm.active = []&Machine{cap: 1}
	assert (vm.eval('(borrowed-failure)') or { panic(err.msg()) }).as_integer() or { panic(err.msg()) } == 42
	assert vm.active.len == 0
	assert (vm.eval('43') or { panic(err.msg()) }).as_integer() or { panic(err.msg()) } == 43
}

@[heap]
struct ReviewBorrowedCleanupWriter {
	vm &VM
mut:
	flushes  int
	observed i64
}

fn (mut sink ReviewBorrowedCleanupWriter) write(bytes []u8) !int {
	return bytes.len
}

fn (mut sink ReviewBorrowedCleanupWriter) flush() ! {
	sink.flushes++
	sink.observed = sink.vm.eval('(p)')!.as_integer()!
}

fn review_borrowed_file_failure(mut vm VM, _args []Value) !Value {
	mut temporary := arena.new(chunk_size: 1048576)
	temporary.push()
	if _ := vm.eval('(parameterize ((p 99))
  (call-with-port cleanup-port (lambda (port) (car 0))))') {
		assert false
	} else {
		assert err is EvalError
	}
	temporary.pop()
	temporary.free()
	return integer(42)
}

fn test_independent_cleanup_reentry_observes_outer_parameter_base_before_borrowed_release() {
	mut vm := new()
	vm.eval('(define p (make-parameter 1))
  (call-with-port (open-output-string) (lambda (port) 0))') or { panic(err.msg()) }
	// Warm the file-control code in persistent storage so this test isolates
	// nested entry ownership and cleanup order, not a cold controller cache.
	mut sink := &ReviewBorrowedCleanupWriter{ vm: vm }
	port := vm.output_port(sink) or { panic(err.msg()) }
	vm.define('cleanup-port', port) or { panic(err.msg()) }
	vm.register('borrowed-cleanup', review_borrowed_file_failure) or { panic(err.msg()) }
	vm.active = []&Machine{cap: 1}
	assert (vm.eval('(parameterize ((p 7)) (borrowed-cleanup))') or { panic(err.msg()) }).as_integer() or { panic(err.msg()) } == 42
	assert sink.flushes == 1
	assert sink.observed == 7
	assert port.output_pointer().closed
	assert isnil(vm.ports.bindings)
	assert vm.active.len == 0
	assert (vm.eval('(p)') or { panic(err.msg()) }).as_integer() or { panic(err.msg()) } == 1
}

fn test_independent_first_file_controller_cache_survives_borrowed_memory_port_scope() {
	mut vm := new()
	vm.eval('0') or { panic(err.msg()) }
	vm.port_state()
	source := '(call-with-port (open-output-string) (lambda (port) 42))'
	mut temporary := arena.new(chunk_size: 1048576)
	temporary.push()
	answer := vm.eval(source) or { panic(err.msg()) }
	assert answer.as_integer() or { panic(err.msg()) } == 42
	assert isnil(vm.ports.bindings)
	temporary.pop()
	temporary.free()
	gc_collect()
	assert (vm.eval(source) or { panic(err.msg()) }).as_integer() or { panic(err.msg()) } == 42
	assert isnil(vm.ports.bindings)
	assert vm.active.len == 0
}
