module scheme

import arena
import encoding.hex
import io
import os
import rand

// Planned attached-port API tests. Authored and formatted without builds.
fn review_attached_write(mut vm VM, port Value, text string) ! {
	procedure := vm.lookup('put-string')!
	vm.call(procedure, [port, string_value(text)])!
}

fn review_attached_chars(mut vm VM, port Value) string {
	mut result := ''
	for {
		value := vm.read_char(port) or { panic(err.msg()) }
		if value.tag == .eof { return result }
		result += (value.as_character() or { panic(err.msg()) }).str()
	}
	return result
}

fn review_attached_reject_factory(mut vm VM, binary Value, transcoder Value) {
	if _ := vm.transcoded_port(binary, transcoder) {
		assert false
	}
}

@[heap]
struct ReviewAttachedReader {
	data  []u8
	chunk int = 4096
	split int
mut:
	position   int
	calls      int
	stop_after int = -1
	collect    bool
	vm         voidptr
	port       Value
	old_port   Value
	check_busy bool
}

fn (mut source ReviewAttachedReader) read(mut destination []u8) !int {
	source.calls++
	if source.collect { gc_collect() }
	if source.check_busy {
		mut vm := unsafe { &VM(source.vm) }
		if _ := vm.read_char(source.port) { return failure('attached Reader allowed read reentry') }
		if _ := vm.read_u8(source.old_port) {
			return failure('transferred binary alias remained readable')
		}
		mut rejected := false
		vm.close_input_port(source.port) or { rejected = true }
		if !rejected { return failure('attached Reader allowed close reentry') }
	}
	if source.stop_after >= 0 && source.position >= source.stop_after {
		return failure('unexpected extra raw read')
	}
	if source.position == source.data.len { return io.Eof{} }
	mut count := source.data.len - source.position
	if count > source.chunk { count = source.chunk }
	if count > destination.len { count = destination.len }
	if source.position < source.split && count > source.split - source.position {
		count = source.split - source.position
	}
	for index in 0 .. count { destination[index] = source.data[source.position + index] }
	source.position += count
	return count
}

@[heap]
struct ReviewAttachedWriter {
mut:
	bytes      []u8
	calls      int
	chunk      int = 4096
	fail_at    int = -1
	flushes    int
	closes     int
	fail_flush bool
	collect    bool
	vm         voidptr
	port       Value
	old_port   Value
	check_busy bool
}

fn (mut sink ReviewAttachedWriter) write(bytes []u8) !int {
	sink.calls++
	if sink.collect { gc_collect() }
	if sink.check_busy {
		mut vm := unsafe { &VM(sink.vm) }
		mut rejected := false
		vm.flush_output_port(sink.port) or { rejected = true }
		if !rejected { return failure('attached Writer allowed flush reentry') }
		rejected = false
		vm.write_u8(sink.old_port, 0) or { rejected = true }
		if !rejected { return failure('transferred binary alias remained writable') }
	}
	if sink.calls == sink.fail_at { return failure('deliberate attached write failure') }
	count := if bytes.len < sink.chunk { bytes.len } else { sink.chunk }
	for index in 0 .. count { sink.bytes << bytes[index] }
	return count
}

fn (mut sink ReviewAttachedWriter) flush() ! {
	sink.flushes++
	if sink.fail_flush { return failure('deliberate attached flush failure') }
}

// Borrowed host resources must not be closed, even if they happen to expose it.
fn (mut sink ReviewAttachedWriter) close() ! { sink.closes++ }

fn test_review_attached_input_transfers_unread_lookahead_and_keeps_old_alias_closed() {
	mut vm := new()
	old := vm.open_input_bytevector(bytevector([u8(0), 0xce, 0xbb, 0xf0, 0x9f, 0x98, 0x80])) or { panic(err.msg()) }
	assert (vm.read_u8(old) or { panic(err.msg()) }).whole() == 0
	assert (vm.peek_u8(old) or { panic(err.msg()) }).whole() == 0xce
	options := transcoder_value(.utf8, .none, .raise)
	text := vm.transcoded_port(old, options) or { panic(err.msg()) }
	assert old.input_pointer().closed && !text.input_pointer().closed
	assert eqv(vm.port_transcoder(text) or { panic(err.msg()) }, options)
	assert eqv(vm.port_transcoder(old) or { panic(err.msg()) }, boolean(false))
	if _ := vm.read_u8(old) {
		assert false
	}
	vm.close_input_port(old) or { panic(err.msg()) }
	gc_collect()
	assert (vm.peek_char(text) or { panic(err.msg()) }).as_character() or { panic(err.msg()) } == `λ`
	assert review_attached_chars(mut vm, text) == 'λ😀'
	assert (vm.read_char(text) or { panic(err.msg()) }).tag == .eof
	assert !(vm.port_has_position(text) or { panic(err.msg()) })
	assert !(vm.port_has_set_position(text) or { panic(err.msg()) })
	if _ := vm.port_position(text) {
		assert false
	}
	vm.close_input_port(text) or { panic(err.msg()) }
	assert eqv(vm.port_transcoder(text) or { panic(err.msg()) }, options)
}

fn test_review_attached_invalid_factory_never_steals_live_buffer_or_closes_alias() {
	mut vm := new()
	mut foreign := new()
	old := vm.open_input_bytevector(bytevector([u8(65), 66])) or { panic(err.msg()) }
	assert (vm.peek_u8(old) or { panic(err.msg()) }).whole() == 65
	buffer := old.input_pointer().buffer.data
	for invalid in [boolean(false), integer(0), codec_value(.utf8),
		Value{ tag: .transcoder, bits: ValueBits{ whole: 128 } }] {
		review_attached_reject_factory(mut vm, old, invalid)
		assert !old.input_pointer().closed && !old.input_pointer().busy
		assert old.input_pointer().buffer.data == buffer
		assert (vm.peek_u8(old) or { panic(err.msg()) }).whole() == 65
	}
	options := transcoder_value(.utf8, .none, .raise)
	review_attached_reject_factory(mut foreign, old, options)
	assert !old.input_pointer().closed
	old.input_pointer().busy = true
	review_attached_reject_factory(mut vm, old, options)
	old.input_pointer().busy = false
	assert (vm.read_u8(old) or { panic(err.msg()) }).whole() == 65
	plain := vm.open_input_string('A') or { panic(err.msg()) }
	review_attached_reject_factory(mut vm, plain, options)
	assert (vm.read_char(plain) or { panic(err.msg()) }).as_character() or { panic(err.msg()) } == `A`
	vm.close_input_port(old) or { panic(err.msg()) }
	review_attached_reject_factory(mut vm, old, options)
	review_attached_reject_factory(mut vm, integer(0), options)
}

fn test_review_attached_memory_output_keeps_extraction_alias_and_snapshot_independence() {
	mut vm := new()
	old := vm.open_output_bytevector() or { panic(err.msg()) }
	vm.write_u8(old, 65) or { panic(err.msg()) }
	snapshot := vm.get_output_bytevector(old) or { panic(err.msg()) }
	options := transcoder_value(.utf16, .none, .raise)
	text := vm.transcoded_port(old, options) or { panic(err.msg()) }
	assert old.output_pointer().closed
	vm.close_output_port(old) or { panic(err.msg()) }
	review_attached_write(mut vm, text, 'Ω') or { panic(err.msg()) }
	vm.flush_output_port(text) or { panic(err.msg()) }
	assert (vm.get_output_bytevector(old) or { panic(err.msg()) }).bytevector_pointer().bytes == [
		u8(65),
		3,
		0xa9,
	]
	assert snapshot.bytevector_pointer().bytes == [u8(65)]
	if _ := vm.get_output_string(text) {
		assert false
	}
	vm.close_output_port(text) or { panic(err.msg()) }
	assert (vm.get_output_bytevector(old) or { panic(err.msg()) }).bytevector_pointer().bytes == [
		u8(65),
		3,
		0xa9,
	]
	assert eqv(vm.port_transcoder(text) or { panic(err.msg()) }, options)
}

struct ReviewAttachedCase {
	codec    CodecKind
	encoded  string
	expected string
}

fn test_review_attached_explicit_codecs_bom_scalars_and_nul_across_every_split() {
	for row in [
		ReviewAttachedCase{ codec: .latin1, encoded: '0041a3ff', expected: '\x00A£ÿ' },
		ReviewAttachedCase{ codec: .utf8, encoded: '0041cebbf09f9880', expected: '\x00Aλ😀' },
		ReviewAttachedCase{ codec: .utf16, encoded: 'feff004103a9d83dde000000', expected: 'AΩ😀\x00' },
		ReviewAttachedCase{ codec: .utf16, encoded: 'fffe4100a9033dd800de0000', expected: 'AΩ😀\x00' },
		ReviewAttachedCase{ codec: .utf16, encoded: '004103a9d83dde00', expected: 'AΩ😀' },
		ReviewAttachedCase{ codec: .utf16, encoded: 'feff0041feff0042', expected: 'A\ufeffB' },
	] {
		bytes := hex.decode(row.encoded) or { panic(err.msg()) }
		for split in 1 .. bytes.len {
			mut vm := new()
			binary := vm.input_port(&ReviewAttachedReader{ data: bytes, chunk: 4096, split: split },
				binary:    true
				read_size: 19
			) or { panic(err.msg()) }
			text := vm.transcoded_port(binary, transcoder_value(row.codec, .none, .raise)) or { panic(err.msg()) }
			assert review_attached_chars(mut vm, text) == row.expected, '${row.encoded}: ${split}'
		}
		mut vm := new()
		binary := vm.input_port(&ReviewAttachedReader{ data: bytes, chunk: 1 },
			binary:    true
			read_size: 19
		) or { panic(err.msg()) }
		text := vm.transcoded_port(binary, transcoder_value(row.codec, .none, .raise)) or { panic(err.msg()) }
		assert review_attached_chars(mut vm, text) == row.expected
	}
}

fn test_review_attached_all_input_eol_styles_normalize_all_six_encodings_except_none() {
	source := 'A\nB\rC\r\nD\u0085E\r\u0085F\u2028G\u2029H\r'
	for eol in [EolStyle.lf, .cr, .crlf, .nel, .crnel, .ls, .none] {
		for chunk in [1, 2, 3, 7, 4096] {
			mut vm := new()
			binary := vm.input_port(&ReviewAttachedReader{ data: source.bytes(), chunk: chunk },
				binary:    true
				read_size: 31
			) or { panic(err.msg()) }
			text := vm.transcoded_port(binary, transcoder_value(.utf8, eol, .raise)) or { panic(err.msg()) }
			expected := if eol == .none { source } else { 'A\nB\nC\nD\nE\nF\nG\u2029H\n' }
			assert review_attached_chars(mut vm, text) == expected
		}
	}
}

fn test_review_attached_output_eol_changes_only_linefeed_and_utf16_has_no_inserted_bom() {
	for eol, newline in {
		'lf':    '\n'
		'cr':    '\r'
		'crlf':  '\r\n'
		'nel':   '\u0085'
		'crnel': '\r\u0085'
		'ls':    '\u2028'
		'none':  '\n'
	} {
		mut vm := new()
		mut sink := &ReviewAttachedWriter{ chunk: 1 }
		binary := vm.output_port(sink, binary: true) or { panic(err.msg()) }
		style := parse_eol_name(eol) or { panic(err.msg()) }
		text := vm.transcoded_port(binary, transcoder_value(.utf8, style, .raise)) or { panic(err.msg()) }
		review_attached_write(mut vm, text, 'A\nB\rC\u0085D\u2028E\u2029') or { panic(err.msg()) }
		vm.close_output_port(text) or { panic(err.msg()) }
		assert sink.bytes == ('A' + newline + 'B\rC\u0085D\u2028E\u2029').bytes()
		assert sink.closes == 0
	}
	mut vm := new()
	mut sink := &ReviewAttachedWriter{ chunk: 1 }
	text := vm.transcoded_port(vm.output_port(sink, binary: true) or { panic(err.msg()) }, transcoder_value(.utf16, .crlf, .raise)) or { panic(err.msg()) }
	review_attached_write(mut vm, text, 'A😀\n') or { panic(err.msg()) }
	vm.close_output_port(text) or { panic(err.msg()) }
	assert sink.bytes == [u8(0), 65, 0xd8, 0x3d, 0xde, 0, 0, 13, 0, 10]
}

fn test_review_attached_utf8_malformed_ignore_replace_have_explicit_recovery_boundaries() {
	for mode in [ErrorHandlingMode.ignore, .replace] {
		for chunk in [1, 2, 3, 4096] {
			mut vm := new()
			binary := vm.input_port(&ReviewAttachedReader{
				data:  [u8(65), 0xe2, 0x82, 66, 0xff, 67]
				chunk: chunk
			},
				binary: true
			) or { panic(err.msg()) }
			text := vm.transcoded_port(binary, transcoder_value(.utf8, .none, mode)) or { panic(err.msg()) }
			assert review_attached_chars(mut vm, text) == if mode == .ignore {
				'ABC'
			} else {
				'A\ufffdB\ufffdC'
			}
		}
	}
}

fn test_review_attached_raised_utf8_error_does_not_lose_decoded_prefix_or_following_scalar() {
	for chunk in [1, 2, 3, 4096] {
		mut vm := new()
		binary := vm.input_port(&ReviewAttachedReader{ data: [u8(65), 0xe2, 0x82, 66, 0xff, 67], chunk: chunk },
			binary: true
		) or { panic(err.msg()) }
		text := vm.transcoded_port(binary, transcoder_value(.utf8, .none, .raise)) or { panic(err.msg()) }
		for expected in [`A`, `B`] {
			assert (vm.read_char(text) or { panic(err.msg()) }).as_character() or { panic(err.msg()) } == expected
			if _ := vm.read_char(text) {
				assert false
			}
			assert !text.input_pointer().busy
			gc_collect()
		}
		assert (vm.read_char(text) or { panic(err.msg()) }).as_character() or { panic(err.msg()) } == `C`
		assert (vm.read_char(text) or { panic(err.msg()) }).tag == .eof
	}
}

fn test_review_attached_utf16_surrogate_error_retains_prefetched_non_surrogate_and_odd_tail() {
	for chunk in [1, 2, 3, 4096] {
		mut vm := new()
		binary := vm.input_port(&ReviewAttachedReader{ data: [u8(0xd8), 0, 0, 65, 0], chunk: chunk },
			binary: true
		) or { panic(err.msg()) }
		text := vm.transcoded_port(binary, transcoder_value(.utf16, .none, .raise)) or { panic(err.msg()) }
		if _ := vm.read_char(text) {
			assert false
		}
		assert (vm.read_char(text) or { panic(err.msg()) }).as_character() or { panic(err.msg()) } == `A`
		if _ := vm.read_char(text) {
			assert false
		}
		assert (vm.read_char(text) or { panic(err.msg()) }).tag == .eof
	}
}

fn test_review_attached_pending_cr_survives_raised_error_and_preserves_crlf_pair() {
	for mode in [ErrorHandlingMode.ignore, .raise, .replace] {
		mut vm := new()
		binary := vm.open_input_bytevector(bytevector([u8(13), 255, 10, 65])) or { panic(err.msg()) }
		text := vm.transcoded_port(binary, transcoder_value(.utf8, .lf, mode)) or { panic(err.msg()) }
		if mode == .raise {
			if _ := vm.read_char(text) {
				assert false
			}
		}
		assert review_attached_chars(mut vm, text) == if mode == .replace {
			'\n\ufffd\nA'
		} else {
			'\nA'
		}
	}
}

fn test_review_attached_input_yields_current_decoded_chunk_without_extra_raw_read() {
	mut vm := new()
	mut source := &ReviewAttachedReader{ data: 'AB'.bytes(), chunk: 1, stop_after: 1 }
	binary := vm.input_port(source, binary: true, read_size: 4096) or { panic(err.msg()) }
	text := vm.transcoded_port(binary, transcoder_value(.utf8, .none, .raise)) or { panic(err.msg()) }
	assert (vm.read_char(text) or { panic(err.msg()) }).as_character() or { panic(err.msg()) } == `A`
	assert source.calls == 1
	if _ := vm.read_char(text) {
		assert false
	}
	assert !text.input_pointer().busy
	source.stop_after = -1
	assert (vm.read_char(text) or { panic(err.msg()) }).as_character() or { panic(err.msg()) } == `B`
	assert (vm.read_char(text) or { panic(err.msg()) }).tag == .eof
}

fn test_review_attached_host_callbacks_keep_gc_roots_and_reject_same_port_reentry() {
	mut vm := new()
	mut source := &ReviewAttachedReader{ data: 'λ😀'.bytes(), chunk: 1, collect: true, vm: voidptr(vm) }
	binary := vm.input_port(source, binary: true, read_size: 3) or { panic(err.msg()) }
	text := vm.transcoded_port(binary, transcoder_value(.utf8, .none, .raise)) or { panic(err.msg()) }
	source.old_port = binary
	source.port = text
	source.check_busy = true
	gc_collect()
	assert review_attached_chars(mut vm, text) == 'λ😀'
	assert !text.input_pointer().busy
	mut sink := &ReviewAttachedWriter{ chunk: 1, collect: true, vm: voidptr(vm) }
	old_out := vm.output_port(sink, binary: true) or { panic(err.msg()) }
	text_out := vm.transcoded_port(old_out, transcoder_value(.utf16, .crlf, .raise)) or { panic(err.msg()) }
	sink.old_port = old_out
	sink.port = text_out
	sink.check_busy = true
	review_attached_write(mut vm, text_out, 'Ω\n') or { panic(err.msg()) }
	vm.flush_output_port(text_out) or { panic(err.msg()) }
	assert sink.bytes == [u8(3), 0xa9, 0, 13, 0, 10]
	assert !text_out.output_pointer().busy
	vm.close_output_port(text_out) or { panic(err.msg()) }
	assert sink.closes == 0
}

fn test_review_attached_output_short_write_error_retains_encoded_suffix_exactly_once() {
	mut vm := new()
	mut sink := &ReviewAttachedWriter{ chunk: 1, fail_at: 2, collect: true }
	binary := vm.output_port(sink, binary: true) or { panic(err.msg()) }
	text := vm.transcoded_port(binary, transcoder_value(.utf16, .crlf, .raise)) or { panic(err.msg()) }
	mut failed := false
	// A single scalar avoids assuming failed calls replay unencoded characters.
	review_attached_write(mut vm, text, 'Ω') or { failed = true }
	assert failed && sink.bytes == [u8(3)]
	assert !text.output_pointer().busy
	gc_collect()
	vm.flush_output_port(text) or { panic(err.msg()) }
	assert sink.bytes == [u8(3), 0xa9]
	vm.flush_output_port(text) or { panic(err.msg()) }
	assert sink.bytes == [u8(3), 0xa9]
	review_attached_write(mut vm, text, 'B') or { panic(err.msg()) }
	vm.close_output_port(text) or { panic(err.msg()) }
	assert sink.bytes == [u8(3), 0xa9, 0, 66]
	assert sink.closes == 0
}

fn test_review_attached_new_write_flushes_prior_encoded_suffix_before_new_characters() {
	mut vm := new()
	mut sink := &ReviewAttachedWriter{ chunk: 1, fail_at: 2 }
	text := vm.transcoded_port(vm.output_port(sink, binary: true) or { panic(err.msg()) }, transcoder_value(.utf8, .none, .raise)) or { panic(err.msg()) }
	mut failed := false
	review_attached_write(mut vm, text, '😀') or { failed = true }
	assert failed && sink.bytes == [u8(0xf0)]
	review_attached_write(mut vm, text, 'Z') or { panic(err.msg()) }
	vm.flush_output_port(text) or { panic(err.msg()) }
	assert sink.bytes == [u8(0xf0), 0x9f, 0x98, 0x80, 90]
}

fn test_review_attached_latin1_output_ignore_replace_raise_and_recovery() {
	for mode in [ErrorHandlingMode.ignore, .replace] {
		mut vm := new()
		mut sink := &ReviewAttachedWriter{ chunk: 1 }
		text := vm.transcoded_port(vm.output_port(sink, binary: true) or { panic(err.msg()) }, transcoder_value(.latin1, .none, mode)) or { panic(err.msg()) }
		review_attached_write(mut vm, text, 'Aλ£😀Z') or { panic(err.msg()) }
		vm.close_output_port(text) or { panic(err.msg()) }
		assert sink.bytes == if mode == .ignore {
			[u8(65), 0xa3, 90]
		} else {
			[u8(65), 63, 0xa3, 63, 90]
		}
	}
	mut vm := new()
	mut sink := &ReviewAttachedWriter{}
	text := vm.transcoded_port(vm.output_port(sink, binary: true) or { panic(err.msg()) }, transcoder_value(.latin1, .none, .raise)) or { panic(err.msg()) }
	mut failed := false
	review_attached_write(mut vm, text, 'λ') or { failed = true }
	assert failed && !text.output_pointer().busy
	review_attached_write(mut vm, text, 'Q') or { panic(err.msg()) }
	vm.flush_output_port(text) or { panic(err.msg()) }
	assert sink.bytes == [u8(81)]
}

@[heap]
struct ReviewAttachedReadyReader {
mut:
	bytes          []u8
	position       int
	ended          bool
	blocking_calls int
	ready_calls    int
}

fn (mut source ReviewAttachedReadyReader) read(mut _bytes []u8) !int {
	source.blocking_calls++
	return failure('attached ready path called blocking read')
}

fn (mut source ReviewAttachedReadyReader) read_ready(mut destination []u8) !int {
	source.ready_calls++
	if source.position == source.bytes.len { return if source.ended { 0 } else { -1 } }
	mut count := source.bytes.len - source.position
	if count > destination.len { count = destination.len }
	for index in 0 .. count { destination[index] = source.bytes[source.position + index] }
	source.position += count
	return count
}

fn test_review_attached_nonblocking_utf16_waits_for_split_bom_and_surrogate_without_blocking() {
	mut vm := new()
	mut source := &ReviewAttachedReadyReader{}
	binary := vm.input_port(source, binary: true, read_size: 7) or { panic(err.msg()) }
	text := vm.transcoded_port(binary, transcoder_value(.utf16, .none, .raise)) or { panic(err.msg()) }
	assert !(vm.char_ready(text) or { panic(err.msg()) })
	source.bytes << u8(0xff)
	assert !(vm.char_ready(text) or { panic(err.msg()) })
	source.bytes << [u8(0xfe), 0x3d, 0xd8, 0]
	assert !(vm.char_ready(text) or { panic(err.msg()) })
	source.bytes << u8(0xde)
	assert vm.char_ready(text) or { panic(err.msg()) }
	calls := source.ready_calls
	assert vm.char_ready(text) or { panic(err.msg()) }
	assert source.ready_calls == calls
	assert (vm.read_char(text) or { panic(err.msg()) }).as_character() or { panic(err.msg()) } == `😀`
	assert !(vm.char_ready(text) or { panic(err.msg()) })
	source.ended = true
	assert vm.char_ready(text) or { panic(err.msg()) }
	assert (vm.read_char(text) or { panic(err.msg()) }).tag == .eof
	assert source.blocking_calls == 0
}

fn test_review_attached_nonblocking_pending_cr_waits_then_finishes_at_eof_without_blocking() {
	mut vm := new()
	mut source := &ReviewAttachedReadyReader{ bytes: [u8(13)] }
	text := vm.transcoded_port(vm.input_port(source, binary: true) or { panic(err.msg()) }, transcoder_value(.utf8, .lf, .raise)) or { panic(err.msg()) }
	assert !(vm.char_ready(text) or { panic(err.msg()) })
	source.ended = true
	assert vm.char_ready(text) or { panic(err.msg()) }
	assert (vm.read_char(text) or { panic(err.msg()) }).as_character() or { panic(err.msg()) } == `\n`
	assert vm.char_ready(text) or { panic(err.msg()) }
	assert (vm.read_char(text) or { panic(err.msg()) }).tag == .eof
	assert source.blocking_calls == 0
}

fn review_attached_directory() string {
	path := os.join_path(os.vtmp_dir(), 'vile-attached-review-' + rand.ulid())
	os.mkdir_all(path) or { panic(err.msg()) }
	return path
}

fn test_review_attached_owned_file_transfer_preserves_pending_prefix_and_closes_descriptor() {
	root := review_attached_directory()
	defer { os.rmdir_all(root) or {} }
	path := os.join_path(root, 'attached.bin')
	mut vm := new()
	old_out := vm.open_binary_output_file(path) or { panic(err.msg()) }
	stream := old_out.output_pointer().stream
	vm.write_u8(old_out, 65) or { panic(err.msg()) }
	text_out := vm.transcoded_port(old_out, transcoder_value(.utf16, .crlf, .raise)) or { panic(err.msg()) }
	vm.close_output_port(old_out) or { panic(err.msg()) }
	assert stream.file.is_opened
	review_attached_write(mut vm, text_out, 'Ω\n') or { panic(err.msg()) }
	vm.close_output_port(text_out) or { panic(err.msg()) }
	assert !stream.file.is_opened
	assert os.read_bytes(path) or { panic(err.msg()) } == [u8(65), 3, 0xa9, 0, 13, 0, 10]
	old_in := vm.open_binary_input_file(path) or { panic(err.msg()) }
	in_stream := old_in.input_pointer().stream
	assert (vm.read_u8(old_in) or { panic(err.msg()) }).whole() == 65
	assert (vm.peek_u8(old_in) or { panic(err.msg()) }).whole() == 3
	text_in := vm.transcoded_port(old_in, transcoder_value(.utf16, .none, .raise)) or { panic(err.msg()) }
	vm.close_input_port(old_in) or { panic(err.msg()) }
	assert in_stream.file.is_opened
	assert review_attached_chars(mut vm, text_in) == 'Ω\r\n'
	vm.close_input_port(text_in) or { panic(err.msg()) }
	assert !in_stream.file.is_opened
}

fn test_review_attached_close_flush_failure_closes_wrapper_but_keeps_borrowed_sink_open() {
	mut vm := new()
	mut sink := &ReviewAttachedWriter{ fail_flush: true }
	options := transcoder_value(.utf8, .none, .raise)
	text := vm.transcoded_port(vm.output_port(sink, binary: true) or { panic(err.msg()) }, options) or { panic(err.msg()) }
	review_attached_write(mut vm, text, 'A') or { panic(err.msg()) }
	mut failed := false
	vm.close_output_port(text) or { failed = true }
	assert failed && text.output_pointer().closed && !text.output_pointer().busy
	assert sink.bytes == [u8(65)] && sink.closes == 0
	assert eqv(vm.port_transcoder(text) or { panic(err.msg()) }, options)
	vm.close_output_port(text) or { panic(err.msg()) }
	assert sink.flushes == 1
}

fn test_review_attached_owned_full_device_close_error_still_closes_descriptor() {
	$if linux {
		if !os.exists('/dev/full') { return }
		mut vm := new()
		binary := vm.open_binary_output_file('/dev/full') or { panic(err.msg()) }
		stream := binary.output_pointer().stream
		text := vm.transcoded_port(binary, transcoder_value(.utf8, .none, .raise)) or { panic(err.msg()) }
		review_attached_write(mut vm, text, 'A') or {}
		mut failed := false
		vm.close_output_port(text) or { failed = true }
		assert failed && text.output_pointer().closed && !stream.file.is_opened
	}
}

@[heap]
struct ReviewAttachedCountingWriter {
mut:
	count i64
}

fn (mut sink ReviewAttachedCountingWriter) write(bytes []u8) !int {
	sink.count += bytes.len
	return bytes.len
}

fn test_review_attached_healthy_output_batches_avoid_per_character_allocations() {
	mut region := arena.new()
	region.push()
	defer {
		region.pop()
		region.free()
	}
	mut vm := new()
	mut sink := &ReviewAttachedCountingWriter{}
	text := vm.transcoded_port(vm.output_port(sink, binary: true) or { panic(err.msg()) }, transcoder_value(.utf16, .crlf, .raise)) or { panic(err.msg()) }
	args := [text, string_value('aλ😀\n'.repeat(1024))]
	port_put_string(mut vm, args) or { panic(err.msg()) }
	before := region.used()
	initial_count := sink.count
	for _ in 0 .. 20 { port_put_string(mut vm, args) or { panic(err.msg()) } }
	vm.flush_output_port(text) or { panic(err.msg()) }
	assert sink.count - initial_count == 20 * 1024 * 12
	assert region.used() - before < 262144
}

fn test_review_attached_memory_input_factory_and_scalar_reads_keep_allocation_bounded() {
	mut region := arena.new()
	region.push()
	defer {
		region.pop()
		region.free()
	}
	mut vm := new()
	binary := vm.open_input_bytevector(bytevector('λ'.repeat(32768).bytes())) or { panic(err.msg()) }
	before_factory := region.used()
	text := vm.transcoded_port(binary, transcoder_value(.utf8, .none, .raise)) or { panic(err.msg()) }
	assert region.used() - before_factory < 16384
	assert (vm.read_char(text) or { panic(err.msg()) }).as_character() or { panic(err.msg()) } == `λ`
	before := region.used()
	for _ in 1 .. 32768 {
		assert (vm.read_char(text) or { panic(err.msg()) }).as_character() or { panic(err.msg()) } == `λ`
	}
	assert (vm.read_char(text) or { panic(err.msg()) }).tag == .eof
	assert region.used() - before < 65536
}

fn test_review_attached_metadata_plain_closed_foreign_imports_and_native_arity() {
	mut vm := new()
	mut foreign := new()
	plain := vm.open_input_string('') or { panic(err.msg()) }
	assert eqv(vm.port_transcoder(plain) or { panic(err.msg()) }, boolean(false))
	vm.close_input_port(plain) or { panic(err.msg()) }
	assert eqv(vm.port_transcoder(plain) or { panic(err.msg()) }, boolean(false))
	if _ := foreign.port_transcoder(plain) {
		assert false
	}
	if _ := vm.port_transcoder(integer(0)) {
		assert false
	}
	saved_factory := vm.lookup('transcoded-port') or { panic(err.msg()) }
	saved_accessor := vm.lookup('port-transcoder') or { panic(err.msg()) }
	vm.define('transcoded-port', integer(0)) or { panic(err.msg()) }
	vm.define('port-transcoder', integer(0)) or { panic(err.msg()) }
	vm.eval('(import (prefix (vile io ports) v:) (prefix (rnrs io ports) r:))') or { panic(err.msg()) }
	for name in ['v:transcoded-port', 'r:transcoded-port'] {
		assert eqv(saved_factory, vm.lookup(name) or { panic(err.msg()) })
	}
	for name in ['v:port-transcoder', 'r:port-transcoder'] {
		assert eqv(saved_accessor, vm.lookup(name) or { panic(err.msg()) })
	}
	result := vm.eval('(let* ((t (make-transcoder (utf-8-codec) (eol-style none))) (p (r:transcoded-port (open-input-bytevector #u8(65)) t))) (list (eqv? (v:port-transcoder p) t) (get-char p)))') or { panic(err.msg()) }
	assert write(result) or { panic(err.msg()) } == '(#t #\\A)'
	for source in ['(r:transcoded-port)', '(r:transcoded-port #f)', '(r:transcoded-port #f #f #f)',
		'(r:port-transcoder)', '(r:port-transcoder #f #f)'] {
		if _ := vm.eval(source) {
			assert false, source
		}
		assert vm.active.len == 0
	}
}

fn test_review_attached_invalid_output_factory_has_no_flush_or_sink_side_effects() {
	mut vm := new()
	mut sink := &ReviewAttachedWriter{}
	binary := vm.output_port(sink, binary: true) or { panic(err.msg()) }
	vm.write_u8(binary, 65) or { panic(err.msg()) }
	calls := sink.calls
	for invalid in [boolean(false), codec_value(.utf8), integer(0)] {
		review_attached_reject_factory(mut vm, binary, invalid)
		assert !binary.output_pointer().closed && !binary.output_pointer().busy
		assert sink.calls == calls && sink.flushes == 0 && sink.closes == 0
		assert sink.bytes == [u8(65)]
	}
	vm.write_u8(binary, 66) or { panic(err.msg()) }
	assert sink.bytes == [u8(65), 66]
}

fn test_review_attached_closed_metadata_accessors_allocate_no_resource_wrappers() {
	mut region := arena.new()
	region.push()
	defer {
		region.pop()
		region.free()
	}
	mut vm := new()
	options := transcoder_value(.latin1, .crnel, .replace)
	binary := vm.open_input_bytevector(bytevector([]u8{})) or { panic(err.msg()) }
	text := vm.transcoded_port(binary, options) or { panic(err.msg()) }
	vm.close_input_port(text) or { panic(err.msg()) }
	before := region.used()
	for _ in 0 .. 1001 {
		assert eqv(vm.port_transcoder(text) or { panic(err.msg()) }, options)
		assert eqv(vm.port_transcoder(binary) or { panic(err.msg()) }, boolean(false))
	}
	assert region.used() == before
}
