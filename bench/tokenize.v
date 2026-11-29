module main

import lexer
import os
import time

struct Case {
	name   string
	source string
}

fn main() {
	size := if os.args.len > 1 { os.args[1].int() } else { 65536 }
	if size <= 0 {
		eprintln('size must be a positive byte count')
		exit(1)
	}
	form := '(define (square x) (+ (* x x) 123))\n'
	identifiers := 'alpha betaGamma list->vector a.b c@d set! + - ... <= call/cc x9\n'
	identifier_bytes := 'Ab9!\$%&*/:<=>?^_~+-.@'
	cases := [
		Case{'identifier', 'a'.repeat(size)},
		Case{'varied-id', identifier_bytes.repeat(size / identifier_bytes.len + 1)},
		Case{'short-ids', identifiers.repeat(size / identifiers.len + 1)},
		Case{'integer', '9'.repeat(size)},
		Case{'string', '"' + 'x'.repeat(size) + '"'},
		Case{'comment', ';' + 'x'.repeat(size)},
		Case{'mixed', form.repeat(size / form.len + 1)},
	]
	for c in cases {
		benchmark_case(c, false)
		benchmark_case(c, true)
	}
}

fn count_spans(source string) !int {
	mut scanner := lexer.new_scanner(source)!
	mut count := 0
	for {
		span := scanner.next()!
		count++
		if span.kind == .eof {
			return count
		}
	}
	return count
}

fn benchmark_case(c Case, streaming bool) {
	mut samples := [3]u64{}
	mut count := 0
	for sample in 0 .. 3 {
		start := time.sys_mono_now()
		if streaming {
			count = count_spans(c.source) or { panic(err) }
		} else {
			tokens := lexer.tokenize(c.source) or { panic(err) }
			count = tokens.len
		}
		elapsed := time.sys_mono_now() - start
		samples[sample] = elapsed
	}
	samples.sort()
	elapsed := samples[1]
	millis := f64(elapsed) / 1e6
	throughput := f64(c.source.len) * 1e9 / f64(elapsed) / (1024 * 1024)
	mode := if streaming { 'stream' } else { 'collect' }
	println('${c.name:10} ${mode:7} ${c.source.len:8} bytes ${count:7} tokens ${millis:10.3f} ms ${throughput:9.2f} MiB/s')
}
