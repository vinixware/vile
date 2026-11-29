module scheme

import io
import os
import time

fn text_port_eval(mut vm VM, source string) Value {
	return vm.eval(source) or { panic('${source}: ${err}') }
}

fn text_port_error(mut vm VM, source string, fragment string) {
	if _ := vm.eval(source) {
		assert false, source
	} else {
		assert err.msg().contains(fragment), '${source}: ${err}'
	}
}

@[heap]
struct TextChunkReader {
	data  string
	chunk int
mut:
	position int
	calls    int
}

fn (mut source TextChunkReader) read(mut bytes []u8) !int {
	source.calls++
	gc_collect()
	if source.position == source.data.len { return io.Eof{} }
	count := int_min(bytes.len, int_min(source.chunk, source.data.len - source.position))
	unsafe { vmemcpy(bytes.data, source.data.str + source.position, count) }
	source.position += count
	return count
}

fn test_text_reads_share_one_cursor_across_chunks_line_endings_and_datums() {
	for chunk in [1, 2, 3, 7, 64] {
		mut vm := new()
		mut source := &TextChunkReader{ data: '\r\nλ😀\rnext\n\x00last\r42  abc', chunk: chunk }
		port := vm.input_port(source, read_size: 3) or { panic(err) }
		vm.define('p', port) or { panic(err) }
		assert vm.read_line(port) or { panic(err) }.as_string() or { panic(err) } == ''
		assert vm.peek_char(port) or { panic(err) }.as_character() or { panic(err) } == `λ`
		assert vm.read_string(port, 1) or { panic(err) }.as_string() or { panic(err) } == 'λ'
		assert vm.read_line(port) or { panic(err) }.as_string() or { panic(err) } == '😀'
		assert vm.read_line(port) or { panic(err) }.as_string() or { panic(err) } == 'next'
		assert text_port_eval(mut vm, '(read-string 0 p)').as_string() or { panic(err) } == ''
		assert vm.read_line(port) or { panic(err) }.as_string() or { panic(err) } == '\x00last'
		assert vm.read(port) or { panic(err) }.as_integer() or { panic(err) } == 42
		assert vm.read_string(port, 99) or { panic(err) }.as_string() or { panic(err) } == '  abc'
		calls := source.calls
		assert vm.read_string(port, 0) or { panic(err) }.as_string() or { panic(err) } == ''
		assert vm.read_string(port, 1) or { panic(err) }.tag == .eof
		assert vm.read_line(port) or { panic(err) }.tag == .eof
		assert vm.read(port) or { panic(err) }.tag == .eof
		assert source.calls == calls
		assert !port.input_pointer().busy
	}
}

fn test_string_ports_snapshot_inputs_and_outputs_without_aliases() {
	mut vm := new()
	text_port_eval(mut vm, r'(define source (string-copy "aλ😀"))
	 (define p (open-input-string source)) (string-set! source 0 #\z)')
	assert text_port_eval(mut vm, '(char-ready? p)').is_true()
	assert text_port_eval(mut vm, '(read-string 9 p)').as_string() or { panic(err) } == 'aλ😀'
	assert text_port_eval(mut vm, '(eof-object? (peek-char p))').is_true()
	assert text_port_eval(mut vm, '(char-ready? p)').is_true()
	text_port_eval(mut vm, r'(define out (open-output-string))
	 (display "aλ" out) (define snapshot (get-output-string out))
	 (string-set! snapshot 0 #\z) (write-char #\b out) (newline out)')
	assert text_port_eval(mut vm, '(get-output-string out)').as_string() or { panic(err) } == 'aλb\n'
	assert text_port_eval(mut vm, 'snapshot').as_string() or { panic(err) } == 'zλ'
	text_port_eval(mut vm, '(close-port out)')
	assert text_port_eval(mut vm, '(get-output-string out)').as_string() or { panic(err) } == 'aλb\n'
	assert write(text_port_eval(mut vm, '(list (port? out) (textual-port? out) (binary-port? out)
	 (input-port-open? out) (output-port-open? out) (output-port-open? p) (input-port-open? p))')) or { panic(err) } == '(#t #t #f #f #f #f #t)'
	text_port_error(mut vm, '(display "closed" out)', 'closed')
	text_port_eval(mut vm, '(close-port p) (close-port p) (close-port out)')
	assert !text_port_eval(mut vm, '(input-port-open? p)').is_true()
	assert text_port_eval(mut vm, '(eof-object? (eof-object))').is_true()
	assert !text_port_eval(mut vm, '(port? (eof-object))').is_true()
	assert !text_port_eval(mut vm, '(textual-port? 1)').is_true()
}

fn test_read_string_zero_does_not_touch_the_host_and_large_counts_do_not_preallocate() {
	mut vm := new()
	mut source := &TextChunkReader{ data: 'x', chunk: 1 }
	port := vm.input_port(source) or { panic(err) }
	assert vm.read_string(port, 0) or { panic(err) }.text() == ''
	assert source.calls == 0
	vm.define('p', port) or { panic(err) }
	vm.define('large', integer(max_int)) or { panic(err) }
	assert text_port_eval(mut vm, '(read-string large p)').text() == 'x'
	assert source.calls == 2
}

fn test_write_string_ranges_use_character_offsets_and_validate_before_output() {
	mut vm := new()
	text_port_eval(mut vm, '(define out (open-output-string))')
	vm.define('text', string_value('aλ\x00😀z')) or { panic(err) }
	text_port_eval(mut vm, '(write-string text out 1 4) (write-string text out 5 5)
	 (write-string text out 4) (write-string "!" out)')
	assert text_port_eval(mut vm, '(get-output-string out)').as_string() or { panic(err) } == 'λ\x00😀z!'
	for source in ['(write-string text out -1)', '(write-string text out 4 3)',
		'(write-string text out 0 6)', '(write-string text out 1.0)', '(write-string text out #f)',
		'(write-string #f out)', '(write-string)', '(write-string text out 0 1 2)'] {
		text_port_error(mut vm, source, '')
	}
	assert text_port_eval(mut vm, '(get-output-string out)').as_string() or { panic(err) } == 'λ\x00😀z!'
	for source in ['(read-string -1)', '(read-string 1.0)', '(read-string 1 out)', '(read-line out)',
		'(read-line 1)', '(close-port 1)', '(get-output-string (open-input-string ""))',
		'(get-output-string)', '(open-output-string 1)', '(open-input-string 1)', '(input-port-open? 1)',
		'(output-port-open? 1)', '(port?)', '(binary-port?)', '(eof-object 1)'] {
		text_port_error(mut vm, source, '')
	}
}

fn test_text_port_host_storage_ownership_gc_and_large_reads() {
	mut vm := new()
	mut original := ('λ😀\x00'.repeat(25000) + '\n42').clone()
	port := vm.open_input_string(original) or { panic(err) }
	unsafe { original.free() }
	gc_collect()
	line := vm.read_line(port) or { panic(err) }
	assert line.string_pointer().length == 75000
	assert line.text() == 'λ😀\x00'.repeat(25000)
	assert vm.read(port) or { panic(err) }.as_integer() or { panic(err) } == 42
	assert vm.read_line(port) or { panic(err) }.tag == .eof
	out := vm.open_output_string() or { panic(err) }
	vm.define('out', out) or { panic(err) }
	vm.define('line', line) or { panic(err) }
	text_port_eval(mut vm, '(write-string line out)')
	snapshot := vm.get_output_string(out) or { panic(err) }
	vm.close_output_port(out) or { panic(err) }
	gc_collect()
	assert snapshot.text() == line.text()
	assert vm.get_output_string(out) or { panic(err) }.text() == line.text()
	mut other := new()
	for value in [port, out] {
		other.define('foreign', value) or { panic(err) }
		for source in ['(close-port foreign)', '(input-port-open? foreign)',
			'(output-port-open? foreign)', '(get-output-string foreign)', '(read-line foreign)',
			'(flush-output-port foreign)'] {
			text_port_error(mut other, source, '')
		}
	}
}

fn test_text_reads_report_invalid_utf8_without_poisoning_port_guards() {
	for bytes in [[u8(0xff)], [u8(0xc2)], [u8(0xe0), 0x80, 0x80], [u8(0xed), 0xa0, 0x80]] {
		mut vm := new()
		text := bytes.bytestr()
		port := vm.open_input_string('\r' + text) or { panic(err) }
		assert vm.read_line(port) or { panic(err) }.text() == ''
		for _ in 0 .. 2 {
			if _ := vm.read_line(port) {
				assert false
			} else {
				assert err.msg().contains('UTF-8')
			}
			assert !port.input_pointer().busy
		}
		vm.close_input_port(port) or { panic(err) }
	}
}

@[heap]
struct TextFlushWriter {
mut:
	bytes   []u8
	flushes int
	fail    bool
}

fn (mut sink TextFlushWriter) write(bytes []u8) !int {
	sink.bytes << bytes
	return bytes.len
}

fn (mut sink TextFlushWriter) flush() ! {
	sink.flushes++
	gc_collect()
	if sink.fail { return failure('test flush failure') }
}

fn test_flush_output_port_handles_host_capabilities_failures_and_files() {
	mut vm := new()
	mut sink := &TextFlushWriter{}
	port := vm.output_port(sink) or { panic(err) }
	vm.set_output_port(port) or { panic(err) }
	text_port_eval(mut vm, '(display "pending") (flush-output-port)')
	assert sink.flushes == 1 && sink.bytes.bytestr() == 'pending'
	sink.fail = true
	text_port_error(mut vm, '(flush-output-port)', 'test flush failure')
	assert !port.output_pointer().busy
	sink.fail = false
	vm.flush_output_port(port) or { panic(err) }
	assert sink.flushes == 3
	vm.close_output_port(port) or { panic(err) }
	text_port_error(mut vm, '(flush-output-port)', 'closed')
	root := os.join_path(os.temp_dir(), 'vile-text-ports-${os.getpid()}-${time.sys_mono_now()}')
	os.mkdir_all(root) or { panic(err) }
	defer { os.rmdir_all(root) or {} }
	path := os.join_path(root, 'flushed')
	out := vm.open_output_file(path) or { panic(err) }
	vm.set_output_port(out) or { panic(err) }
	text_port_eval(mut vm, '(write-string "aλ") (flush-output-port)')
	assert os.read_file(path) or { panic(err) } == 'aλ'
	assert !out.output_pointer().closed
	text_port_eval(mut vm, '(write-string "b") (flush-output-port)')
	assert os.read_file(path) or { panic(err) } == 'aλb'
	vm.close_output_port(out) or { panic(err) }
	vm.flush_output_port(vm.open_output_string() or { panic(err) }) or { panic(err) }
}
