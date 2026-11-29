module main

import scheme

struct RecordCase {
	name     string
	program  string
	expected i64
}

fn main() {
	$if !gcboehm ? {
		panic('Build with Boehm GC to measure allocation totals.')
	}
	println('Compilation, declaration setup, warm-up, and validation excluded; no timings.')
	println('Allocation totals include fixed host-call overhead and GC allocator rounding.')
	println('case                      iterations      allocated bytes')
	for item in [
		RecordCase{'record-get', '(lambda (n) (let loop ((i n)) (if (= i 0) (point-x p) (begin (point-x p) (loop (- i 1))))))', 1},
		RecordCase{'record-set', '(lambda (n) (let loop ((i n)) (if (= i 0) (point-x p) (begin (set-point-x! p i) (loop (- i 1))))))', 1},
		RecordCase{'record-predicate', '(lambda (n) (let loop ((i n)) (if (= i 0) 42 (begin (point? p) (loop (- i 1))))))', 42},
		RecordCase{'record-construct', '(lambda (n) (let loop ((i n)) (if (= i 0) 42 (begin (make-point i i) (loop (- i 1))))))', 42},
	] {
		mut vm := scheme.new_with_options(scheme.Options{ max_steps: 0, max_frames: 16 }) or { panic(err) }
		vm.eval('(define-record-type point (make-point x y) point? (x point-x set-point-x!) (y point-y)) (define p (make-point 1 2))') or { panic(err) }
		procedure := vm.eval(item.program) or { panic(err) }
		vm.call(procedure, [scheme.integer(100)]) or { panic(err) }
		for count in [1000, 100000, 1000000] {
			args := [scheme.integer(count)]
			gc_collect()
			before := gc_heap_usage().total_bytes
			result := vm.call(procedure, args) or { panic(err) }
			allocated := gc_heap_usage().total_bytes - before
			if result.as_integer() or { panic(err) } != item.expected {
				panic('incorrect ${item.name} result')
			}
			println('${item.name:24} ${count:10} ${allocated:20}')
		}
	}
}
