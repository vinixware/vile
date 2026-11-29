#!/usr/bin/env -S v run

// Whole-process comparison. Failed or incorrect programs are never samples.
import flag
import os
import time

fn measure(executable string, option string, source string, expected string) !u64 {
	start := time.sys_mono_now()
	result := os.exec([executable, option, source])
	elapsed := time.sys_mono_now() - start
	if result.exit_code != 0 {
		return error('${executable} exited ${result.exit_code}: ${result.output.trim_space()}')
	}
	if result.output.trim_space() != expected {
		return error('${executable}: expected ${expected}, got ${result.output.trim_space()}')
	}
	return elapsed
}

fn median(mut times []u64) f64 {
	times.sort()
	index := times.len / 2
	if times.len % 2 == 0 { return (f64(times[index - 1]) + f64(times[index])) / 2 }
	return f64(times[index])
}

fn compare(vile string, guile string, count int, samples int) ! {
	source := '(define (sum-loop n acc) (if (= n 0) acc (sum-loop (- n 1) (+ acc n)))) (display (sum-loop ${count} 0)) (newline)'
	expected := (i64(count) * (i64(count) + 1) / 2).str()
	measure(vile, '-e', source, expected)!
	measure(guile, '-c', source, expected)!
	mut vile_times := []u64{len: samples}
	mut guile_times := []u64{len: samples}
	for i in 0 .. samples {
		if i % 2 == 0 {
			vile_times[i] = measure(vile, '-e', source, expected)!
			guile_times[i] = measure(guile, '-c', source, expected)!
		} else {
			guile_times[i] = measure(guile, '-c', source, expected)!
			vile_times[i] = measure(vile, '-e', source, expected)!
		}
	}
	v := median(mut vile_times) / 1e6
	g := median(mut guile_times) / 1e6
	println('${count:10} ${v:12.3f} ${g:12.3f} ${g / v:12.2f}')
}

fn run() ! {
	mut flags := flag.new_flag_parser(os.args)
	flags.application('compare_guile')
	flags.description('Checked cold-process Vile/Guile comparison. Build Vile with -cc gcc -prod first.')
	flags.skip_executable()
	vile := flags.string('vile', 0, os.join_path(@VMODROOT, 'vile'), 'Vile executable.')
	guile := flags.string('guile', 0, 'guile', 'Guile executable.')
	count := flags.int('iterations', 0, 100000, 'Tail-loop iterations (0..1000000000).')
	samples := flags.int('samples', 0, 31, 'Samples per interpreter (1..101).')
	flags.limit_free_args_to_exactly(0)!
	flags.finalize()!
	if count < 0 || count > 1000000000 || samples < 1 || samples > 101 {
		return error('invalid iteration or sample count')
	}
	println('Vile: ${vile}; Guile: ${guile}')
	println('One warm-up, ${samples} samples each, alternating order; medians.')
	println('Includes process startup, parsing, preparation, execution, and output.')
	println('Every exit status and printed sum is verified; zero iterations estimates startup/preparation cost.')
	println('iterations      Vile ms     Guile ms   Guile/Vile')
	compare(vile, guile, 0, samples)!
	if count != 0 { compare(vile, guile, count, samples)! }
}

fn main() {
	run() or {
		eprintln(err)
		exit(1)
	}
}
