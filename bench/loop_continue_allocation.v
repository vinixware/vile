module main

import arena
import scheme

fn measure_loop_allocation(name string, source string, alternate bool) {
	mut region := arena.new()
	region.push()
	mut vm := scheme.new_with_options(scheme.Options{ max_steps: 0 }) or { panic(err.msg()) }
	if alternate {
		vm.eval_alt(source) or { panic(err.msg()) }
	} else {
		vm.eval(source) or { panic(err.msg()) }
	}
	run := vm.lookup('run') or { panic(err.msg()) }
	mut call_args := [scheme.integer(1)]
	vm.call(run, call_args) or { panic(err.msg()) }
	for count in [1, 101, 10001] {
		call_args[0] = scheme.integer(count)
		before := region.used()
		result := vm.call(run, call_args) or { panic(err.msg()) }
		allocated := region.used() - before
		if result.as_integer() or { panic(err.msg()) } != 42 { panic('loop result mismatch') }
		println('{"case":"${name}","iterations":${count},"arena_bytes":${allocated}}')
	}
	region.pop()
	region.free()
}

fn main() {
	measure_loop_allocation('scheme-ordinary', '(define (run n) (do ((i 0 (+ i 1))) ((= i n) 42)))', false)
	measure_loop_allocation('scheme-continue', '(define (run n) (do ((i 0 (+ i 1))) ((= i n) 42) (continue)))', false)
	measure_loop_allocation('vile-ordinary', 'run(n):={for(i:=0,i<n,i=i+1){}\n42}', true)
	measure_loop_allocation('vile-continue', 'run(n):={for(i:=0,i<n,i=i+1){continue}\n42}', true)
}
