module main

import crypto.sha256
import lexer
import os
import reader
import time

struct ExtensionCase {
	name   string
	source string
}

fn extension_cases(size int, extended bool, keywords bool) []ExtensionCase {
	mixed := '(define (square x) (+ (* x x) 123))\n'
	escaped := r'ab\\cd\"ef'
	mut cases := [
		ExtensionCase{'ascii-identifier', 'a'.repeat(size)},
		ExtensionCase{'ascii-integer', '9'.repeat(size)},
		ExtensionCase{'ascii-string', '"' + 'x'.repeat(size) + '"'},
		ExtensionCase{'escaped-string', '"' + escaped.repeat(size / escaped.len + 1) + '"'},
		ExtensionCase{'line-comment', ';' + 'x'.repeat(size) + '\n'},
		ExtensionCase{'unicode-string', '"' + 'λ😀x'.repeat(size / 7 + 1) + '"'},
		ExtensionCase{'ascii-mixed', mixed.repeat(size / mixed.len + 1)},
	]
	if extended {
		for name, unit in {
			'bytevectors':         '#u8(0 1 127 255)\n'
			'nested-comments':     '#|'.repeat(64) + 'ignored' + '|#'.repeat(64) + ' 1\n'
			'shared':              '(#1=(a b) #1#)\n'
			'cyclic':              '#1=(a . #1#)\n'
			'unicode-identifiers': 'Straße K Σςσ λ\n'
			'escaped-identifiers': r'|\x0;Name| \x41;bc' + '\n'
		} {
			cases << ExtensionCase{name, unit.repeat(size / unit.len + 1)}
		}
		cases << ExtensionCase{'datum-comment', '#;(' + 'name '.repeat(size / 5 + 1) + ') kept'}
	}
	if keywords {
		cases << ExtensionCase{'keyword-long', '#:' + 'a'.repeat(size)}
		for name, unit in {
			'keyword-atoms':    '#:name '
			'keyword-lists':    '(#:name #:|space name| #:ΣTRASSE)\n'
			'keyword-comments': '#;#:ignored #:kept\n'
		} {
			cases << ExtensionCase{name, unit.repeat(size / unit.len + 1)}
		}
	}
	return cases
}

fn extension_count_tokens(source string) !int {
	mut scanner := lexer.new_scanner(source)!
	mut count := 0
	for {
		t := scanner.next()!
		count++
		if t.kind == .eof { return count }
	}
	return count
}

fn extension_median(mut values []u64) u64 {
	values.sort()
	return values[values.len / 2]
}

fn main() {
	size := if os.args.len > 1 { os.args[1].int() } else { 1048576 }
	samples := if os.args.len > 2 { os.args[2].int() } else { 15 }
	if size < 128 || samples < 1 || samples > 101 || samples % 2 == 0 {
		panic('usage: reader_extensions [bytes>=128] [odd samples 1..101] [--extended] [--keywords] [--check]')
	}
	check := os.args.contains('--check')
	for c in extension_cases(size, os.args.contains('--extended'), os.args.contains('--keywords')) {
		warm := reader.read_all(c.source) or { panic(c.name + ': ' + err.msg()) }
		tokens := extension_count_tokens(c.source) or { panic(err.msg()) }
		digest := sha256.hexhash(c.source)
		if check {
			println('{"case":"${c.name}","bytes":${c.source.len},"sha256":"${digest}","tokens":${tokens},"nodes":${warm.arena.len()},"forms":${warm.forms.len},"arena_bytes":${warm.arena.storage_bytes()},"measurement":false}')
			continue
		}
		mut scan_times := []u64{len: samples}
		mut read_times := []u64{len: samples}
		for i in 0 .. samples {
			start := time.sys_mono_now()
			count := extension_count_tokens(c.source) or { panic(err.msg()) }
			scan_times[i] = time.sys_mono_now() - start
			if count != tokens { panic('${c.name}: token count changed') }
			read_start := time.sys_mono_now()
			d := reader.read_all(c.source) or { panic(err.msg()) }
			read_times[i] = time.sys_mono_now() - read_start
			if d.forms.len != warm.forms.len || d.arena.len() != warm.arena.len() {
				panic('${c.name}: reader counts changed')
			}
		}
		scan_ns := extension_median(mut scan_times)
		read_ns := extension_median(mut read_times)
		println('{"case":"${c.name}","bytes":${c.source.len},"sha256":"${digest}","tokens":${tokens},"nodes":${warm.arena.len()},"forms":${warm.forms.len},"samples":${samples},"scan_ns":${scan_ns},"read_ns":${read_ns}}')
	}
}
