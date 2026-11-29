module scheme

import arena
import os
import rand

fn cti_review_directory() string {
	root := os.join_path(os.vtmp_dir(), 'vile-combined-transcoder-review-' + rand.ulid())
	os.mkdir_all(root) or { panic(err.msg()) }
	return root
}

fn cti_review_put(mut vm VM, p Value, text string) ! {
	port_put_string(mut vm, [p, string_value(text)])!
}

fn cti_review_open(mut vm VM, path string, codec CodecKind, eol EolStyle, mode ErrorHandlingMode, buffering PortBufferMode) !Value {
	return vm.open_file_input_output_port(path, no_create: true, no_truncate: true,
		buffer_mode: buffering, transcoder: transcoder_value(codec, eol, mode))
}

// Fixture bytes are independent constants: U+0905(3UTF8/2UTF16), lambda and
// U+1F600. ASCII delimiters are serialized directly, never by production codecs.
fn cti_review_utf16(prefix string, count int, suffix string, little bool) []u8 {
	mut bytes := if little { [u8(0xff), 0xfe] } else { [u8(0xfe), 0xff] }
	for ch in prefix {
		assert ch < 128
		bytes << if little { [ch, u8(0)] } else { [u8(0), ch] }
	}
	for _ in 0 .. count {
		bytes << if little {
			[u8(0x05), 0x09, 0xbb, 0x03, 0x3d, 0xd8, 0x00, 0xde]
		} else {
			[u8(0x09), 0x05, 0x03, 0xbb, 0xd8, 0x3d, 0xde, 0x00]
		}
	}
	for ch in suffix {
		assert ch < 128
		bytes << if little { [ch, u8(0)] } else { [u8(0), ch] }
	}
	return bytes
}

fn cti_review_overwrite_unit(initial []u8, offset int, high u8, low u8, little bool) []u8 {
	mut result := initial.clone()
	result[offset] = if little { low } else { high }
	result[offset + 1] = if little { high } else { low }
	return result
}

fn test_cti_review_multiple_raised_units_and_utf16_prefetched_word_keep_committed_cr_frontier() {
	root := cti_review_directory()
	defer { os.rmdir_all(root) or {} }
	for buffering in [PortBufferMode.none, .block, .line] {
		mut vm := new()
		path := os.join_path(root, 'utf8-${buffering}')
		os.write_file_array(path, [u8(13), 255, 254, 66, 67]) or { panic(err.msg()) }
		p := cti_review_open(mut vm, path, .utf8, .lf, .raise, buffering) or { panic(err.msg()) }
		for _ in 0 .. 2 { if _ := vm.read_char(p) { assert false } }
		assert (vm.read_char(p) or { panic(err.msg()) }).whole() == `\n`
		cti_review_put(mut vm, p, 'X') or { panic(err.msg()) }
		assert (vm.read_char(p) or { panic(err.msg()) }).whole() == `C`
		vm.close_port(p) or { panic(err.msg()) }
		assert (os.read_bytes(path) or { panic(err.msg()) }) == [u8(13), 255, 254, 88, 67]
		wide := os.join_path(root, 'utf16-${buffering}')
		os.write_file_array(wide, [u8(0xfe), 0xff, 0, 13, 0xd8, 0, 0, 65, 0, 66]) or { panic(err.msg()) }
		q := cti_review_open(mut vm, wide, .utf16, .lf, .raise, buffering) or { panic(err.msg()) }
		if _ := vm.read_char(q) { assert false }
		assert (vm.read_char(q) or { panic(err.msg()) }).whole() == `\n`
		cti_review_put(mut vm, q, 'Z') or { panic(err.msg()) }
		assert (vm.read_char(q) or { panic(err.msg()) }).whole() == `B`
		vm.close_port(q) or { panic(err.msg()) }
		assert (os.read_bytes(wide) or { panic(err.msg()) }) == [u8(0xfe), 0xff, 0, 13, 0xd8, 0, 0, 90, 0, 66]
		assert vm.active.len == 0
	}
}

fn test_cti_review_large_utf16_quoted_datum_keeps_fractional_utf8_frontiers_until_complete() {
	root := cti_review_directory()
	defer { os.rmdir_all(root) or {} }
	mut vm := new()
	for little in [false, true] {
		for buffering in [PortBufferMode.none, .block] {
			path := os.join_path(root, '${little}-${buffering}.bin')
			initial := cti_review_utf16('"', 800, '"BC', little)
			os.write_file_array(path, initial) or { panic(err.msg()) }
			p := cti_review_open(mut vm, path, .utf16, .none, .raise, buffering) or { panic(err.msg()) }
			assert (vm.read(p) or { panic(err.msg()) }).text() == 'अλ😀'.repeat(800)
			// Writes occur only after a complete datum, never at an internal
			// frame_quoted byte frontier inside the three-byte U+0905 UTF8 form.
			cti_review_put(mut vm, p, 'Z') or { panic(err.msg()) }
			assert (vm.read_char(p) or { panic(err.msg()) }).whole() == `C`
			vm.close_port(p) or { panic(err.msg()) }
			assert (os.read_bytes(path) or { panic(err.msg()) }) == cti_review_overwrite_unit(initial, initial.len - 4, 0, 90, little)
		}
	}
}

fn test_cti_review_utf16_unicode_comments_across_raw_batches_leave_completed_number_boundary() {
	root := cti_review_directory()
	defer { os.rmdir_all(root) or {} }
	mut vm := new()
	for little in [false, true] {
		for block in [false, true] {
			path := os.join_path(root, '${little}-${block}.bin')
			prefix := if block { '#|' } else { ';' }
			suffix := if block { '|#42 BC' } else { '\n42 BC' }
			initial := cti_review_utf16(prefix, 800, suffix, little)
			os.write_file_array(path, initial) or { panic(err.msg()) }
			p := cti_review_open(mut vm, path, .utf16, .none, .raise, .none) or { panic(err.msg()) }
			assert (vm.read(p) or { panic(err.msg()) }).whole() == 42
			cti_review_put(mut vm, p, 'Z') or { panic(err.msg()) }
			assert (vm.read_char(p) or { panic(err.msg()) }).whole() == `B`
			vm.close_port(p) or { panic(err.msg()) }
			assert (os.read_bytes(path) or { panic(err.msg()) }) == cti_review_overwrite_unit(initial, initial.len - 6, 0, 90, little)
		}
	}
}

fn test_cti_review_utf16_unicode_comment_lexical_error_matches_existing_one_way_reader() {
	root := cti_review_directory()
	defer { os.rmdir_all(root) or {} }
	mut vm := new()
	for little in [false, true] {
		path := os.join_path(root, '${little}.bin')
		os.write_file_array(path, cti_review_utf16(';', 200, '\n)', little)) or { panic(err.msg()) }
		options := transcoder_value(.utf16, .none, .raise)
		ordinary := vm.open_file_input_port(path, buffer_mode: .none, transcoder: options) or { panic(err.msg()) }
		mut expected := ''
		if _ := vm.read(ordinary) { assert false }
		else { expected = err.msg() }
		vm.close_input_port(ordinary) or { panic(err.msg()) }
		p := cti_review_open(mut vm, path, .utf16, .none, .raise, .none) or { panic(err.msg()) }
		if _ := vm.read(p) { assert false }
		else { assert err.msg() == expected }
		vm.close_port(p) or { panic(err.msg()) }
		assert vm.active.len == 0
	}
}

fn test_cti_review_output_preclosed_binary_attachment_preserves_input_header_origin_and_owner() {
	root := cti_review_directory()
	defer { os.rmdir_all(root) or {} }
	mut vm := new()
	for little in [false, true] {
		path := os.join_path(root, '${little}.bin')
		mut initial := [u8(88)]
		initial << cti_review_utf16('', 1, 'BC', little)
		os.write_file_array(path, initial) or { panic(err.msg()) }
		binary := vm.open_file_input_output_port(path, no_create: true, no_truncate: true) or { panic(err.msg()) }
		fd := binary.output_pointer().stream.file.fd
		assert (vm.read_u8(binary) or { panic(err.msg()) }).whole() == 88
		vm.close_output_port(binary) or { panic(err.msg()) }
		options := transcoder_value(.utf16, .none, .raise)
		p := vm.transcoded_port(binary, options) or { panic(err.msg()) }
		vm.close_port(binary) or { panic(err.msg()) }
		gc_collect()
		assert (vm.read_string(p, 5) or { panic(err.msg()) }).text() == 'अλ😀BC'
		assert (vm.read_char(p) or { panic(err.msg()) }).tag == .eof
		if _ := cti_review_put(mut vm, p, 'Z') { assert false }
		vm.close_input_port(p) or { panic(err.msg()) }
		assert (vm.port_transcoder(p) or { panic(err.msg()) }).whole() == options.whole()
		if _ := file_port_position(fd, 0, true) { assert false }
		else { assert err.code() == C.EBADF }
		assert (os.read_bytes(path) or { panic(err.msg()) }) == initial
	}
}

@[heap]
struct CtiReviewSource {
	bytes []u8
mut:
	position int
	reads int
	ready_reads int
}

fn (mut source CtiReviewSource) take(mut bytes []u8) !int {
	if bytes.len == 0 || source.position == source.bytes.len { return 0 }
	bytes[0] = source.bytes[source.position]
	source.position++
	return 1
}

fn (mut source CtiReviewSource) read(mut bytes []u8) !int {
	source.reads++
	return source.take(mut bytes)
}

fn (mut source CtiReviewSource) read_ready(mut bytes []u8) !int {
	source.ready_reads++
	return source.take(mut bytes)
}

@[heap]
struct CtiReviewSink {
mut:
	bytes []u8
	calls int
}

fn (mut sink CtiReviewSink) write(bytes []u8) !int {
	sink.calls++
	gc_collect()
	if sink.calls == 2 { return failure('cti independent encoded suffix failure') }
	count := if sink.calls == 1 && bytes.len > 0 { 1 } else { bytes.len }
	sink.bytes << bytes[..count]
	return count
}

fn test_cti_review_independent_host_duplex_keeps_le_input_and_be_output_retry_separate() {
	mut vm := new()
	mut source := &CtiReviewSource{ bytes: [u8(0xff), 0xfe, 65, 0, 66, 0] }
	mut sink := &CtiReviewSink{}
	binary := vm.input_output_port(source, sink, binary: true, read_size: 1) or { panic(err.msg()) }
	p := vm.transcoded_port(binary, transcoder_value(.utf16, .none, .raise)) or { panic(err.msg()) }
	assert vm.char_ready(p) or { panic(err.msg()) }
	assert (vm.read_char(p) or { panic(err.msg()) }).whole() == `A`
	if _ := cti_review_put(mut vm, p, 'Ω') { assert false }
	assert sink.calls == 2 && sink.bytes == [u8(3)]
	assert vm.char_ready(p) or { panic(err.msg()) }
	assert (vm.read_char(p) or { panic(err.msg()) }).whole() == `B`
	assert sink.calls == 2 && source.reads == 0
	vm.flush_output_port(p) or { panic(err.msg()) }
	assert sink.bytes == [u8(3), 0xa9]
	vm.close_input_port(p) or { panic(err.msg()) }
	vm.close_port(p) or { panic(err.msg()) }
	assert sink.write([u8(81)]) or { panic(err.msg()) } == 1
	assert sink.bytes == [u8(3), 0xa9, 81]
	assert vm.active.len == 0
}

fn test_cti_review_native_attached_full_close_flush_error_releases_owned_descriptor() {
	$if linux {
		if !os.exists('/dev/full') { return }
		mut vm := new()
		binary := vm.open_file_input_output_port('/dev/full', no_create: true, no_truncate: true) or { panic(err.msg()) }
		fd := binary.output_pointer().stream.file.fd
		p := vm.transcoded_port(binary, transcoder_value(.utf8, .none, .raise)) or { panic(err.msg()) }
		cti_review_put(mut vm, p, 'A') or { panic(err.msg()) }
		if _ := vm.close_port(p) { assert false }
		if _ := file_port_position(fd, 0, true) { assert false }
		else { assert err.code() == C.EBADF }
		if _ := vm.read_char(p) { assert false }
		if _ := cti_review_put(mut vm, p, 'B') { assert false }
		vm.close_input_port(p) or { panic(err.msg()) }
		vm.close_output_port(p) or { panic(err.msg()) }
		vm.close_port(binary) or { panic(err.msg()) }
		assert vm.active.len == 0
	}
}

fn cti_review_region(mut vm VM, region &arena.Arena, path string, input_first bool) ! {
	region.push()
	defer { region.pop() }
	binary := vm.open_file_input_output_port(path, no_create: true, no_truncate: true, buffer_mode: .none)!
	fd := binary.output_pointer().stream.file.fd
	p := vm.transcoded_port(binary, transcoder_value(.utf16, .none, .raise))!
	defer { vm.close_port(p) or {} }
	assert vm.peek_char(p)!.whole() == `अ`
	if input_first {
		vm.close_input_port(p)!
		gc_collect()
		cti_review_put(mut vm, p, 'आ')!
	} else {
		cti_review_put(mut vm, p, 'आ')!
		vm.close_output_port(p)!
		gc_collect()
		assert vm.read_char(p)!.whole() == `λ`
		assert vm.read_char(p)!.whole() == `😀`
	}
	vm.close_port(p)!
	vm.close_port(binary)!
	if _ := file_port_position(fd, 0, true) { assert false }
	else { assert err.code() == C.EBADF }
	assert vm.active.len == 0
}

fn test_cti_review_caller_arena_retargeted_group_survives_half_close_gc_and_releases_before_reset() {
	root := cti_review_directory()
	defer { os.rmdir_all(root) or {} }
	path := os.join_path(root, 'region.bin')
	mut vm := new()
	mut region := arena.new()
	defer { region.free() }
	for little in [false, true] {
		for input_first in [false, true] {
			initial := cti_review_utf16('', 1, 'BC', little)
			os.write_file_array(path, initial) or { panic(err.msg()) }
			cti_review_region(mut vm, &region, path, input_first) or { panic(err.msg()) }
			assert !region.is_current()
			region.reset()
			assert (os.read_bytes(path) or { panic(err.msg()) }) == cti_review_overwrite_unit(initial, 2, 9, 6, little)
		}
	}
	gc_collect()
	assert (vm.eval('(+ 20 22)') or { panic(err.msg()) }).whole() == 42
}
