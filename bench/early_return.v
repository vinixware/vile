module main

import crypto.sha256
import os
import scheme
import time

struct ReturnBenchCase {
	name     string
	source   string
	expected i64
}

fn return_cases(extended bool) []ReturnBenchCase {
	mut cases := [
		ReturnBenchCase{'tail-100k', '(define (sum n a) (if (= n 0) a (sum (- n 1) (+ n a)))) (define (benchmark) (sum 100000 0))', 5000050000},
		ReturnBenchCase{'fib-20', '(define (fib n) (if (< n 2) n (+ (fib (- n 1)) (fib (- n 2))))) (define (benchmark) (fib 20))', 6765},
		ReturnBenchCase{'closure-5k', '(define (make-adder x) (lambda(y)(+ x y))) (define add7 (make-adder 7)) (define (loop n a) (if (= n 0) a (loop (- n 1) (add7 a)))) (define (benchmark) (loop 5000 0))', 35000},
		ReturnBenchCase{'list-3k', '(define (build n xs) (if (= n 0) xs (build (- n 1) (cons n xs)))) (define (walk xs a) (if (null? xs) a (walk (cdr xs) (+ a (car xs))))) (define (benchmark) (walk (build 3000 (list)) 0))', 4501500},
	]
	if extended {
		cases << ReturnBenchCase{'return-tail-100k', '(define (sum n a) (if (= n 0) (return a) #f) (return (sum (- n 1) (+ n a))) missing) (define (benchmark) (sum 100000 0))', 5000050000}
		cases << ReturnBenchCase{'return-scalar-100k', '(define (answer x) (return x) missing) (define (loop n) (if (= n 0) 42 (begin (answer 42) (loop (- n 1))))) (define (benchmark) (loop 100000))', 42}
		cases << ReturnBenchCase{'return-helper-5k', '(define (answer x) (let () (return (+ x 0))) missing) (define (loop n) (if (= n 0) 42 (begin (answer 42) (loop (- n 1))))) (define (benchmark) (loop 5000))', 42}
		cases << ReturnBenchCase{'return-parameter-5k', '(define p (make-parameter 1)) (define (answer x) (parameterize ((p x)) (return (p))) missing) (define (loop n) (if (= n 0) 42 (begin (answer 42) (loop (- n 1))))) (define (benchmark) (loop 5000))', 42}
	}
	return cases
}

fn measure_return_case(c ReturnBenchCase, samples int, eval_source bool) ! {
	mut prepared := scheme.new_with_options(scheme.Options{ max_steps: 0, max_frames: 64 })!
	prepared.eval(c.source)!
	procedure := prepared.lookup('benchmark')!
	if prepared.call(procedure, [])!.as_integer()! != c.expected {
		return error('warmup result mismatch')
	}
	source := c.source + ' (benchmark)'
	mut times := []u64{len: samples}
	mut allocated := []u64{len: samples}
	for i in 0 .. samples {
		mut fresh := if eval_source {
			scheme.new_with_options(scheme.Options{ max_steps: 0, max_frames: 64 })!
		} else {
			prepared
		}
		gc_collect()
		before := gc_heap_usage().total_bytes
		start := time.sys_mono_now()
		value := if eval_source { fresh.eval(source)! } else { prepared.call(procedure, [])! }
		times[i] = time.sys_mono_now() - start
		allocated[i] = u64(gc_heap_usage().total_bytes - before)
		if value.as_integer()! != c.expected { return error('${c.name}: result mismatch') }
	}
	times.sort()
	allocated.sort()
	stage := if eval_source { 'eval' } else { 'call' }
	println('{"case":"${c.name}","stage":"${stage}","sha256":"${sha256.hexhash(source)}","samples":${samples},"ns":${times[samples / 2]},"allocated_bytes":${allocated[samples / 2]},"result":${c.expected}}')
}

fn main() {
	$if !gcboehm ? {
		panic('Use the default Boehm GC for allocation counters.')
	}
	samples := if os.args.len > 1 { os.args[1].int() } else { 9 }
	if samples < 1 || samples > 101 || samples % 2 == 0 {
		panic('usage: early_return [odd samples 1..101] [--returns] [--loops]')
	}
	mut cases := return_cases(os.args.contains('--returns'))
	if os.args.contains('--loops') {
		cases << ReturnBenchCase{'do-100k', '(define (benchmark) (do ((i 0 (+ i 1)) (a 0 (+ a i))) ((= i 100000) a)))', 4999950000}
		cases << ReturnBenchCase{'break-do-100k', '(define (benchmark) (define a 0) (do ((i 0 (+ i 1))) ((> i 100000) missing) (if (= i 100000) (break)) (set! a (+ a i))) a)', 4999950000}
		cases << ReturnBenchCase{'break-parameter-100k', '(define p (make-parameter 1)) (define (benchmark) (define a 0) (do ((i 0 (+ i 1))) ((> i 100000) missing) (if (= i 100000) (parameterize ((p 42)) (break))) (set! a (+ a i))) a)', 4999950000}
		cases << ReturnBenchCase{'continue-do-100k', '(define (benchmark) (do ((i 0 (+ i 1)) (a 0 (+ a i))) ((= i 100000) a) (continue) missing))', 4999950000}
	}
	for c in cases {
		for eval_source in [false, true] {
			measure_return_case(c, samples, eval_source) or { panic(err.msg()) }
		}
	}
}
