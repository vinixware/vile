module scheme

import arena
import reader

fn test_repeated_identifier_compilation_does_not_heap_box_binding_records() {
	mut code := &Code{ doc: reader.read_all('local-name') or { panic(err.msg()) } }
	id := code.doc.forms[0]
	mut function := &Function{ code: code, instructions: []Instruction{cap: 2} }
	mut scope := &Scope{ function: function }
	scope.declare('local-name')
	mut builder := Builder{ code: code, function: function, scope: scope }
	builder.expression(id, false)
	assert function.instructions.len == 1 && function.instructions[0].op == .local
	mut region := arena.new()
	region.push()
	defer {
		region.pop()
		region.free()
	}
	before := region.used()
	for _ in 0 .. 1001 {
		unsafe { function.instructions.len = 0 }
		builder.expression(id, false)
		assert function.instructions.len == 1 && function.instructions[0].op == .local
	}
	assert region.used() == before, 'identifier compilation allocated ${region.used() - before} bytes'
}

fn test_repeated_direct_early_returns_allocate_only_fixed_entry_storage() {
	mut region := arena.new()
	region.push()
	defer {
		region.pop()
		region.free()
	}
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 3 }) or { panic(err.msg()) }
	vm.eval('(define (answer x) (return x) missing)
  (define (run n) (if (= n 0) 42 (begin (answer 42) (run (- n 1)))))') or { panic(err.msg()) }
	run := vm.lookup('run') or { panic(err.msg()) }
	mut args := [integer(1)]
	// Warm the VM's outer-entry container. Every measured call then creates
	// one fresh machine and its fixed caches, regardless of the loop length.
	vm.call(run, args) or { panic(err.msg()) }
	mut expected := 0
	for count in [1, 101, 10001] {
		container_store_validated(mut args, 0, integer(count))
		before := region.used()
		assert vm.call(run, args) or { panic(err.msg()) }.as_integer() or { panic(err.msg()) } == 42
		delta := region.used() - before
		if expected == 0 { expected = delta }
		assert delta == expected, '${count} iterations: ${delta} bytes, expected fixed ${expected}'
	}
}
