module main

import os
import reader
import strconv
import time

struct ReaderCase {
	name   string
	source string
}

fn reader_cases(size int) []ReaderCase {
	mixed := '(define (square x) (+ (* x x) 123))\n'
	nested := '('.repeat(64) + 'x' + ')'.repeat(64) + '\n'
	vectors := '#(a #(b c) d #() #(e #(f) g) h)\n'
	quoted := "'`(alpha ,beta ,@gamma)\n"
	short_strings := '(list "short" "abc" "" "a b c")\n'
	comment_lines := '; ' + 'comment text '.repeat(6) + '\r\n(+ 1 2)\n'
	escaped_strings := '(list "' + 'ordinary text '.repeat(6) + r'\"\\' + '")\n'
	unicode_strings := '(list "' + 'λ😀 ordinary text '.repeat(6) + '")\n'
	identifiers := '(alpha betaGamma list->vector a.b c@d set! + - ... <= call/cc x9)\n'
	identifier_bytes := 'Ab9!\$%&*/:<=>?^_~+-.@'
	return [
		ReaderCase{'mixed', mixed.repeat(size / mixed.len + 1)},
		ReaderCase{'flat-list', '(' + 'a '.repeat(size / 2) + ')'},
		ReaderCase{'flat-vector', '#(' + '1 '.repeat(size / 2) + ')'},
		ReaderCase{'nested-list', nested.repeat(size / nested.len + 1)},
		ReaderCase{'nested-vector', vectors.repeat(size / vectors.len + 1)},
		ReaderCase{'quoted', quoted.repeat(size / quoted.len + 1)},
		ReaderCase{'atoms', 'name 123 #t '.repeat(size / 12 + 1)},
		ReaderCase{'identifier', 'a'.repeat(size)},
		ReaderCase{'varied-id', identifier_bytes.repeat(size / identifier_bytes.len + 1)},
		ReaderCase{'short-ids', identifiers.repeat(size / identifiers.len + 1)},
		ReaderCase{'string', '"' + 'x'.repeat(size) + '"'},
		ReaderCase{'comment', ';' + 'x'.repeat(size) + '\n'},
		ReaderCase{'short-strings', short_strings.repeat(size / short_strings.len + 1)},
		ReaderCase{'comment-lines', comment_lines.repeat(size / comment_lines.len + 1)},
		ReaderCase{'escaped-string', escaped_strings.repeat(size / escaped_strings.len + 1)},
		ReaderCase{'unicode-string', unicode_strings.repeat(size / unicode_strings.len + 1)},
	]
}

fn median(mut values []u64) f64 {
	values.sort()
	index := values.len / 2
	if values.len % 2 == 0 {
		return f64(values[index - 1]) / 2 + f64(values[index]) / 2
	}
	return f64(values[index])
}

fn benchmark(c ReaderCase, samples int) ! {
	warm := reader.read_all(c.source)!
	mut read_times := []u64{len: samples}
	mut write_times := []u64{len: samples}
	mut output_bytes := 0
	for sample in 0 .. samples {
		start := time.sys_mono_now()
		doc := reader.read_all(c.source)!
		read_times[sample] = time.sys_mono_now() - start
		if doc.forms.len != warm.forms.len || doc.arena.len() != warm.arena.len() {
			return error('${c.name}: output counts changed')
		}
		write_start := time.sys_mono_now()
		mut printed := 0
		for root in doc.forms {
			text := doc.arena.write(root)!
			printed += text.len
		}
		write_times[sample] = time.sys_mono_now() - write_start
		if sample > 0 && printed != output_bytes {
			return error('${c.name}: printer size changed')
		}
		output_bytes = printed
	}
	read_ns := median(mut read_times)
	write_ns := median(mut write_times)
	read_ms := read_ns / 1e6
	write_ms := write_ns / 1e6
	throughput := f64(c.source.len) * 1e9 / read_ns / (1024 * 1024)
	println('${c.name:14} ${c.source.len:9} ${warm.arena.len():8} ${warm.forms.len:7} ${warm.arena.storage_bytes():10} ${read_ms:10.3f} ${throughput:10.2f} ${write_ms:10.3f} ${output_bytes:9}')
}

fn main() {
	size := strconv.parse_int(if os.args.len > 1 { os.args[1] } else { '65536' }, 10, 32) or { panic(err) }
	samples := strconv.parse_int(if os.args.len > 2 { os.args[2] } else { '9' }, 10, 32) or { panic(err) }
	if size < 128 || samples < 1 || samples > 101 {
		eprintln('Usage: reader benchmark [bytes >= 128] [samples: 1..101]')
		exit(1)
	}
	println('Fresh arenas; one warm-up, ${samples} samples; median in-memory read and write measured separately.')
	println('Arena bytes include reserved node/vector/line buffers; exclude source, roots, scratch and allocator metadata.')
	println('case               bytes    nodes   forms arena bytes    read ms  read MiB/s   write ms   printed')
	for c in reader_cases(int(size)) {
		benchmark(c, int(samples)) or { panic(err) }
	}
}
