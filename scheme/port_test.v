module scheme

import io

@[heap]
struct PortTestReader {
	data    []u8
	chunk   int = 4096
	collect bool
mut:
	position  int
	calls     int
	bad_count int
	zero_eof  bool
}

fn (mut source PortTestReader) read(mut destination []u8) !int {
	source.calls++
	if source.collect { gc_collect() }
	if source.bad_count == 1 { return -1 }
	if source.bad_count == 2 { return destination.len + 1 }
	if source.position == source.data.len {
		if source.zero_eof { return 0 }
		return io.Eof{}
	}
	count := int_min(destination.len, int_min(source.chunk, source.data.len - source.position))
	copy(mut destination[..count], source.data[source.position..source.position + count])
	source.position += count
	return count
}

@[heap]
struct PortTestWriter {
	chunk   int = 4096
	collect bool
mut:
	data      []u8
	calls     int
	bad_count int
}

fn (mut sink PortTestWriter) write(bytes []u8) !int {
	sink.calls++
	if sink.collect { gc_collect() }
	if sink.bad_count == 1 { return 0 }
	if sink.bad_count == 2 { return -1 }
	if sink.bad_count == 3 { return bytes.len + 1 }
	count := int_min(sink.chunk, bytes.len)
	sink.data << bytes[..count]
	return count
}

fn test_character_ports_decode_split_utf8_and_peek_without_consuming_or_reading_again() {
	text := '\x00aλ😀\r\n\t' + rune(0x7ff).str() + rune(0x800).str() + rune(0xd7ff).str() + rune(0xe000).str() + rune(0xffff).str() + rune(0x10000).str() + rune(0x10ffff).str()
	for chunk in [1, 2, 3, 4, 7, 64] {
		for read_size in [1, 2, 3, 8] {
			mut source := &PortTestReader{ data: text.bytes(), chunk: chunk }
			mut vm := new()
			port := vm.input_port(source, read_size: read_size) or { panic(err) }
			for expected in text.runes() {
				assert vm.peek_char(port) or { panic(err) }.as_character() or { panic(err) } == expected
				calls := source.calls
				assert vm.peek_char(port) or { panic(err) }.as_character() or { panic(err) } == expected
				assert vm.read_char(port) or { panic(err) }.as_character() or { panic(err) } == expected
				assert source.calls == calls
			}
			assert vm.read_char(port) or { panic(err) }.tag == .eof
			calls := source.calls
			assert vm.peek_char(port) or { panic(err) }.tag == .eof
			assert vm.read_char(port) or { panic(err) }.tag == .eof
			assert source.calls == calls
		}
	}
}

fn test_invalid_and_incomplete_utf8_is_rejected_at_the_character_being_read() {
	for bytes in [
		[u8(0x80)],
		[u8(0xc0), 0x80],
		[u8(0xc1), 0xbf],
		[u8(0xc2)],
		[u8(0xe0), 0x80, 0x80],
		[u8(0xed), 0xa0, 0x80],
		[u8(0xe1), 0x80],
		[u8(0xf0), 0x80, 0x80, 0x80],
		[u8(0xf4), 0x90, 0x80, 0x80],
		[u8(0xf5), 0x80, 0x80, 0x80],
		[u8(0xf0), 0x9f, 0x98],
		[u8(0xe1), 0x41, 0x80],
	] {
		for chunk in [1, 8] {
			mut data := [u8(`a`)]
			data << bytes
			mut source := &PortTestReader{ data: data, chunk: chunk }
			mut vm := new()
			port := vm.input_port(source) or { panic(err) }
			assert vm.read_char(port) or { panic(err) }.as_character() or { panic(err) } == `a`
			if _ := vm.read_char(port) {
				assert false, '${bytes}'
			} else {
				assert err.msg().contains('UTF-8'), err.msg()
			}
			assert !port.input_pointer().busy
		}
	}
}

fn test_current_port_selection_predicates_closed_state_and_vm_ownership() {
	mut vm := new()
	assert isnil(vm.ports)
	mut source := &PortTestReader{ data: 'a'.bytes(), zero_eof: true }
	mut sink := &PortTestWriter{}
	input := vm.input_port(source) or { panic(err) }
	output := vm.output_port(sink) or { panic(err) }
	assert isnil(vm.ports)
	vm.set_input_port(input) or { panic(err) }
	vm.set_output_port(output) or { panic(err) }
	vm.define('input', input) or { panic(err) }
	vm.define('output', output) or { panic(err) }
	assert write(vm.eval('(list (input-port? input) (output-port? input) (output-port? output) (input-port? output) (eq? input (current-input-port)) (eq? output (current-output-port)))') or { panic(err) }) or { panic(err) } == '(#t #f #t #f #t #t)'
	assert vm.eval('(read-char)') or { panic(err) }.as_character() or { panic(err) } == `a`
	assert vm.eval('(eof-object? (read-char input))') or { panic(err) }.is_true()
	vm.eval('(close-input-port input) (close-output-port output)') or { panic(err) }
	vm.close_input_port(input) or { panic(err) }
	vm.close_output_port(output) or { panic(err) }
	// Selecting a port is independent of using it. Restoring an earlier
	// selection remains valid even if that port was closed in the meantime.
	vm.set_input_port(input) or { panic(err) }
	vm.set_output_port(output) or { panic(err) }
	assert vm.eval('(input-port? input)') or { panic(err) }.is_true()
	assert write(input) or { panic(err) } == '#<closed-input-port>'
	assert write(output) or { panic(err) } == '#<closed-output-port>'
	for source_text in ['(read-char input)', '(peek-char input)', '(write-char #\\a output)',
		'(display 1 output)', '(write 1 output)', '(newline output)'] {
		if _ := vm.eval(source_text) {
			assert false, source_text
		} else {
			assert err.msg().contains('closed'), err.msg()
		}
	}
	mut other := new()
	other.define('foreign', input) or { panic(err) }
	assert other.eval('(input-port? foreign)') or { panic(err) }.is_true()
	if _ := other.eval('(close-input-port foreign)') {
		assert false
	} else {
		assert err.msg().contains('another VM')
	}
	mut live_source := &PortTestReader{ data: 'x'.bytes() }
	live := vm.input_port(live_source) or { panic(err) }
	if _ := other.set_input_port(live) {
		assert false
	} else {
		assert err.msg().contains('another VM')
	}
}

fn test_output_ports_retry_short_writes_and_display_strings_and_characters_inside_containers() {
	mut vm := new()
	mut sink := &PortTestWriter{ chunk: 1 }
	output := vm.output_port(sink) or { panic(err) }
	vm.set_output_port(output) or { panic(err) }
	vm.eval('(display (list "hello" #\\λ (vector "world" #\\space))) (newline) (write (list "hello" #\\λ (vector "world" #\\space)))') or { panic(err) }
	assert sink.data.bytestr() == '(hello λ #(world  ))\n("hello" #\\λ #("world" #\\space))'
	mut chars := &PortTestWriter{ chunk: 1 }
	char_output := vm.output_port(chars) or { panic(err) }
	write_char := vm.lookup('write-char') or { panic(err) }
	text := '\x00aλ😀' + rune(0x7ff).str() + rune(0x800).str() + rune(0x10ffff).str()
	for c in text.runes() {
		vm.call(write_char, [character(c) or { panic(err) }, char_output]) or { panic(err) }
	}
	assert chars.data.bytestr() == text
}

fn test_bad_reader_and_writer_counts_leave_ports_usable_after_errors() {
	mut vm := new()
	for mode in [1, 2] {
		mut source := &PortTestReader{ data: 'x'.bytes(), bad_count: mode }
		input := vm.input_port(source) or { panic(err) }
		if _ := vm.read_char(input) {
			assert false
		} else {
			assert err.msg().contains('invalid byte count')
		}
		source.bad_count = 0
		assert vm.read_char(input) or { panic(err) }.as_character() or { panic(err) } == `x`
	}
	for mode in [1, 2, 3] {
		mut sink := &PortTestWriter{ bad_count: mode }
		output := vm.output_port(sink) or { panic(err) }
		vm.set_output_port(output) or { panic(err) }
		if _ := vm.eval('(write-char #\\x)') {
			assert false
		} else {
			assert err.msg().contains('invalid byte count')
		}
		sink.bad_count = 0
		vm.eval('(write-char #\\y)') or { panic(err) }
		assert sink.data.bytestr() == 'y'
	}
}

@[heap]
struct PortReenterWriter {
	vm     &VM
	escape bool
mut:
	first    bool = true
	saw_busy bool
	data     []u8
}

fn (mut sink PortReenterWriter) write(bytes []u8) !int {
	if sink.first {
		sink.first = false
		if sink.escape { sink.vm.eval('(escape 42)')! }
		previous := sink.vm.current_output_port()!
		mut alternate := &PortTestWriter{}
		temporary := sink.vm.output_port(alternate)!
		sink.vm.set_output_port(temporary)!
		sink.vm.eval('(write-char #\\a)')!
		sink.vm.set_output_port(previous)!
		assert alternate.data.bytestr() == 'a'
		assert sink.vm.eval('(+ 20 22)')!.as_integer()! == 42
		if _ := sink.vm.eval('(write-char #\\x)') {
			return failure('same-port recursive write unexpectedly succeeded')
		} else {
			sink.saw_busy = err.msg().contains('already active')
		}
	}
	sink.data << bytes
	return bytes.len
}

fn test_writer_callbacks_can_reenter_the_vm_and_continuation_escape_releases_the_port() {
	mut vm := new()
	mut sink := &PortReenterWriter{ vm: vm }
	output := vm.output_port(sink) or { panic(err) }
	vm.set_output_port(output) or { panic(err) }
	vm.eval('(write-char #\\λ)') or { panic(err) }
	assert sink.saw_busy && sink.data.bytestr() == 'λ'
	mut escape_sink := &PortReenterWriter{ vm: vm, escape: true }
	escape_output := vm.output_port(escape_sink) or { panic(err) }
	vm.set_output_port(escape_output) or { panic(err) }
	assert vm.eval('(define escape #f) (call/cc (lambda (k) (set! escape k) (write-char #\\x) 0))') or { panic(err) }.as_integer() or { panic(err) } == 42
	assert !escape_output.output_pointer().busy
	vm.eval('(write-char #\\y)') or { panic(err) }
	assert escape_sink.data.bytestr() == 'y'
}

fn test_active_port_buffers_and_stack_encoded_characters_survive_gc_in_host_callbacks() {
	mut vm := new()
	mut source := &PortTestReader{ data: 'aλ😀'.bytes(), chunk: 1, collect: true }
	input := vm.input_port(source, read_size: 1) or { panic(err) }
	mut sink := &PortTestWriter{ chunk: 1, collect: true }
	output := vm.output_port(sink) or { panic(err) }
	write_char := vm.lookup('write-char') or { panic(err) }
	for expected in 'aλ😀'.runes() {
		value := vm.read_char(input) or { panic(err) }
		assert value.as_character() or { panic(err) } == expected
		vm.call(write_char, [value, output]) or { panic(err) }
	}
	assert sink.data.bytestr() == 'aλ😀'
}

fn test_port_arity_types_and_invalid_input_configuration_report_errors() {
	mut vm := new()
	for source in ['(input-port?)', '(output-port? 1 2)', '(eof-object?)', '(current-input-port 1)',
		'(current-output-port 1)', '(close-input-port 1)', '(close-output-port 1)', '(read-char 1)',
		'(peek-char 1)', '(newline 1)', '(write-char 1)', '(write)', '(display)', '(write 1 2 3)'] {
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err is EvalError, '${source}: ${err}'
		}
	}
	mut source := &PortTestReader{ data: []u8{} }
	for size in [-1, 0] {
		if _ := vm.input_port(source, read_size: size) {
			assert false
		} else {
			assert err is EvalError
		}
	}
}

fn test_default_standard_port_descriptors_survive_gc_and_keep_their_identity() {
	mut vm := new()
	input := vm.current_input_port() or { panic(err) }
	output := vm.current_output_port() or { panic(err) }
	gc_collect()
	assert input.tag == .input_port && output.tag == .output_port
	assert eqv(vm.current_input_port() or { panic(err) }, input)
	assert eqv(vm.current_output_port() or { panic(err) }, output)
	assert input.input_pointer().file.is_opened
	assert output.output_pointer().file.is_opened
	vm.close_input_port(input) or { panic(err) }
	vm.close_output_port(output) or { panic(err) }
	// Closing these wrappers leaves the process's borrowed stdio handles open.
	assert input.input_pointer().file.is_opened
	assert output.output_pointer().file.is_opened
}

@[heap]
struct MutatingDisplayWriter {
mut:
	vm      &VM
	data    []u8
	changed bool
}

fn (mut sink MutatingDisplayWriter) write(bytes []u8) !int {
	if !sink.changed {
		sink.changed = true
		// Replacing the only Scheme reference to the old byte allocation must
		// not invalidate the output operation's borrowed snapshot.
		sink.vm.eval('(string-fill! text #\\x)')!
		gc_collect()
	}
	count := int_min(bytes.len, 3)
	sink.data << bytes[..count]
	return count
}

fn test_display_borrows_a_stable_string_snapshot_through_mutation_gc_and_short_writes() {
	mut vm := new()
	mut sink := &MutatingDisplayWriter{ vm: vm }
	out := vm.output_port(sink) or { panic(err) }
	vm.define('out', out) or { panic(err) }
	original := 'λ😀\x00'.repeat(100)
	vm.define('text', string_value(original)) or { panic(err) }
	vm.eval('(display text out)') or { panic(err) }
	assert sink.data == original.bytes()
	assert vm.lookup('text') or { panic(err) }.as_string() or { panic(err) } == 'x'.repeat(300)
}
