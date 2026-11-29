module main

import scheme

// Allocation-only comparison for the ordinary acyclic printer. Warm-up and
// source evaluation are excluded; the probe makes no timing claims.
fn main() {
	$if !gcboehm ? {
		panic('Boehm GC required')
	}
	for name, source in {
		'literal-list': "'(" + '1 '.repeat(1000) + ')'
		'mutable-list': '(make-list 1000 1)'
		'shared-tree':  '(define tail (make-list 100 1)) (make-list 10 tail)'
	} {
		mut vm := scheme.new()
		value := vm.eval(source) or { panic(err) }
		original := scheme.write(value) or { panic(err) }
		for _ in 0 .. 5 { scheme.write(value) or { panic(err) } }
		for count in [1, 10, 100] {
			gc_collect()
			before := gc_heap_usage().total_bytes
			mut checksum := 0
			for _ in 0 .. count {
				text := scheme.write(value) or { panic(err) }
				checksum += text.len
			}
			allocated := gc_heap_usage().total_bytes - before
			if checksum != original.len * count { panic('invalid printer result') }
			println('${name} ${count} ${allocated}')
		}
	}
}
