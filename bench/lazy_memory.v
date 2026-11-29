module main

import os
import scheme
import strconv

// Measure retained GC memory during a lazy traversal, not execution time.
// The original promise stays globally reachable throughout the traversal.
fn main() {
	$if !gcboehm ? {
		eprintln('Build with Boehm GC to measure retained memory.')
		exit(1)
	}
	count := strconv.parse_int(if os.args.len > 1 { os.args[1] } else { '1000000' }, 10, 64) or { panic(err) }
	interval := strconv.parse_int(if os.args.len > 2 { os.args[2] } else { '100000' }, 10, 64) or { panic(err) }
	if count < 1 || interval < 1 {
		eprintln('Usage: lazy_memory [iterations >= 1] [sample interval >= 1]')
		exit(1)
	}
	mut vm := scheme.new_with_options(scheme.Options{ max_steps: 0, max_frames: 8 }) or { panic(err) }
	vm.register('sample-heap', fn (mut _vm scheme.VM, args []scheme.Value) !scheme.Value {
		scheme.check_arity('sample-heap', args.len, 1, 1)!
		remaining := args[0].as_integer()!
		gc_collect()
		usage := gc_heap_usage()
		println('${remaining:12} ${gc_memory_use():12} ${usage.heap_size:12} ${usage.total_bytes:14}')
		return scheme.unspecified()
	}) or { panic(err) }
	vm.define('interval', scheme.integer(interval)) or { panic(err) }
	vm.define('count', scheme.integer(count)) or { panic(err) }
	println('Remaining iterations, retained bytes after GC, heap bytes, cumulative allocated bytes.')
	println('   remaining     retained         heap      allocated')
	answer := vm.eval('(define (next n)
		(delay-force (if (= n 0) (make-promise 42)
		  (begin (if (= (modulo n interval) 0) (sample-heap n)) (next (- n 1))))))
		(define original (next count))
		(force original)') or { panic(err) }
	if answer.as_integer() or { panic(err) } != 42 { panic('incorrect lazy result') }
	vm.eval('(sample-heap 0)') or { panic(err) }
	if vm.eval('(force original)') or { panic(err) }.as_integer() or { panic(err) } != 42 {
		panic('original promise lost its memoized result')
	}
}
