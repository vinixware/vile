module scheme

import arena

// Independently authored semantic oracles. The review agent did not compile or
// execute this file. Copy into the frozen successor's scheme directory to run.
fn gp_review_eval(mut vm VM, source string) Value {
	return vm.eval(source) or { panic('${source}: ${err.msg()}') }
}

fn gp_review_text(mut vm VM, source string) string {
	return write(gp_review_eval(mut vm, source)) or { panic(err.msg()) }
}

@[heap]
struct GPReviewMovingStringWriter {
	vm &VM
mut:
	bytes   []u8
	changed bool
}

fn (mut sink GPReviewMovingStringWriter) write(bytes []u8) !int {
	if !sink.changed {
		sink.changed = true
		// ASCII replacement changes the byte length, releasing the source's old
		// backing string. Only the output operation's interior view keeps it live.
		sink.vm.eval('(string-fill! payload (integer->char 120))')!
	}
	gc_collect()
	count := int_min(3, bytes.len)
	for i in 0 .. count { sink.bytes << bytes[i] }
	return count
}

fn test_gp_review_put_string_interior_view_survives_reallocation_gc_and_short_writes() {
	mut vm := new()
	part := 'λ😀\x00'.repeat(150)
	vm.define('payload', string_value('--' + part + '--')) or { panic(err.msg()) }
	mut sink := &GPReviewMovingStringWriter{ vm: vm }
	port := vm.output_port(sink) or { panic(err.msg()) }
	vm.define('out', port) or { panic(err.msg()) }
	vm.eval('(put-string out payload 2 450)') or { panic(err.msg()) }
	assert sink.bytes == part.bytes()
	assert (vm.lookup('payload') or { panic(err.msg()) }).as_string() or { panic(err.msg()) } == 'x'.repeat(454)
	assert !port.output_pointer().busy
	assert vm.active.len == 0
}

@[heap]
struct GPReviewFailingWriter {
mut:
	bytes []u8
	calls int
	fail  bool = true
}

fn (mut sink GPReviewFailingWriter) write(bytes []u8) !int {
	sink.calls++
	if sink.fail && sink.calls == 2 { return failure('independent output fault') }
	if bytes.len == 0 { return 0 }
	sink.bytes << bytes[0]
	return 1
}

fn test_gp_review_put_error_preserves_written_prefix_and_releases_output_guard() {
	mut vm := new()
	mut sink := &GPReviewFailingWriter{}
	port := vm.output_port(sink) or { panic(err.msg()) }
	vm.define('out', port) or { panic(err.msg()) }
	if _ := vm.eval('(put-string out "ABCD")') {
		assert false
	} else {
		assert err.msg().contains('independent output fault')
	}
	assert sink.bytes == [u8(65)]
	assert !port.output_pointer().busy && !port.output_pointer().closed
	assert vm.active.len == 0
	sink.fail = false
	vm.eval('(put-char out (integer->char 33))') or { panic(err.msg()) }
	assert sink.bytes == [u8(65), 33]
}

@[heap]
struct GPReviewRecoveringReader {
mut:
	stage int
}

fn (mut source GPReviewRecoveringReader) read(mut bytes []u8) !int {
	source.stage++
	if source.stage == 2 { return failure('independent input fault') }
	if source.stage == 1 {
		bytes[0] = `X`
		return 1
	}
	if source.stage == 3 {
		bytes[0] = `Y`
		return 1
	}
	return 0
}

fn test_gp_review_string_into_read_error_keeps_target_and_allows_next_input() {
	mut vm := new()
	target := string_value('ABCD')
	port := vm.input_port(&GPReviewRecoveringReader{}, read_size: 1) or { panic(err.msg()) }
	if _ := vm.read_string_into(port, target, 1, 2) {
		assert false
	} else {
		assert err.msg().contains('independent input fault')
	}
	assert target.as_string() or { panic(err.msg()) } == 'ABCD'
	assert !port.input_pointer().busy
	assert (vm.read_char(port) or { panic(err.msg()) }).as_character() or { panic(err.msg()) } == `Y`
	assert (vm.read_char(port) or { panic(err.msg()) }).tag == .eof
}

@[heap]
struct GPReviewOneByteReader {
	bytes []u8
mut:
	position int
	calls    int
}

fn (mut source GPReviewOneByteReader) read(mut bytes []u8) !int {
	source.calls++
	if source.position == source.bytes.len { return 0 }
	bytes[0] = source.bytes[source.position]
	source.position++
	return 1
}

fn test_gp_review_get_line_one_byte_unicode_chunks_preserve_non_lf_endings() {
	mut vm := new()
	line := 'A\rB\u0085C\u2028D\u2029E'
	mut source := &GPReviewOneByteReader{ bytes: (line + '\n\nF\r').bytes() }
	port := vm.input_port(source, read_size: 1) or { panic(err.msg()) }
	vm.define('lines', port) or { panic(err.msg()) }
	assert gp_review_eval(mut vm, '(get-line lines)').as_string() or { panic(err.msg()) } == line
	assert gp_review_eval(mut vm, '(get-line lines)').as_string() or { panic(err.msg()) } == ''
	assert gp_review_eval(mut vm, '(get-line lines)').as_string() or { panic(err.msg()) } == 'F\r'
	assert gp_review_text(mut vm, '(eof-object? (get-line lines))') == '#t'
	assert !port.input_pointer().busy
}

@[heap]
struct GPReviewBufferedReader {
mut:
	calls       int
	allow_again bool
}

fn (mut source GPReviewBufferedReader) read(mut bytes []u8) !int {
	source.calls++
	if source.calls > 1 {
		if !source.allow_again { return failure('buffered tail unnecessarily refilled') }
		return 0
	}
	if bytes.len < 4 { return failure('independent reader requires four-byte destination') }
	for i in 0 .. 4 { bytes[i] = u8(i + 1) }
	return 4
}

fn test_gp_review_get_some_drains_buffered_tail_before_another_reader_callback() {
	mut vm := new()
	mut source := &GPReviewBufferedReader{}
	port := vm.input_port(source, read_size: 16, binary: true) or { panic(err.msg()) }
	vm.define('bytes-in', port) or { panic(err.msg()) }
	assert gp_review_eval(mut vm, '(lookahead-u8 bytes-in)').whole() == 1
	assert gp_review_eval(mut vm, '(get-u8 bytes-in)').whole() == 1
	assert gp_review_text(mut vm, '(get-bytevector-some bytes-in)') == '#u8(2 3 4)'
	assert source.calls == 1
	source.allow_again = true
	assert gp_review_eval(mut vm, '(get-bytevector-some bytes-in)').tag == .eof
	assert source.calls == 2
}

struct GPReviewDiscardWriter {}

fn (_ GPReviewDiscardWriter) write(bytes []u8) !int { return bytes.len }

fn test_gp_review_zero_count_operations_still_check_closed_and_foreign_ports() {
	mut vm := new()
	mut other := new()
	mut binary_source := &GPReviewOneByteReader{ bytes: [u8(42)] }
	mut text_source := &GPReviewOneByteReader{ bytes: [u8(65)] }
	bin := other.input_port(binary_source, binary: true) or { panic(err.msg()) }
	txt := other.input_port(text_source) or { panic(err.msg()) }
	bout := other.output_port(GPReviewDiscardWriter{}, binary: true) or { panic(err.msg()) }
	tout := other.output_port(GPReviewDiscardWriter{}) or { panic(err.msg()) }
	vm.define('bin', bin) or { panic(err.msg()) }
	vm.define('txt', txt) or { panic(err.msg()) }
	vm.define('bout', bout) or { panic(err.msg()) }
	vm.define('tout', tout) or { panic(err.msg()) }
	vm.eval('(define target (string-copy "AB")) (define bv (make-bytevector 2 99))') or { panic(err.msg()) }
	for source in ['(get-bytevector-n bin 0)', '(get-bytevector-n! bin bv 2 0)', '(get-string-n txt 0)',
		'(get-string-n! txt target 2 0)', '(put-bytevector bout #u8() 0 0)', '(put-string tout "" 0 0)'] {
		if _ := vm.eval(source) {
			assert false, source
		}
		assert vm.active.len == 0
	}
	assert binary_source.calls == 0 && text_source.calls == 0
	assert gp_review_text(mut vm, '(list target bv)') == '("AB" #u8(99 99))'
	// Rebind the same public names to this VM's closed ports to isolate the
	// closed-state check from the foreign-owner check, including zero writes.
	local_bin := vm.open_input_bytevector(bytevector([]u8{})) or { panic(err.msg()) }
	local_txt := vm.open_input_string('') or { panic(err.msg()) }
	local_bout := vm.open_output_bytevector() or { panic(err.msg()) }
	local_tout := vm.open_output_string() or { panic(err.msg()) }
	vm.define('bin', local_bin) or { panic(err.msg()) }
	vm.define('txt', local_txt) or { panic(err.msg()) }
	vm.define('bout', local_bout) or { panic(err.msg()) }
	vm.define('tout', local_tout) or { panic(err.msg()) }
	vm.close_input_port(local_bin) or { panic(err.msg()) }
	vm.close_input_port(local_txt) or { panic(err.msg()) }
	vm.close_output_port(local_bout) or { panic(err.msg()) }
	vm.close_output_port(local_tout) or { panic(err.msg()) }
	for source in ['(get-bytevector-n bin 0)', '(get-bytevector-n! bin bv 2 0)', '(get-string-n txt 0)',
		'(get-string-n! txt target 2 0)', '(put-bytevector bout #u8() 0 0)', '(put-string tout "" 0 0)'] {
		if _ := vm.eval(source) {
			assert false, source
		}
	}
}

fn test_gp_review_get_put_library_reexports_keep_pristine_native_identity_in_new_namespace() {
	mut vm := new()
	original := vm.lookup('get-string-n!') or { panic(err.msg()) }
	vm.eval('(define-library (independent io bridge)
	 (export fill-range!) (import (scheme base) (prefix (rnrs io ports) io:))
	 (begin (define fill-range! io:get-string-n!)))') or { panic(err.msg()) }
	vm.define('get-string-n!', integer(0)) or { panic(err.msg()) }
	consumer := vm.new_environment() or { panic(err.msg()) }
	vm.eval_in('(import (rename (independent io bridge) (fill-range! fill!)))', consumer) or { panic(err.msg()) }
	procedure := vm.lookup_in(consumer, 'fill!') or { panic(err.msg()) }
	assert eqv(original, procedure)
	target := string_value('ABCD')
	port := vm.open_input_string('λ😀') or { panic(err.msg()) }
	answer := vm.call(procedure, [port, target, integer(1), integer(2)]) or { panic(err.msg()) }
	assert answer.whole() == 2
	assert target.as_string() or { panic(err.msg()) } == 'Aλ😀D'
	assert (vm.lookup('get-string-n!') or { panic(err.msg()) }).whole() == 0
}

fn test_gp_review_enormous_read_counts_do_not_reserve_requested_size_for_short_streams() {
	mut region := arena.new()
	region.push()
	defer {
		region.pop()
		region.free()
	}
	mut vm := new()
	bin := vm.input_port(&GPReviewOneByteReader{ bytes: [u8(42)] }, read_size: 1, binary: true) or { panic(err.msg()) }
	txt := vm.input_port(&GPReviewOneByteReader{ bytes: [u8(65)] }, read_size: 1) or { panic(err.msg()) }
	bin_args := [bin, integer(max_int)]
	txt_args := [txt, integer(max_int)]
	before_bin := region.used()
	bytes := port_get_bytevector_n(mut vm, bin_args) or { panic(err.msg()) }
	bin_allocated := region.used() - before_bin
	assert write(bytes) or { panic(err.msg()) } == '#u8(42)'
	assert bin_allocated < 16384, 'binary operation allocated ${bin_allocated} bytes'
	before_text := region.used()
	text := port_get_string_n(mut vm, txt_args) or { panic(err.msg()) }
	text_allocated := region.used() - before_text
	assert text.as_string() or { panic(err.msg()) } == 'A'
	assert text_allocated < 4096, 'text operation allocated ${text_allocated} bytes'
}
