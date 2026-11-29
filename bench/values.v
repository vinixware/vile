module main

import os
import reader
import strconv
import time

struct ValueCase {
	name     string
	source   string
	expected string
	symbol   bool
}

fn value_cases(size int) []ValueCase {
	plain := 'x'.repeat(size)
	dense := 'a"b\\'.repeat(size / 4 + 1)
	unicode := 'λ😀 ordinary '.repeat(size / 16 + 1)
	mixed := 'AbCdEf_123-'.repeat(size / 11 + 1)
	return [
		ValueCase{'plain-string', '"' + plain + '"', plain, false},
		ValueCase{'escape-end', '"' + plain + r'\"' + '"', plain + '"', false},
		ValueCase{'escape-dense', '"' + dense.replace('\\', '\\\\').replace('"', '\\"') + '"', dense, false},
		ValueCase{'unicode-string', '"' + unicode + '"', unicode, false},
		ValueCase{'lower-symbol', plain, plain, true},
		ValueCase{'upper-end', plain + 'Z', plain + 'z', true},
		ValueCase{'mixed-symbol', mixed, mixed.to_lower_ascii(), true},
	]
}

fn decoded_value(c ValueCase, doc reader.Document) !string {
	return if c.symbol {
		doc.arena.symbol_name(doc.forms[0])!
	} else {
		doc.arena.string_value(doc.forms[0])!
	}
}

fn run_value_case(c ValueCase, samples int) ! {
	doc := reader.read_all(c.source)!
	warm := decoded_value(c, doc)!
	if warm != c.expected { return error('${c.name}: incorrect decoded value') }
	mut times := []u64{len: samples}
	for sample in 0 .. samples {
		start := time.sys_mono_now()
		value := decoded_value(c, doc)!
		times[sample] = time.sys_mono_now() - start
		// Compare outside the timed region; consume the entire result and check
		// ownership-compatible, NUL-terminated output, including embedded bytes.
		if value != c.expected || unsafe { value.str[value.len] } != 0 {
			return error('${c.name}: decoded value changed')
		}
	}
	times.sort()
	middle := samples / 2
	ns := if samples % 2 == 0 {
		f64(times[middle - 1]) / 2 + f64(times[middle]) / 2
	} else {
		f64(times[middle])
	}
	println('${c.name:15} ${c.source.len:9} ${c.expected.len:9} ${ns / 1e3:12.3f} ${f64(c.expected.len) * 1e9 / ns / (1024 * 1024):12.2f}')
}

fn main() {
	size := strconv.parse_int(if os.args.len > 1 { os.args[1] } else { '65536' }, 10, 32) or { panic(err) }
	samples := strconv.parse_int(if os.args.len > 2 { os.args[2] } else { '31' }, 10, 32) or { panic(err) }
	if size < 1 || samples < 1 || samples > 101 {
		eprintln('Usage: values benchmark [bytes >= 1] [samples: 1..101]')
		exit(1)
	}
	println('Parse once outside timing; fresh decoded strings; one warm-up; ${samples} samples; allocation/GC included.')
	println('case               source   decoded    median us        MiB/s')
	for c in value_cases(int(size)) { run_value_case(c, int(samples)) or { panic(err) } }
}
