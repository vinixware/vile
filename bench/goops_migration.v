module main

import arena
import os
import scheme
import time

struct MigrationWorkload {
	name       string
	setup      string
	operation  string
	iterations int
	check      i64
}

fn run_workload(work MigrationWorkload) ! {
	mut region := arena.new()
	region.push()
	defer {
		region.pop()
		region.free()
	}
	mut vm := scheme.new_with_options(max_steps: 0, max_frames: 128)!
	vm.eval("(define-class <row> () (value #:init-value 17))
		(define r (make <row>))
		" + work.setup)!
	run := vm.eval('(lambda (n)
		(let loop ((i n) (sum 0))
			(if (= i 0) sum
				(loop (- i 1) (+ sum ' + work.operation + ')))))')!
	if vm.call(run, [scheme.integer(2)])!.as_integer()! != 2 * work.check {
		return error('warm-up failed for ${work.name}')
	}
	args := [scheme.integer(work.iterations)]
	initial := region.used()
	start := time.sys_mono_now()
	value := vm.call(run, args)!
	elapsed := time.sys_mono_now() - start
	allocated := region.used() - initial
	if value.as_integer()! != work.check * work.iterations {
		return error('wrong checksum for ${work.name}')
	}
	println('${work.name} ${work.iterations} ${elapsed} ${allocated}')
}

fn main() {
	for work in [
		MigrationWorkload{'slot-read', '', "(slot-ref r 'value)", 32768, 17},
		MigrationWorkload{'make-read', '', "(slot-ref (make <row>) 'value)", 4096, 17},
		MigrationWorkload{'ordinary-migration', '(define-class <other> () value)',
			"(begin (change-class r <other>) (change-class r <row>) (slot-ref r 'value))",
			128, 17},
		MigrationWorkload{'method-migration', '(define-class <m> (<method>) value)',
			"(begin (change-class r <m>) (change-class r <row>) (slot-ref r 'value))",
			128, 17},
		MigrationWorkload{'generic-clone', '(define g (make-generic))
			(add-method! g (method ((x <integer>)) (+ x 9)))',
			'((shallow-clone g) 8)', 128, 17},
	] {
		if os.args.len == 1 || work.name in os.args[1..] {
			run_workload(work) or { panic(err) }
		}
	}
}
