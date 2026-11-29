module main

import arena
import io
import os
import scheme
import time

@[heap]
struct PreparedReader {
	text  string
	chunk int
mut:
	position int
}

fn (mut source PreparedReader) read(mut destination []u8) !int {
	if source.position == source.text.len { return io.Eof{} }
	mut count := source.text.len - source.position
	if count > source.chunk { count = source.chunk }
	if count > destination.len { count = destination.len }
	unsafe { vmemcpy(destination.data, source.text.str + source.position, count) }
	source.position += count
	return count
}

fn measure(name string, text string, count int, streaming bool) {
	mut region := arena.new()
	region.push()
	mut vm := scheme.new()
	mut source := &PreparedReader{ text: text, chunk: 17 }
	input := if streaming {
		vm.input_port(source, read_size: 31) or { panic(err) }
	} else {
		vm.open_input_string(text) or { panic(err) }
	}
	// Streaming storage is prepared inside the region before measuring reads.
	vm.peek_char(input) or { panic(err) }
	before := region.used()
	start := time.sys_mono_now()
	mut checksum := u64(0)
	for _ in 0 .. count {
		value := vm.read(input) or { panic(err) }
		checksum += u64(value.kind())
	}
	elapsed := time.sys_mono_now() - start
	bytes := region.used() - before
	region.pop()
	region.free()
	println('${name}\t${count}\t${bytes}\t${checksum}')
	if os.args.contains('--time') { eprintln('${name}\t${elapsed} ns') }
}

fn main() {
	measure('integers-memory', '123 '.repeat(1000), 1000, false)
	measure('integers-stream', '123 '.repeat(1000), 1000, true)
	measure('identifiers-memory', 'Hello '.repeat(1000), 1000, false)
	measure('identifiers-stream', 'Hello '.repeat(1000), 1000, true)
	measure('strings-memory', ('"' + 'a'.repeat(128) + '"').repeat(1000), 1000, false)
	measure('strings-stream', ('"' + 'a'.repeat(128) + '"').repeat(1000), 1000, true)
	measure('lists-memory', '(1 2 3)'.repeat(1000), 1000, false)
	measure('line-trivia-stream', ('; ' + 'comment '.repeat(100) + '\n').repeat(100) + '42 ', 1, true)
	if os.args.contains('--extensions') {
		measure('block-trivia-stream', '#|' + ('comment #| nested |# λ\r\n').repeat(10000) + '|#42 ', 1, true)
		measure('datum-comment-stream', '#;(' + ('x ').repeat(100000) + ') 42 ', 1, true)
		measure('escaped-identifiers-stream', r'|A\x0;B| '.repeat(1000), 1000, true)
		measure('labelled-cycles-stream', '#1=(x . #1#) '.repeat(1000), 1000, true)
	}
}
