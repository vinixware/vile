module main

import lexer
import os
import reader as vile_reader
import strconv
import time
import vlib.blip.reader as blip_reader

struct Measurement {
	nanoseconds u64
	units       int // tokens including EOF, or Blip arena nodes
	forms       int
}

fn measure_vile(source string) !Measurement {
	start := time.sys_mono_now()
	tokens := lexer.tokenize(source)!
	elapsed := time.sys_mono_now() - start
	if tokens.len == 0 || tokens.last().kind != .eof {
		return error('Vile did not finish at EOF')
	}
	return Measurement{elapsed, tokens.len, 0}
}

fn measure_vile_stream(source string) !Measurement {
	start := time.sys_mono_now()
	mut scanner := lexer.new_scanner(source)!
	mut count := 0
	for {
		span := scanner.next()!
		count++
		if span.kind == .eof {
			break
		}
	}
	elapsed := time.sys_mono_now() - start
	return Measurement{elapsed, count, 0}
}

fn measure_blip(source string) !Measurement {
	start := time.sys_mono_now()
	result := blip_reader.read_all(source)
	elapsed := time.sys_mono_now() - start
	if result.diags.len != 0 {
		return error('Blip reader: ${result.diags[0].render('benchmark')}')
	}
	return Measurement{elapsed, result.arena.nodes.len, result.forms.len}
}

fn measure_vile_read(source string) !Measurement {
	start := time.sys_mono_now()
	doc := vile_reader.read_all(source)!
	elapsed := time.sys_mono_now() - start
	return Measurement{elapsed, doc.arena.len(), doc.forms.len}
}

fn median_ns(mut values []u64) f64 {
	values.sort()
	middle := values.len / 2
	if values.len % 2 == 0 {
		return f64(values[middle - 1]) / 2 + f64(values[middle]) / 2
	}
	return f64(values[middle])
}

fn run_case(c ComparisonCase, samples int) ! {
	// Warm both paths, check input acceptance, and establish stable output sizes
	// before timing the samples. Every run uses fresh tokens or a fresh arena.
	vile_warm := measure_vile(c.source)!
	stream_warm := measure_vile_stream(c.source)!
	read_warm := measure_vile_read(c.source)!
	blip_warm := measure_blip(c.source)!
	if vile_warm.units != c.expected_tokens || stream_warm.units != c.expected_tokens
		|| read_warm.forms != c.expected_forms || blip_warm.forms != c.expected_forms {
		return error('${c.name}: unexpected output counts: Vile ${vile_warm.units} tokens, Blip ${blip_warm.forms} forms')
	}
	mut vile_times := []u64{len: samples}
	mut stream_times := []u64{len: samples}
	mut read_times := []u64{len: samples}
	mut blip_times := []u64{len: samples}
	for sample in 0 .. samples {
		mut vile := Measurement{}
		mut stream := Measurement{}
		mut read := Measurement{}
		mut blip := Measurement{}
		// Rotate all four paths through each position in the measurement order.
		if sample % 4 == 0 {
			vile = measure_vile(c.source)!
			stream = measure_vile_stream(c.source)!
			read = measure_vile_read(c.source)!
			blip = measure_blip(c.source)!
		} else if sample % 4 == 1 {
			stream = measure_vile_stream(c.source)!
			read = measure_vile_read(c.source)!
			blip = measure_blip(c.source)!
			vile = measure_vile(c.source)!
		} else if sample % 4 == 2 {
			read = measure_vile_read(c.source)!
			blip = measure_blip(c.source)!
			vile = measure_vile(c.source)!
			stream = measure_vile_stream(c.source)!
		} else {
			blip = measure_blip(c.source)!
			vile = measure_vile(c.source)!
			stream = measure_vile_stream(c.source)!
			read = measure_vile_read(c.source)!
		}
		if vile.units != vile_warm.units || stream.units != stream_warm.units || blip.units != blip_warm.units
			|| read.units != read_warm.units || read.forms != read_warm.forms
			|| blip.forms != blip_warm.forms {
			return error('${c.name}: output counts changed between samples')
		}
		vile_times[sample] = vile.nanoseconds
		stream_times[sample] = stream.nanoseconds
		read_times[sample] = read.nanoseconds
		blip_times[sample] = blip.nanoseconds
	}
	print_measurement(c, 'vile-collect', median_ns(mut vile_times), vile_warm)
	print_measurement(c, 'vile-stream', median_ns(mut stream_times), stream_warm)
	print_measurement(c, 'vile-read', median_ns(mut read_times), read_warm)
	print_measurement(c, 'blip-read', median_ns(mut blip_times), blip_warm)
}

fn print_measurement(c ComparisonCase, stage string, nanoseconds f64, warm Measurement) {
	millis := nanoseconds / 1e6
	throughput := f64(c.source.len) * 1e9 / nanoseconds / (1024 * 1024)
	println('${c.name:10} ${stage:12} ${c.source.len:9} ${millis:10.3f} ${throughput:10.2f} ${warm.units:9} ${warm.forms:9}')
}

fn main() {
	if os.args.len != 3 {
		eprintln('Run through bench/compare_blip.vsh; expected byte count and sample count')
		exit(1)
	}
	size := strconv.parse_int(os.args[1], 10, 32) or { panic(err) }
	samples := strconv.parse_int(os.args[2], 10, 32) or { panic(err) }
	if size < 1 || samples < 1 || samples > 101 {
		eprintln('bytes must be positive; samples must be between 1 and 101')
		exit(1)
	}
	println('Vile collect: source -> token array with owned spellings.')
	println('Vile stream: source -> token spans consumed one at a time; no token array or lexeme copies.')
	println('Vile read: source -> pair/vector arena with source-backed atoms; numeric conversion is deferred.')
	println('Blip read: source -> parsed datum arena, including numeric conversion and source positions.')
	println('These stages do different work; this is a front-end comparison, not an evaluator comparison.')
	println('Identical source per case; one warm-up each, ${samples} samples each, rotating order, fresh state.')
	println('Median timings include allocation/GC; exclude corpus construction, build, file I/O, and printing.')
	println('case       stage            bytes  median ms      MiB/s     units     forms')
	for c in comparison_cases(int(size)) {
		run_case(c, int(samples)) or {
			eprintln(err)
			exit(1)
		}
	}
}
