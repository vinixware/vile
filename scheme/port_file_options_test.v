module scheme

import arena
import os
import rand

fn selected_file_test_directory() string {
	path := os.join_path(os.vtmp_dir(), 'vile-selected-files-' + rand.ulid())
	os.mkdir_all(path) or { panic(err.msg()) }
	return path
}

fn selected_file_text(mut vm VM, source string) string {
	return write(vm.eval(source) or { panic(err.msg()) }) or { panic(err.msg()) }
}

fn test_file_option_literals_are_actual_shared_enumerations_with_literal_names() {
	mut vm := new()
	assert selected_file_text(mut vm, '(list
	 (enum-set->list (file-options))
	 (enum-set->list (file-options no-truncate no-fail no-create no-fail))
	 (enum-set->list (enum-set-union (file-options no-fail) (file-options no-truncate)))
	 (enum-set->list (enum-set-universe (file-options))))') == '(() (no-create no-fail no-truncate) (no-fail no-truncate) (no-create no-fail no-truncate))'
	assert selected_file_text(mut vm, '(let ((no-fail 0)) (enum-set->list (file-options no-fail)))') == '(no-fail)'
	assert selected_file_text(mut vm, '(let ((file-options (lambda (n) (+ n 1))) (buffer-mode (lambda (n) (- n 1)))) (list (file-options 41) (buffer-mode 43)))') == '(42 42)'
	assert selected_file_text(mut vm, '(define-syntax options (syntax-rules () ((_) (file-options no-fail))))
	 (let ((file-options 0) (no-fail 1)) (enum-set->list (options)))') == '(no-fail)'
}

fn test_file_option_matrix_handles_existing_and_missing_files_without_append() {
	root := selected_file_test_directory()
	defer { os.rmdir_all(root) or {} }
	mut vm := new()
	for mask in 0 .. 8 {
		for existing in [false, true] {
			path := os.join_path(root, '${mask}-${existing}.bin')
			if existing { os.write_file(path, 'ABCDE') or { panic(err.msg()) } }
			options := FilePortOptions{ no_create: mask & 1 != 0, no_fail: mask & 2 != 0, no_truncate: mask & 4 != 0 }
			allowed := if existing { mask & 3 != 0 } else { mask & 1 == 0 }
			if output := vm.open_file_output_port(path, options) {
				assert allowed
				assert output.output_pointer().binary
				assert (vm.port_position(output) or { panic(err.msg()) }).whole() == 0
				vm.write_u8(output, `Z`) or { panic(err.msg()) }
				vm.close_output_port(output) or { panic(err.msg()) }
				assert (os.read_file(path) or { panic(err.msg()) }) == if existing && mask & 4 != 0 {
					'ZBCDE'
				} else {
					'Z'
				}
			} else {
				assert !allowed, err.msg()
				assert os.exists(path) == existing
				if existing {
					assert os.read_file(path) or { panic(err.msg()) } == 'ABCDE'
				}
			}
		}
	}
}

fn test_selected_input_options_are_validated_but_do_not_create_or_truncate_input() {
	root := selected_file_test_directory()
	defer { os.rmdir_all(root) or {} }
	path := os.join_path(root, 'λ😀.bin')
	os.write_file(path, 'Aλ') or { panic(err.msg()) }
	mut vm := new()
	for mask in 0 .. 8 {
		input := vm.open_file_input_port(path,
			no_create:   mask & 1 != 0
			no_fail:     mask & 2 != 0
			no_truncate: mask & 4 != 0
			buffer_mode: .none
		) or { panic(err.msg()) }
		assert input.input_pointer().read_size == 1
		assert (vm.read_u8(input) or { panic(err.msg()) }).whole() == 65
		assert (vm.port_position(input) or { panic(err.msg()) }).whole() == 1
		vm.set_port_position(input, integer(0)) or { panic(err.msg()) }
		vm.close_input_port(input) or { panic(err.msg()) }
	}
	if _ := vm.open_file_input_port(os.join_path(root, 'absent')) {
		assert false
	}
	assert os.read_file(path) or { panic(err.msg()) } == 'Aλ'
}

fn test_selected_output_modes_flush_block_none_and_line_as_documented() {
	root := selected_file_test_directory()
	defer { os.rmdir_all(root) or {} }
	mut vm := new()
	for mode in [PortBufferMode.block, .none, .line] {
		path := os.join_path(root, '${mode}.bin')
		port := vm.open_file_output_port(path, buffer_mode: mode) or { panic(err.msg()) }
		vm.write_u8(port, `A`) or { panic(err.msg()) }
		assert (os.read_file(path) or { panic(err.msg()) }) == if mode == .none { 'A' } else { '' }
		vm.write_u8(port, `\n`) or { panic(err.msg()) }
		assert (os.read_file(path) or { panic(err.msg()) }) == if mode == .block {
			''
		} else {
			'A\n'
		}
		vm.flush_output_port(port) or { panic(err.msg()) }
		assert (os.read_file(path) or { panic(err.msg()) }) == 'A\n'
		assert file_output_buffer_mode(mut vm, [port]) or { panic(err.msg()) }.text() == buffer_mode_name(mode)
		vm.close_output_port(port) or { panic(err.msg()) }
		assert file_output_buffer_mode(mut vm, [port]) or { panic(err.msg()) }.text() == buffer_mode_name(mode)
	}
}

fn test_selected_transcoded_line_output_flushes_converted_endings_and_reads_them_back() {
	root := selected_file_test_directory()
	defer { os.rmdir_all(root) or {} }
	mut vm := new()
	for codec in [CodecKind.utf8, .utf16, .latin1] {
		for eol in [EolStyle.cr, .crlf, .nel, .crnel] {
			path := os.join_path(root, '${codec}-${eol}.bin')
			options := transcoder_value(codec, eol, .raise)
			output := vm.open_file_output_port(path, buffer_mode: .line, transcoder: options) or { panic(err.msg()) }
			port_put_string(mut vm, [output, string_value('A\nB')]) or { panic(err.msg()) }
			assert (os.file_size(path)) > 0
			assert file_output_buffer_mode(mut vm, [output]) or { panic(err.msg()) }.text() == 'line'
			vm.close_output_port(output) or { panic(err.msg()) }
			input := vm.open_file_input_port(path, buffer_mode: .none, transcoder: options) or { panic(err.msg()) }
			assert port_get_string_all(mut vm, [input]) or { panic(err.msg()) }.text() == 'A\nB'
			vm.close_input_port(input) or { panic(err.msg()) }
		}
	}
}

fn test_selected_file_arguments_fail_before_creation_or_truncation() {
	root := selected_file_test_directory()
	defer { os.rmdir_all(root) or {} }
	path := os.join_path(root, 'safe.bin')
	mut vm := new()
	vm.define('path', string_value(path)) or { panic(err.msg()) }
	for existing in [false, true] {
		if existing { os.write_file(path, 'KEEP') or { panic(err.msg()) } }
		for source in [
			'(open-file-output-port path #f)',
			'(open-file-output-port path (file-options no-fail) 0)',
			'(open-file-output-port path (file-options no-fail) (buffer-mode none) #t)',
			'(open-file-output-port path (file-options no-fail) (buffer-mode none) (utf-8-codec))',
			'(open-file-output-port path (make-enumeration (list (quote other))))',
			'(open-file-output-port path (file-options no-fail) (buffer-mode none) #f 0)',
			'(open-file-input-port path (file-options) (quote bad))',
		] {
			if _ := vm.eval(source) {
				assert false, source
			}
			assert os.exists(path) == existing
			if existing {
				assert os.read_file(path) or { panic(err.msg()) } == 'KEEP'
			}
		}
	}
}

fn test_selected_file_scheme_options_accept_compatible_enum_sets_and_pristine_imports() {
	root := selected_file_test_directory()
	defer { os.rmdir_all(root) or {} }
	path := os.join_path(root, 'safe.bin')
	os.write_file(path, 'ABC') or { panic(err.msg()) }
	mut vm := new()
	vm.define('path', string_value(path)) or { panic(err.msg()) }
	vm.eval('(define opts ((enum-set-constructor (make-enumeration (quote (no-truncate no-fail)))) (quote (no-fail no-truncate))))
	 (define open-file-output-port 0)
	 (import (prefix (only (rnrs io ports) open-file-output-port file-options buffer-mode output-port-buffer-mode) r:))
	 (define p (r:open-file-output-port path opts (r:buffer-mode none))) (put-u8 p 90) (close-port p)') or { panic(err.msg()) }
	assert os.read_file(path) or { panic(err.msg()) } == 'ZBC'
	assert selected_file_text(mut vm, '(list (r:output-port-buffer-mode p) (enum-set->list (r:file-options no-create)))') == '(none (no-create))'
}

fn test_selected_file_vile_syntax_literals_and_optional_transcoder_use_same_ports() {
	root := selected_file_test_directory()
	defer { os.rmdir_all(root) or {} }
	path := os.join_path(root, 'vile.bin')
	mut vm := new()
	vm.define('path', string_value(path)) or { panic(err.msg()) }
	result := vm.eval_alt('p := open-file-output-port(path,file-options(),buffer-mode(none),make-transcoder(utf-8-codec(),eol-style(crlf)))
	 put-string(p,"Aλ\\n")
	 close-port(p)
	 [output-port-buffer-mode(p),buffer-mode?(buffer-mode(line)),enum-set->list(file-options(no-fail))]') or { panic(err.msg()) }
	assert write(result) or { panic(err.msg()) } == '#(none #t (no-fail))'
	assert os.read_file(path) or { panic(err.msg()) } == 'Aλ\r\n'
}

fn selected_file_create_racer(path string, ready chan bool, start chan bool) bool {
	mut vm := new()
	ready <- true
	_ := <-start
	if port := vm.open_file_output_port(path) {
		vm.close_output_port(port) or { panic(err.msg()) }
		return true
	}
	return false
}

fn test_selected_exclusive_create_allows_only_one_concurrent_creator() {
	root := selected_file_test_directory()
	defer { os.rmdir_all(root) or {} }
	path := os.join_path(root, 'race.bin')
	ready := chan bool{cap: 16}
	start := chan bool{cap: 16}
	mut jobs := []thread bool{}
	for _ in 0 .. 16 { jobs << spawn selected_file_create_racer(path, ready, start) }
	for _ in 0 .. 16 { _ := <-ready }
	for _ in 0 .. 16 { start <- true }
	mut winners := 0
	for job in jobs { if job.wait() { winners++ } }
	assert winners == 1
}

fn test_selected_file_literals_and_prepared_mode_queries_do_not_allocate_per_call() {
	mut region := arena.new()
	region.push()
	defer {
		region.pop()
		region.free()
	}
	mut vm := new()
	port := vm.open_output_string() or { panic(err.msg()) }
	query := [port]
	predicate := [file_buffer_mode_symbols[0]]
	before := region.used()
	for _ in 0 .. 1000 {
		assert file_option_mask(file_option_sets[3]) or { panic(err.msg()) } == 3
		assert file_buffer_modep(mut vm, predicate) or { panic(err.msg()) }.is_true()
		assert file_output_buffer_mode(mut vm, query) or { panic(err.msg()) }.text() == 'none'
	}
	assert region.used() == before
	assert !region.owns(file_option_sets.data)
	for value in file_option_sets {
		assert !region.owns(value.enumeration_pointer())
	}
}

fn test_selected_file_invalid_syntax_modes_and_arities_are_errors() {
	mut vm := new()
	for source in ['(file-options other)', '(file-options 0)', '(buffer-mode)', '(buffer-mode 0)',
		'(buffer-mode other)', '(buffer-mode none block)', '(buffer-mode?)',
		'(output-port-buffer-mode 0)', '(output-port-buffer-mode (open-input-string ""))',
		'(open-file-input-port)', '(open-file-output-port 0)'] {
		if _ := vm.eval(source) {
			assert false, source
		}
	}
	assert selected_file_text(mut vm, '(list (buffer-mode? 0) (buffer-mode? (quote bad))
	 (buffer-mode? (buffer-mode block)) (buffer-mode? (buffer-mode none)) (buffer-mode? (buffer-mode line)))') == '(#f #f #t #t #t)'
}

@[heap]
struct SelectedLineFlushSink {
mut:
	bytes []u8
	fail  bool = true
}

fn (mut sink SelectedLineFlushSink) write(bytes []u8) !int {
	sink.bytes << bytes
	return bytes.len
}

fn (mut sink SelectedLineFlushSink) flush() ! {
	if sink.fail {
		sink.fail = false
		return error('flush failed')
	}
}

fn test_selected_transcoded_line_flush_failure_does_not_replay_accepted_encoded_bytes() {
	mut vm := new()
	mut sink := &SelectedLineFlushSink{}
	binary := vm.output_port(sink, binary: true) or { panic(err.msg()) }
	binary.output_pointer().buffer_mode = .line
	output := vm.transcoded_port(binary, transcoder_value(.utf16, .cr, .raise)) or { panic(err.msg()) }
	if _ := port_put_string(mut vm, [output, string_value('A\n')]) {
		assert false
	}
	assert sink.bytes == [u8(0), 65, 0, 13]
	vm.flush_output_port(output) or { panic(err.msg()) }
	assert sink.bytes == [u8(0), 65, 0, 13]
	vm.close_output_port(output) or { panic(err.msg()) }
}

fn test_selected_descriptor_close_releases_file_even_after_flush_error() {
	$if linux {
		if !os.exists('/dev/full') { return }
		mut vm := new()
		for encoded in [false, true] {
			port := vm.open_file_output_port('/dev/full', no_create: true, no_truncate: true) or { panic(err.msg()) }
			stream := port.output_pointer().stream
			output := if encoded {
				vm.transcoded_port(port, transcoder_value(.utf8, .none, .raise)) or { panic(err.msg()) }
			} else {
				port
			}
			if encoded {
				port_put_string(mut vm, [output, string_value('pending')]) or { panic(err.msg()) }
			} else {
				vm.write_u8(output, 65) or { panic(err.msg()) }
			}
			if _ := vm.close_output_port(output) {
				assert false
			}
			assert output.output_pointer().closed && !stream.file.is_opened
			if _ := file_write_bytes(stream.file.fd, [u8(90)]) {
				assert false
			} else {
				assert err.code() == C.EBADF
			}
			vm.close_output_port(output) or { panic(err.msg()) }
		}
	}
}
