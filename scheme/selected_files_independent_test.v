module scheme

import arena
import os
import rand

// Frozen io32 review; requires the known io33 keyword-registry fix to execute
// Scheme literals/imports. No builds or test execution during authorship.
fn review_files_directory() string {
	path := os.join_path(os.vtmp_dir(), 'vile-selected-independent-' + rand.ulid())
	os.mkdir_all(path) or { panic(err.msg()) }
	return path
}

fn review_files_text(mut vm VM, source string) string {
	return write(vm.eval(source) or { panic('${source}: ${err.msg()}') }) or { panic(err.msg()) }
}

fn review_files_put(mut vm VM, port Value, text string) ! {
	vm.call(vm.lookup('put-string')!, [port, string_value(text)])!
}

struct ReviewFilesMatrix {
	options    FilePortOptions
	missing_ok bool
	existing   string
}

fn test_review_files_explicit_option_matrix_preserves_rejected_targets_and_never_appends() {
	root := review_files_directory()
	defer { os.rmdir_all(root) or {} }
	mut vm := new()
	rows := [
		ReviewFilesMatrix{ options: FilePortOptions{}, missing_ok: true },
		ReviewFilesMatrix{ options: FilePortOptions{ no_create: true }, existing: 'Z' },
		ReviewFilesMatrix{ options: FilePortOptions{ no_fail: true }, missing_ok: true, existing: 'Z' },
		ReviewFilesMatrix{ options: FilePortOptions{ no_create: true, no_fail: true }, existing: 'Z' },
		ReviewFilesMatrix{ options: FilePortOptions{ no_truncate: true }, missing_ok: true },
		ReviewFilesMatrix{ options: FilePortOptions{ no_create: true, no_truncate: true }, existing: 'ZBCDE' },
		ReviewFilesMatrix{ options: FilePortOptions{ no_fail: true, no_truncate: true }, missing_ok: true, existing: 'ZBCDE' },
		ReviewFilesMatrix{ options: FilePortOptions{ no_create: true, no_fail: true, no_truncate: true }, existing: 'ZBCDE' },
	]
	for index, row in rows {
		for existing in [false, true] {
			path := os.join_path(root, '${index}-${existing}.bin')
			if existing { os.write_file(path, 'ABCDE') or { panic(err.msg()) } }
			allowed := if existing { row.existing != '' } else { row.missing_ok }
			if output := vm.open_file_output_port(path, row.options) {
				assert allowed, '${index}: ${existing}'
				assert (vm.port_position(output) or { panic(err.msg()) }).whole() == 0
				vm.write_u8(output, `Z`) or { panic(err.msg()) }
				vm.close_output_port(output) or { panic(err.msg()) }
				assert os.read_file(path) or { panic(err.msg()) } == if existing {
					row.existing
				} else {
					'Z'
				}
			} else {
				assert !allowed, '${index}: ${existing}: ${err.msg()}'
				assert os.exists(path) == existing
				if existing {
					assert os.read_file(path) or { panic(err.msg()) } == 'ABCDE'
				}
			}
		}
	}
}

fn test_review_files_second_exclusive_open_cannot_truncate_first_open_descriptor_contents() {
	root := review_files_directory()
	defer { os.rmdir_all(root) or {} }
	path := os.join_path(root, 'exclusive.bin')
	mut vm := new()
	first := vm.open_file_output_port(path, buffer_mode: .none) or { panic(err.msg()) }
	vm.write_bytevector(first, bytevector('first'.bytes()), 0, 5) or { panic(err.msg()) }
	if _ := vm.open_file_output_port(path) {
		assert false
	}
	if _ := vm.open_file_output_port(path, no_truncate: true) {
		assert false
	}
	assert os.read_file(path) or { panic(err.msg()) } == 'first'
	assert (vm.port_position(first) or { panic(err.msg()) }).whole() == 5
	vm.write_u8(first, `!`) or { panic(err.msg()) }
	vm.close_output_port(first) or { panic(err.msg()) }
	assert os.read_file(path) or { panic(err.msg()) } == 'first!'
}

fn test_review_files_invalid_host_options_validate_before_create_truncate_or_nul_prefix_open() {
	root := review_files_directory()
	defer { os.rmdir_all(root) or {} }
	path := os.join_path(root, 'safe.bin')
	mut vm := new()
	for existing in [false, true] {
		if existing { os.write_file(path, 'KEEP') or { panic(err.msg()) } }
		for options in [
			FilePortOptions{ no_fail: true, buffer_mode: unsafe { PortBufferMode(255) } },
			FilePortOptions{ no_fail: true, transcoder: boolean(true) },
			FilePortOptions{ no_fail: true, transcoder: codec_value(.utf8) },
			FilePortOptions{ no_fail: true, transcoder: Value{ tag: .transcoder, bits: ValueBits{ whole: 128 } } },
		] {
			if _ := vm.open_file_output_port(path, options) {
				assert false
			}
			if _ := vm.open_file_input_port(path, options) {
				assert false
			}
			assert os.exists(path) == existing
			if existing {
				assert os.read_file(path) or { panic(err.msg()) } == 'KEEP'
			}
		}
		if _ := vm.open_file_output_port(path + '\x00suffix', no_fail: true) {
			assert false
		}
		if _ := vm.open_file_input_port(path + '\x00suffix') {
			assert false
		}
		assert os.exists(path) == existing
		if existing {
			assert os.read_file(path) or { panic(err.msg()) } == 'KEEP'
		}
	}
	mut uninitialized := VM{}
	if _ := uninitialized.open_file_output_port(path, no_fail: true) {
		assert false
	}
	assert os.read_file(path) or { panic(err.msg()) } == 'KEEP'
}

fn test_review_files_invalid_scheme_optional_values_and_unknown_enum_universe_have_no_effect() {
	root := review_files_directory()
	defer { os.rmdir_all(root) or {} }
	path := os.join_path(root, 'safe.bin')
	mut vm := new()
	vm.define('path', string_value(path)) or { panic(err.msg()) }
	for existing in [false, true] {
		if existing { os.write_file(path, 'KEEP') or { panic(err.msg()) } }
		for source in [
			'(open-file-output-port path (file-options no-fail) (quote unknown))',
			'(open-file-output-port path (file-options no-fail) (buffer-mode none) #t)',
			'(open-file-output-port path (file-options no-fail) (buffer-mode none) (utf-16-codec))',
			'(open-file-output-port path ((enum-set-constructor (make-enumeration (quote (no-fail unknown)))) (quote (no-fail))))',
			'(open-file-input-port path ((enum-set-constructor (make-enumeration (quote (unknown)))) (quote ())))',
			'(open-file-output-port path (file-options no-fail) (buffer-mode none) #f 0)',
		] {
			if _ := vm.eval(source) {
				assert false, source
			}
			assert os.exists(path) == existing
			if existing {
				assert os.read_file(path) or { panic(err.msg()) } == 'KEEP'
			}
			assert vm.active.len == 0
		}
	}
}

fn test_review_files_input_ignores_creation_flags_and_none_mode_tracks_byte_positions() {
	root := review_files_directory()
	defer { os.rmdir_all(root) or {} }
	path := os.join_path(root, 'input.bin')
	os.write_file(path, 'Aλ😀') or { panic(err.msg()) }
	mut vm := new()
	input := vm.open_file_input_port(path,
		no_create:   true
		no_fail:     true
		no_truncate: true
		buffer_mode: .none
	) or { panic(err.msg()) }
	assert (vm.peek_u8(input) or { panic(err.msg()) }).whole() == 65
	assert (vm.port_position(input) or { panic(err.msg()) }).whole() == 0
	assert (vm.read_u8(input) or { panic(err.msg()) }).whole() == 65
	assert (vm.port_position(input) or { panic(err.msg()) }).whole() == 1
	vm.set_port_position(input, integer(3)) or { panic(err.msg()) }
	assert (vm.read_u8(input) or { panic(err.msg()) }).whole() == 0xf0
	vm.set_port_position(input, integer(0)) or { panic(err.msg()) }
	assert (vm.read_u8(input) or { panic(err.msg()) }).whole() == 65
	vm.close_input_port(input) or { panic(err.msg()) }
	assert os.read_file(path) or { panic(err.msg()) } == 'Aλ😀'
	missing := os.join_path(root, 'missing.bin')
	if _ := vm.open_file_input_port(missing, no_fail: true, no_truncate: true) {
		assert false
	}
	assert !os.exists(missing)
}

fn test_review_files_buffered_output_position_seek_flush_and_idempotent_descriptor_close() {
	root := review_files_directory()
	defer { os.rmdir_all(root) or {} }
	path := os.join_path(root, 'position.bin')
	os.write_file(path, 'ABCDE') or { panic(err.msg()) }
	mut vm := new()
	output := vm.open_file_output_port(path, no_create: true, no_truncate: true) or { panic(err.msg()) }
	stream := output.output_pointer().stream
	assert stream.descriptor_only && stream.file.is_opened
	vm.write_u8(output, `Z`) or { panic(err.msg()) }
	assert (vm.port_position(output) or { panic(err.msg()) }).whole() == 1
	assert os.read_file(path) or { panic(err.msg()) } == 'ABCDE'
	vm.set_port_position(output, integer(3)) or { panic(err.msg()) }
	assert os.read_file(path) or { panic(err.msg()) } == 'ZBCDE'
	vm.write_u8(output, `!`) or { panic(err.msg()) }
	vm.close_output_port(output) or { panic(err.msg()) }
	assert !stream.file.is_opened
	assert os.read_file(path) or { panic(err.msg()) } == 'ZBC!E'
	next_path := os.join_path(root, 'next.bin')
	next := vm.open_file_output_port(next_path, buffer_mode: .none) or { panic(err.msg()) }
	vm.close_output_port(output) or { panic(err.msg()) }
	stream.close() or { panic(err.msg()) }
	vm.write_u8(next, 42) or { panic(err.msg()) }
	vm.close_output_port(next) or { panic(err.msg()) }
	assert os.read_bytes(next_path) or { panic(err.msg()) } == [u8(42)]
}

fn test_review_files_transcoded_line_buffering_uses_source_lf_not_encoded_byte_0a() {
	root := review_files_directory()
	defer { os.rmdir_all(root) or {} }
	path := os.join_path(root, 'line.bin')
	mut vm := new()
	output := vm.open_file_output_port(path,
		buffer_mode: .line
		transcoder:  transcoder_value(.utf16, .cr, .raise)
	) or { panic(err.msg()) }
	review_files_put(mut vm, output, '\u010a') or { panic(err.msg()) }
	assert os.read_bytes(path) or { panic(err.msg()) } == []u8{}
	review_files_put(mut vm, output, '\n') or { panic(err.msg()) }
	assert os.read_bytes(path) or { panic(err.msg()) } == [u8(1), 10, 0, 13]
	assert file_output_buffer_mode(mut vm, [output]) or { panic(err.msg()) }.text() == 'line'
	vm.close_output_port(output) or { panic(err.msg()) }
	assert file_output_buffer_mode(mut vm, [output]) or { panic(err.msg()) }.text() == 'line'
}

@[heap]
struct ReviewFilesLineSink {
mut:
	bytes         []u8
	writes        int
	flushes       int
	chunk         int = 4096
	write_fail_at int = -1
	flush_fail_at int = -1
}

fn (mut sink ReviewFilesLineSink) write(bytes []u8) !int {
	sink.writes++
	if sink.writes == sink.write_fail_at { return failure('deliberate write failure') }
	count := if bytes.len < sink.chunk { bytes.len } else { sink.chunk }
	for index in 0 .. count { sink.bytes << bytes[index] }
	return count
}

fn (mut sink ReviewFilesLineSink) flush() ! {
	sink.flushes++
	if sink.flushes == sink.flush_fail_at { return failure('deliberate flush failure') }
}

fn review_files_attached_line(mut vm VM, sink &ReviewFilesLineSink, codec CodecKind, eol EolStyle) Value {
	binary := vm.output_port(sink, binary: true) or { panic(err.msg()) }
	// This is the same mode carried by selected file constructors. A host sink
	// makes acknowledgment/flush boundaries deterministic without a blocking pipe.
	binary.output_pointer().buffer_mode = .line
	return vm.transcoded_port(binary, transcoder_value(codec, eol, .raise)) or { panic(err.msg()) }
}

fn test_review_files_line_flush_error_after_short_write_ack_does_not_replay_encoded_batch() {
	mut vm := new()
	mut sink := &ReviewFilesLineSink{ chunk: 1, flush_fail_at: 1 }
	output := review_files_attached_line(mut vm, sink, .utf16, .cr)
	mut failed := false
	review_files_put(mut vm, output, 'Ω\n') or { failed = true }
	assert failed && sink.bytes == [u8(3), 0xa9, 0, 13]
	assert !output.output_pointer().busy
	vm.flush_output_port(output) or { panic(err.msg()) }
	assert sink.bytes == [u8(3), 0xa9, 0, 13]
	review_files_put(mut vm, output, 'B') or { panic(err.msg()) }
	vm.close_output_port(output) or { panic(err.msg()) }
	assert sink.bytes == [u8(3), 0xa9, 0, 13, 0, 66]
}

fn test_review_files_short_write_error_then_flush_error_retries_only_unaccepted_suffix() {
	mut vm := new()
	mut sink := &ReviewFilesLineSink{ chunk: 1, write_fail_at: 2, flush_fail_at: 1 }
	output := review_files_attached_line(mut vm, sink, .utf8, .lf)
	mut failed := false
	review_files_put(mut vm, output, '😀') or { failed = true }
	assert failed && sink.bytes == [u8(0xf0)]
	failed = false
	vm.flush_output_port(output) or { failed = true }
	assert failed && sink.bytes == [u8(0xf0), 0x9f, 0x98, 0x80]
	vm.flush_output_port(output) or { panic(err.msg()) }
	assert sink.bytes == [u8(0xf0), 0x9f, 0x98, 0x80]
	review_files_put(mut vm, output, '\n') or { panic(err.msg()) }
	assert sink.bytes == [u8(0xf0), 0x9f, 0x98, 0x80, 10]
	vm.close_output_port(output) or { panic(err.msg()) }
}

fn test_review_files_encoder_error_flushes_prior_converted_line_without_replaying_after_flush_error() {
	mut vm := new()
	mut sink := &ReviewFilesLineSink{ chunk: 1, flush_fail_at: 1 }
	output := review_files_attached_line(mut vm, sink, .latin1, .crnel)
	mut failed := false
	review_files_put(mut vm, output, 'A\nλZ') or { failed = true }
	assert failed && sink.bytes == [u8(65), 13, 0x85]
	assert sink.flushes == 1 && !output.output_pointer().busy
	vm.flush_output_port(output) or { panic(err.msg()) }
	assert sink.bytes == [u8(65), 13, 0x85]
	review_files_put(mut vm, output, 'B') or { panic(err.msg()) }
	vm.close_output_port(output) or { panic(err.msg()) }
	assert sink.bytes == [u8(65), 13, 0x85, 66]
}

fn test_review_files_binary_line_mode_flush_failure_does_not_resend_accepted_bytes() {
	mut vm := new()
	mut sink := &ReviewFilesLineSink{ chunk: 1, flush_fail_at: 1 }
	output := vm.output_port(sink, binary: true) or { panic(err.msg()) }
	output.output_pointer().buffer_mode = .line
	mut failed := false
	vm.write_bytevector(output, bytevector('A\nB'.bytes()), 0, 3) or { failed = true }
	assert failed && sink.bytes == 'A\nB'.bytes()
	vm.flush_output_port(output) or { panic(err.msg()) }
	vm.write_u8(output, `C`) or { panic(err.msg()) }
	assert sink.bytes == 'A\nBC'.bytes()
	vm.close_output_port(output) or { panic(err.msg()) }
}

fn test_review_files_owned_descriptor_is_released_after_failed_close_flush_with_or_without_transcoder() {
	$if linux {
		if !os.exists('/dev/full') { return }
		mut vm := new()
		for attached in [false, true] {
			binary := vm.open_file_output_port('/dev/full',
				no_fail:     true
				no_truncate: true
			) or { panic(err.msg()) }
			fd := binary.output_pointer().stream.file.fd
			output := if attached {
				vm.transcoded_port(binary, transcoder_value(.utf16, .cr, .raise)) or { panic(err.msg()) }
			} else {
				binary
			}
			if attached {
				review_files_put(mut vm, output, 'A') or { panic(err.msg()) }
			} else {
				vm.write_u8(output, 65) or { panic(err.msg()) }
			}
			mut failed := false
			vm.close_output_port(output) or { failed = true }
			assert failed && output.output_pointer().closed && !output.output_pointer().busy
			if _ := file_write_bytes(fd, [u8(0)]) {
				assert false
			} else {
				assert err.code() == 9, err.msg() // Linux EBADF, not ENOSPC.
			}
			vm.close_output_port(output) or { panic(err.msg()) }
		}
	}
}

fn test_review_files_imported_hygienic_literals_compatible_enum_sets_and_shadowing() {
	root := review_files_directory()
	defer { os.rmdir_all(root) or {} }
	path := os.join_path(root, 'alias.bin')
	os.write_file(path, 'ABCDE') or { panic(err.msg()) }
	mut vm := new()
	vm.define('path', string_value(path)) or { panic(err.msg()) }
	open := vm.lookup('open-file-output-port') or { panic(err.msg()) }
	vm.define('open-file-output-port', integer(0)) or { panic(err.msg()) }
	assert review_files_text(mut vm, '
 (import (prefix (only (rnrs io ports) open-file-output-port file-options buffer-mode output-port-buffer-mode) f:))
 (define-syntax safe-output
  (syntax-rules () ((_ where)
   (f:open-file-output-port where (f:file-options no-create no-truncate) (f:buffer-mode none)))))
 (define p (let ((no-create 0) (no-truncate 1) (none 2)
                 (file-options #f) (buffer-mode #f)) (safe-output path)))
 (put-u8 p 90) (close-port p)
 (list (f:output-port-buffer-mode p)
  (let ((f:file-options (lambda (n) (+ n 1)))) (f:file-options 41)))') == '(none 42)'
	assert eqv(open, vm.lookup('f:open-file-output-port') or { panic(err.msg()) })
	assert os.read_file(path) or { panic(err.msg()) } == 'ZBCDE'
	assert review_files_text(mut vm, "
 (define opts ((enum-set-constructor (make-enumeration '(no-truncate no-fail))) '(no-truncate no-fail)))
 (define q (f:open-file-output-port path opts (f:buffer-mode none)))
 (put-u8 q 81) (close-port q)
 (enum-set->list (f:file-options no-fail no-fail no-truncate))") == '(no-fail no-truncate)'
	assert os.read_file(path) or { panic(err.msg()) } == 'QBCDE'
}

fn test_review_files_cold_literal_results_survive_borrowed_arena_free_and_remain_valid_options() {
	root := review_files_directory()
	defer { os.rmdir_all(root) or {} }
	path := os.join_path(root, 'cold.bin')
	os.write_file(path, 'ABCDE') or { panic(err.msg()) }
	mut vm := new()
	mut exported_options := unspecified()
	mut exported_mode := unspecified()
	mut region := arena.new(chunk_size: 1048576)
	region.push()
	exported_options = vm.eval('(file-options no-create no-truncate)') or { panic(err.msg()) }
	exported_mode = vm.eval('(buffer-mode none)') or { panic(err.msg()) }
	assert !region.owns(exported_options.enumeration_pointer())
	region.pop()
	region.free()
	gc_collect()
	vm.define('saved-options', exported_options) or { panic(err.msg()) }
	vm.define('saved-mode', exported_mode) or { panic(err.msg()) }
	vm.define('path', string_value(path)) or { panic(err.msg()) }
	assert review_files_text(mut vm, '
 (define p (open-file-output-port path saved-options saved-mode))
 (put-u8 p 90) (close-port p)
 (list (enum-set->list saved-options) saved-mode)') == '((no-create no-truncate) none)'
	assert os.read_file(path) or { panic(err.msg()) } == 'ZBCDE'
}

fn test_review_files_buffer_mode_queries_validate_owner_and_preserve_closed_metadata() {
	mut vm := new()
	mut foreign := new()
	output := vm.open_output_string() or { panic(err.msg()) }
	query := vm.lookup('output-port-buffer-mode') or { panic(err.msg()) }
	assert (vm.call(query, [output]) or { panic(err.msg()) }).text() == 'none'
	vm.close_output_port(output) or { panic(err.msg()) }
	assert (vm.call(query, [output]) or { panic(err.msg()) }).text() == 'none'
	if _ := foreign.call(foreign.lookup('output-port-buffer-mode') or { panic(err.msg()) }, [output]) {
		assert false
	}
	if _ := vm.call(query, []) {
		assert false
	}
	if _ := vm.call(query, [integer(0)]) {
		assert false
	}
	input := vm.open_input_string('') or { panic(err.msg()) }
	if _ := vm.call(query, [input]) {
		assert false
	}
	vm.close_input_port(input) or { panic(err.msg()) }
	assert review_files_text(mut vm, '(list (buffer-mode? (quote none)) (buffer-mode? (quote bogus)) (buffer-mode? 0))') == '(#t #f #f)'
}
