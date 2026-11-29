module scheme

import arena

@[heap]
struct CombinedHostReader {
	text string
mut:
	position  int
	reads     int
	positions int
}

fn (mut source CombinedHostReader) read(mut destination []u8) !int {
	source.reads++
	count := int_min(destination.len, source.text.len - source.position)
	if count > 0 { unsafe { vmemcpy(destination.data, source.text.str + source.position, count) } }
	source.position += count
	return count
}

fn (mut source CombinedHostReader) port_position() !i64 {
	source.positions++
	return source.position
}

@[heap]
struct CombinedHostWriter {
mut:
	bytes     []u8
	writes    int
	positions int
}

fn (mut sink CombinedHostWriter) write(bytes []u8) !int {
	sink.writes++
	sink.bytes << bytes
	return bytes.len
}

fn (mut sink CombinedHostWriter) port_position() !i64 {
	sink.positions++
	return sink.bytes.len
}

fn test_combined_host_binary_peek_write_and_read_keep_independent_rx_bytes() {
	mut vm := new()
	mut source := &CombinedHostReader{ text: 'RX' }
	mut sink := &CombinedHostWriter{}
	p := vm.input_output_port(source, sink, binary: true, read_size: 32) or { panic(err.msg()) }
	vm.define('p', p) or { panic(err.msg()) }
	assert write(vm.eval('(list (port? p) (input-port? p) (output-port? p) (binary-port? p) (textual-port? p))') or { panic(err.msg()) }) or { panic(err.msg()) } == '(#t #t #t #t #f)'
	assert vm.peek_u8(p) or { panic(err.msg()) }.whole() == `R`
	assert source.reads == 1
	vm.write_u8(p, `W`) or { panic(err.msg()) }
	assert vm.read_u8(p) or { panic(err.msg()) }.whole() == `R`
	assert vm.read_u8(p) or { panic(err.msg()) }.whole() == `X`
	assert source.reads == 1
	assert vm.read_u8(p) or { panic(err.msg()) }.tag == .eof
	assert sink.bytes == [u8(`W`)]
	assert vm.eval('(and (input-port-open? p) (output-port-open? p))') or { panic(err.msg()) }.is_true()
	vm.close_port(p) or { panic(err.msg()) }
}

fn test_combined_host_input_half_close_keeps_output_and_type_identity() {
	mut vm := new()
	mut source := &CombinedHostReader{ text: 'RX' }
	mut sink := &CombinedHostWriter{}
	p := vm.input_output_port(source, sink, binary: true) or { panic(err.msg()) }
	vm.define('p', p) or { panic(err.msg()) }
	vm.peek_u8(p) or { panic(err.msg()) }
	vm.close_input_port(p) or { panic(err.msg()) }
	vm.close_input_port(p) or { panic(err.msg()) }
	assert vm.eval('(and (input-port? p) (output-port? p) (not (input-port-open? p)) (output-port-open? p))') or { panic(err.msg()) }.is_true()
	if _ := vm.read_u8(p) {
		assert false
	}
	vm.write_u8(p, `W`) or { panic(err.msg()) }
	assert source.reads == 1 && sink.bytes == [u8(`W`)]
	vm.close_port(p) or { panic(err.msg()) }
	vm.close_port(p) or { panic(err.msg()) }
	assert vm.eval('(and (input-port? p) (output-port? p) (not (input-port-open? p)) (not (output-port-open? p)))') or { panic(err.msg()) }.is_true()
	assert write(p) or { panic(err.msg()) } == '#<closed-input/output-port>'
}

fn test_combined_host_output_half_close_does_not_discard_cached_input() {
	mut vm := new()
	mut source := &CombinedHostReader{ text: 'RX' }
	mut sink := &CombinedHostWriter{}
	p := vm.input_output_port(source, sink, binary: true) or { panic(err.msg()) }
	assert vm.peek_u8(p) or { panic(err.msg()) }.whole() == `R`
	vm.close_output_port(p) or { panic(err.msg()) }
	if _ := vm.write_u8(p, `W`) {
		assert false
	}
	assert vm.read_u8(p) or { panic(err.msg()) }.whole() == `R`
	assert vm.read_u8(p) or { panic(err.msg()) }.whole() == `X`
	assert source.reads == 1 && sink.writes == 0
	vm.close_port(p) or { panic(err.msg()) }
}

fn test_combined_host_text_unicode_current_parameters_and_both_frontends() {
	mut vm := new()
	mut source := &CombinedHostReader{ text: 'λ 42' }
	mut sink := &CombinedHostWriter{}
	p := vm.input_output_port(source, sink, read_size: 1) or { panic(err.msg()) }
	vm.define('p', p) or { panic(err.msg()) }
	assert vm.eval('(parameterize ((current-input-port p) (current-output-port p)) (and (eq? (current-input-port) (current-output-port)) (char=? (peek-char) #\\λ) (begin (display (read-char)) (= (read) 42))))') or { panic(err.msg()) }.is_true()
	vm.eval_alt('write-string("😀", p)') or { panic(err.msg()) }
	assert sink.bytes.bytestr() == 'λ😀'
	assert vm.eval('(and (textual-port? p) (not (binary-port? p)))') or { panic(err.msg()) }.is_true()
	vm.close_port(p) or { panic(err.msg()) }
}

fn test_combined_host_call_with_port_closes_both_sides_and_keeps_multiple_values() {
	mut vm := new()
	p := vm.input_output_port(&CombinedHostReader{}, &CombinedHostWriter{}) or { panic(err.msg()) }
	vm.define('p', p) or { panic(err.msg()) }
	answer := vm.eval('(call-with-values (lambda () (call-with-port p (lambda (q) (values 20 22)))) list)') or { panic(err.msg()) }
	assert write(answer) or { panic(err.msg()) } == '(20 22)'
	assert p.input_pointer().closed && p.output_pointer().closed
}

fn test_combined_host_direction_owner_checks_and_independent_positions_are_not_advertised() {
	mut vm := new()
	mut other := new()
	mut source := &CombinedHostReader{ text: 'R' }
	mut sink := &CombinedHostWriter{}
	p := vm.input_output_port(source, sink, binary: true) or { panic(err.msg()) }
	if _ := other.read_u8(p) {
		assert false
	}
	if _ := other.write_u8(p, 1) {
		assert false
	}
	if _ := other.close_port(p) {
		assert false
	}
	assert source.reads == 0 && sink.writes == 0
	assert !(vm.port_has_position(p) or { panic(err.msg()) })
	assert !(vm.port_has_set_position(p) or { panic(err.msg()) })
	if _ := vm.port_position(p) {
		assert false
	}
	if _ := vm.set_port_position(p, integer(0)) {
		assert false
	}
	assert source.positions == 0 && sink.positions == 0
	assert !p.input_pointer().closed && !p.output_pointer().closed
	vm.close_port(p) or { panic(err.msg()) }
}

@[heap]
struct CombinedHostReentryReader {
mut:
	vm       &VM
	port     Value
	rejected bool
}

fn (mut source CombinedHostReentryReader) read(mut bytes []u8) !int {
	source.vm.write_u8(source.port, `W`) or {
		source.rejected = err.msg().contains('already active')
		bytes[0] = `R`
		return 1
	}
	return failure('cross-direction reentry succeeded')
}

fn test_combined_host_reentry_through_other_direction_is_rejected_before_write() {
	mut vm := new()
	mut source := &CombinedHostReentryReader{ vm: vm }
	mut sink := &CombinedHostWriter{}
	p := vm.input_output_port(source, sink, binary: true) or { panic(err.msg()) }
	source.port = p
	assert vm.read_u8(p) or { panic(err.msg()) }.whole() == `R`
	assert source.rejected && sink.writes == 0
	vm.write_u8(p, `W`) or { panic(err.msg()) }
	assert sink.bytes == [u8(`W`)]
	vm.close_port(p) or { panic(err.msg()) }
}

fn test_combined_host_invalid_options_do_not_call_either_endpoint() {
	mut vm := new()
	mut source := &CombinedHostReader{ text: 'R' }
	mut sink := &CombinedHostWriter{}
	if _ := vm.input_output_port(source, sink, read_size: 0) {
		assert false
	}
	assert source.reads == 0 && sink.writes == 0
}

fn check_combined_host_region(region &arena.Arena) ! {
	region.push()
	defer { region.pop() }
	mut vm := new()
	p := vm.input_output_port(&CombinedHostReader{ text: 'R' }, &CombinedHostWriter{}, binary: true)!
	duplex := unsafe { &InputOutputPort(p.pointer()) }
	assert voidptr(&duplex.input) == p.pointer()
	assert voidptr(p.input_pointer()) == voidptr(&duplex.input)
	assert voidptr(p.output_pointer()) == voidptr(&duplex.output)
	assert region.owns(p.pointer()) && region.owns(p.output_pointer())
	vm.define('p', p)!
	gc_collect()
	assert vm.read_u8(vm.lookup('p')!)!.whole() == `R`
	vm.write_u8(p, `W`)!
	vm.close_port(p)!
}

fn test_combined_host_embedded_facets_remain_valid_in_gc_free_owned_regions() {
	mut region := arena.new()
	for _ in 0 .. 4 {
		check_combined_host_region(&region) or { panic(err.msg()) }
		region.reset()
	}
	region.free()
}
