module main

import flag
import os
import scheme
import time

@[heap]
struct Sink {
mut:
	bytes i64
	calls i64
}

fn (mut sink Sink) write(bytes []u8) !int {
	sink.bytes += bytes.len
	sink.calls++
	return bytes.len
}

fn run() ! {
	mut flags := flag.new_flag_parser(os.args)
	flags.skip_executable()
	count := flags.int('count', 0, 100000, 'Calls per sample.')
	size := flags.int('size', 0, 64, 'Bytes in the displayed string.')
	samples := flags.int('samples', 0, 15, 'Odd sample count after one warm-up.')
	flags.limit_free_args_to_exactly(0)!
	flags.finalize()!
	if count < 1 || size < 1 || size > 1000000 || samples < 1 || samples > 101 || samples % 2 == 0 {
		return error('invalid benchmark options')
	}
	mut vm := scheme.new_with_options(scheme.Options{ max_steps: 0 })!
	mut sink := &Sink{}
	vm.define('out', vm.output_port(sink)!)!
	text := scheme.string_value('a'.repeat(size))
	for label, operation in {
		'display-string': '(display text out)'
		'display-char':   r'(display #\λ out)'
		'write-char':     r'(write-char #\λ out)'
	} {
		worker := vm.eval('(lambda (n text) (let loop ((i n)) (if (> i 0) (begin ' + operation + ' (loop (- i 1))) 42)))')!
		mut times := []u64{cap: samples}
		for sample in -1 .. samples {
			sink.bytes = 0
			sink.calls = 0
			start := time.sys_mono_now()
			answer := vm.call(worker, [scheme.integer(count), text])!
			elapsed := time.sys_mono_now() - start
			expected := i64(count) * if label == 'display-string' { size } else { 2 }
			if answer.as_integer()! != 42 || sink.bytes != expected || sink.calls != count {
				return error('incorrect result/byte count for ${label}')
			}
			if sample >= 0 { times << elapsed }
		}
		times.sort()
		println('${label:16} ${f64(times[times.len / 2]) / 1e6:12.3f} ms')
	}
}

fn main() {
	run() or {
		eprintln(err)
		exit(1)
	}
}
