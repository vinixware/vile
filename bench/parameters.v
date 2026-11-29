module main

import scheme

struct ParameterCase {
	name  string
	setup string
	value i64
}

fn main() {
	$if !gcboehm ? {
		panic('Build with Boehm GC to measure allocation totals.')
	}
	println('Source compilation and warm-up excluded; VM.call includes fixed invocation overhead.')
	println('No timing comparison: allocation counts should stay bounded as iterations grow.')
	println('case                 iterations      allocated bytes')
	for item in [
		ParameterCase{'default-read', '(define p (make-parameter 42))
		  (define (loop n) (if (= n 0) (p) (begin (p) (loop (- n 1))))) loop', 42},
		ParameterCase{'dynamic-read', '(define p (make-parameter 1))
		  (define (loop n) (if (= n 0) (p) (begin (p) (loop (- n 1)))))
		  (lambda (n) (parameterize ((p 42)) (loop n)))', 42},
		ParameterCase{'default-write', '(define p (make-parameter 0))
		  (define (loop n) (if (= n 0) (p) (begin (p n) (loop (- n 1))))) loop', 1},
		ParameterCase{'converted-write', '(define p (make-parameter 0 (lambda (x) x)))
		  (define (loop n) (if (= n 0) (p) (begin (p n) (loop (- n 1))))) loop', 1},
	] {
		mut vm := scheme.new_with_options(scheme.Options{ max_steps: 0, max_frames: 16 }) or { panic(err) }
		procedure := vm.eval(item.setup) or { panic(err) }
		vm.call(procedure, [scheme.integer(100)]) or { panic(err) }
		for count in [1000, 100000, 1000000] {
			call_args := [scheme.integer(count)]
			gc_collect()
			before := gc_heap_usage().total_bytes
			result := vm.call(procedure, call_args) or { panic(err) }
			allocated := gc_heap_usage().total_bytes - before
			if result.as_integer() or { panic(err) } != item.value {
				panic('incorrect ${item.name} result')
			}
			println('${item.name:19} ${count:10} ${allocated:20}')
		}
	}
}
