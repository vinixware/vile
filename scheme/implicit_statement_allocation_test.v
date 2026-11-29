module scheme

import arena

fn test_vile_implicit_tail_calls_and_scalar_statements_allocate_fixed_entry_storage() {
	for source in [
		'run(n):={i:=0\nloop():={if i==n {42} else {i=i+1\nloop}}\nloop}',
		'run(n):={for(i:=0,i<n,i=i+1){i}\n42}',
		'run(n):={tick():=42\nfor(i:=0,i<n,i=i+1){tick}\n42}',
	] {
		mut region := arena.new()
		region.push()
		mut vm := new_with_options(Options{ max_steps: 0, max_frames: 16 }) or { panic(err) }
		vm.eval_alt(source) or { panic(err) }
		run := vm.lookup('run') or { panic(err) }
		mut args := [integer(1)]
		vm.call(run, args) or { panic(err) }
		mut fixed := 0
		for count in [1, 101, 10001] {
			container_store_validated(mut args, 0, integer(count))
			before := region.used()
			assert vm.call(run, args) or { panic(err) }.whole() == 42
			allocated := region.used() - before
			if fixed == 0 { fixed = allocated }
			assert allocated == fixed, '${source}: ${count} iterations allocate ${allocated}, expected ${fixed}'
		}
		region.pop()
		region.free()
	}
}

fn test_vile_implicit_native_calls_use_the_existing_reentrant_host_path() {
	mut vm := new()
	vm.eval('(define n 0) (define (answer) (+ n 42))') or { panic(err) }
	vm.register('host-answer', fn (mut vm VM, args []Value) !Value {
		assert args.len == 0
		gc_collect()
		return vm.eval('(begin (set! n (+ n 1)) (answer))')
	}) or { panic(err) }
	assert vm.eval_alt('host-answer') or { panic(err) }.whole() == 43
	assert vm.eval_alt('host-answer()') or { panic(err) }.whole() == 44
	assert vm.lookup('host-answer') or { panic(err) }.kind() == .procedure
	assert vm.active.len == 0
}
