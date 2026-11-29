module scheme

import arena
import os
import rand

// Prospective native binary combined-file tests against immutable79.
// No compiler, formatter or execution used when authoring this fixture.
fn cfi_review_directory() string {
	path := os.join_path(os.vtmp_dir(), 'vile-combined-files-' + rand.ulid())
	os.mkdir_all(path) or { panic(err.msg()) }
	return path
}

fn cfi_review_eval(mut vm VM, source string) string {
	return write(vm.eval(source) or { panic('${source}: ${err.msg()}') }) or { panic(err.msg()) }
}

fn cfi_review_bind(mut vm VM, path string, port Value) {
	vm.define('cfi-path', string_value(path)) or { panic(err.msg()) }
	vm.define('cfi-p', port) or { panic(err.msg()) }
}

fn cfi_review_preserve(mut vm VM, path string, mode PortBufferMode) Value {
	return vm.open_file_input_output_port(path,
		no_create:   true
		no_truncate: true
		buffer_mode: mode
	) or { panic(err.msg()) }
}

fn test_cfi_review_all_eight_option_masks_create_or_preserve_and_remain_read_write() {
	root := cfi_review_directory()
	defer { os.rmdir_all(root) or {} }
	mut vm := new()
	for mask in 0 .. 8 {
		for existing in [false, true] {
			path := os.join_path(root, '${mask}-${existing}.bin')
			if existing { os.write_file(path, 'ABCDE') or { panic(err.msg()) } }
			allowed := if existing { mask & 3 != 0 } else { mask & 1 == 0 }
			options := FilePortOptions{
				no_create:   mask & 1 != 0
				no_fail:     mask & 2 != 0
				no_truncate: mask & 4 != 0
				buffer_mode: .none
			}
			if p := vm.open_file_input_output_port(path, options) {
				assert allowed
				assert (vm.port_position(p) or { panic(err.msg()) }).whole() == 0
				preserved := existing && mask & 4 != 0
				first := vm.read_u8(p) or { panic(err.msg()) }
				if preserved {
					assert first.whole() == `A`
				} else {
					assert first.tag == .eof
				}
				vm.set_port_position(p, integer(0)) or { panic(err.msg()) }
				vm.write_u8(p, `Z`) or { panic(err.msg()) }
				vm.set_port_position(p, integer(0)) or { panic(err.msg()) }
				assert (vm.read_u8(p) or { panic(err.msg()) }).whole() == `Z`
				vm.close_port(p) or { panic(err.msg()) }
				assert (os.read_file(path) or { panic(err.msg()) }) == if preserved {
					'ZBCDE'
				} else {
					'Z'
				}
			} else {
				assert !allowed, err.msg()
				assert os.exists(path) == existing
				if existing {
					assert (os.read_file(path) or { panic(err.msg()) }) == 'ABCDE'
				}
			}
		}
	}
	assert vm.active.len == 0
}

fn test_cfi_review_scheme_one_through_four_arguments_use_binary_port_and_default_options() {
	root := cfi_review_directory()
	defer { os.rmdir_all(root) or {} }
	mut vm := new()
	for arity in 1 .. 5 {
		path := os.join_path(root, 'arity-${arity}.bin')
		vm.define('cfi-path', string_value(path)) or { panic(err.msg()) }
		args := match arity {
			1 { 'cfi-path' }
			2 { 'cfi-path (file-options)' }
			3 { 'cfi-path (file-options) (buffer-mode none)' }
			else { 'cfi-path (file-options) (buffer-mode none) #f' }
		}
		assert cfi_review_eval(mut vm, '(define cfi-p (open-file-input/output-port ${args}))
 (put-u8 cfi-p 65) (set-port-position! cfi-p 0)
 (list (port? cfi-p) (input-port? cfi-p) (output-port? cfi-p)
  (binary-port? cfi-p) (textual-port? cfi-p) (get-u8 cfi-p))') == '(#t #t #t #t #f 65)'
		vm.eval('(close-port cfi-p)') or { panic(err.msg()) }
		assert (os.read_file(path) or { panic(err.msg()) }) == 'A'
	}
}

fn test_cfi_review_peek_write_read_uses_logical_zero_position_in_every_buffer_mode() {
	root := cfi_review_directory()
	defer { os.rmdir_all(root) or {} }
	mut vm := new()
	for mode in [PortBufferMode.none, .block, .line] {
		path := os.join_path(root, '${mode}.bin')
		os.write_file(path, 'abcdef') or { panic(err.msg()) }
		p := cfi_review_preserve(mut vm, path, mode)
		assert (vm.peek_u8(p) or { panic(err.msg()) }).whole() == `a`
		assert (vm.port_position(p) or { panic(err.msg()) }).whole() == 0
		vm.write_u8(p, `X`) or { panic(err.msg()) }
		assert (vm.port_position(p) or { panic(err.msg()) }).whole() == 1
		assert (vm.read_u8(p) or { panic(err.msg()) }).whole() == `b`
		assert (vm.port_position(p) or { panic(err.msg()) }).whole() == 2
		vm.close_port(p) or { panic(err.msg()) }
		assert (os.read_file(path) or { panic(err.msg()) }) == 'Xbcdef'
	}
}

fn test_cfi_review_read_write_read_does_not_write_at_physical_read_ahead_end() {
	root := cfi_review_directory()
	defer { os.rmdir_all(root) or {} }
	mut vm := new()
	for mode in [PortBufferMode.none, .block, .line] {
		path := os.join_path(root, '${mode}.bin')
		os.write_file(path, 'abcdef') or { panic(err.msg()) }
		p := cfi_review_preserve(mut vm, path, mode)
		assert (vm.read_u8(p) or { panic(err.msg()) }).whole() == `a`
		assert (vm.port_position(p) or { panic(err.msg()) }).whole() == 1
		vm.write_u8(p, `X`) or { panic(err.msg()) }
		assert (vm.port_position(p) or { panic(err.msg()) }).whole() == 2
		assert (vm.read_u8(p) or { panic(err.msg()) }).whole() == `c`
		assert (vm.port_position(p) or { panic(err.msg()) }).whole() == 3
		vm.close_port(p) or { panic(err.msg()) }
		assert (os.read_file(path) or { panic(err.msg()) }) == 'aXcdef'
	}
}

fn test_cfi_review_buffered_write_read_flushes_once_and_starts_read_at_pending_end() {
	root := cfi_review_directory()
	defer { os.rmdir_all(root) or {} }
	mut vm := new()
	for mode in [PortBufferMode.none, .block, .line] {
		path := os.join_path(root, '${mode}.bin')
		os.write_file(path, 'abcdef') or { panic(err.msg()) }
		p := cfi_review_preserve(mut vm, path, mode)
		vm.write_bytevector(p, bytevector('XY'.bytes()), 0, 2) or { panic(err.msg()) }
		assert (vm.port_position(p) or { panic(err.msg()) }).whole() == 2
		assert (vm.read_u8(p) or { panic(err.msg()) }).whole() == `c`
		assert (os.read_file(path) or { panic(err.msg()) }) == 'XYcdef'
		vm.flush_output_port(p) or { panic(err.msg()) }
		assert (vm.read_u8(p) or { panic(err.msg()) }).whole() == `d`
		vm.close_port(p) or { panic(err.msg()) }
		assert (os.read_file(path) or { panic(err.msg()) }) == 'XYcdef'
	}
}

fn test_cfi_review_line_flush_after_input_replaces_exact_bytes_without_duplicate_acknowledgment() {
	root := cfi_review_directory()
	defer { os.rmdir_all(root) or {} }
	mut vm := new()
	for mode in [PortBufferMode.none, .block, .line] {
		path := os.join_path(root, '${mode}.bin')
		os.write_file(path, 'abcdef') or { panic(err.msg()) }
		p := cfi_review_preserve(mut vm, path, mode)
		vm.read_u8(p) or { panic(err.msg()) }
		vm.write_bytevector(p, bytevector('X\n'.bytes()), 0, 2) or { panic(err.msg()) }
		if mode != .block {
			assert (os.read_file(path) or { panic(err.msg()) }) == 'aX\ndef'
		}
		assert (vm.port_position(p) or { panic(err.msg()) }).whole() == 3
		assert (vm.read_u8(p) or { panic(err.msg()) }).whole() == `d`
		vm.flush_output_port(p) or { panic(err.msg()) }
		vm.close_port(p) or { panic(err.msg()) }
		assert (os.read_file(path) or { panic(err.msg()) }) == 'aX\ndef'
	}
}

fn test_cfi_review_input_half_close_after_peek_keeps_output_at_unconsumed_position() {
	root := cfi_review_directory()
	defer { os.rmdir_all(root) or {} }
	mut vm := new()
	for mode in [PortBufferMode.none, .block, .line] {
		path := os.join_path(root, '${mode}.bin')
		os.write_file(path, 'abcdef') or { panic(err.msg()) }
		p := cfi_review_preserve(mut vm, path, mode)
		cfi_review_bind(mut vm, path, p)
		vm.peek_u8(p) or { panic(err.msg()) }
		vm.close_input_port(p) or { panic(err.msg()) }
		assert cfi_review_eval(mut vm, '(list (input-port-open? cfi-p) (output-port-open? cfi-p))') == '(#f #t)'
		assert (vm.port_position(p) or { panic(err.msg()) }).whole() == 0
		if _ := vm.read_u8(p) {
			assert false
		}
		vm.write_u8(p, `X`) or { panic(err.msg()) }
		vm.close_input_port(p) or { panic(err.msg()) }
		vm.close_port(p) or { panic(err.msg()) }
		assert (os.read_file(path) or { panic(err.msg()) }) == 'Xbcdef'
	}
}

fn test_cfi_review_output_half_close_preserves_cached_input_and_input_position_capabilities() {
	root := cfi_review_directory()
	defer { os.rmdir_all(root) or {} }
	mut vm := new()
	for mode in [PortBufferMode.none, .block, .line] {
		path := os.join_path(root, '${mode}.bin')
		os.write_file(path, 'abcdef') or { panic(err.msg()) }
		p := cfi_review_preserve(mut vm, path, mode)
		cfi_review_bind(mut vm, path, p)
		vm.peek_u8(p) or { panic(err.msg()) }
		vm.close_output_port(p) or { panic(err.msg()) }
		assert cfi_review_eval(mut vm, '(list (input-port-open? cfi-p) (output-port-open? cfi-p))') == '(#t #f)'
		assert vm.port_has_position(p) or { panic(err.msg()) }
		assert vm.port_has_set_position(p) or { panic(err.msg()) }
		assert (vm.port_position(p) or { panic(err.msg()) }).whole() == 0
		assert (vm.read_bytevector(p, 2) or { panic(err.msg()) }).bytevector_pointer().bytes == 'ab'.bytes()
		vm.set_port_position(p, integer(4)) or { panic(err.msg()) }
		assert (vm.read_u8(p) or { panic(err.msg()) }).whole() == `e`
		if _ := vm.write_u8(p, `X`) {
			assert false
		}
		vm.close_port(p) or { panic(err.msg()) }
		assert (os.read_file(path) or { panic(err.msg()) }) == 'abcdef'
	}
}

fn test_cfi_review_position_get_set_continue_through_output_after_input_half_close() {
	root := cfi_review_directory()
	defer { os.rmdir_all(root) or {} }
	mut vm := new()
	path := os.join_path(root, 'positions.bin')
	os.write_file(path, 'abcdef') or { panic(err.msg()) }
	p := cfi_review_preserve(mut vm, path, .block)
	vm.read_u8(p) or { panic(err.msg()) }
	vm.close_input_port(p) or { panic(err.msg()) }
	assert vm.port_has_position(p) or { panic(err.msg()) }
	assert vm.port_has_set_position(p) or { panic(err.msg()) }
	assert (vm.port_position(p) or { panic(err.msg()) }).whole() == 1
	vm.set_port_position(p, integer(4)) or { panic(err.msg()) }
	vm.write_u8(p, `Z`) or { panic(err.msg()) }
	assert (vm.port_position(p) or { panic(err.msg()) }).whole() == 5
	vm.set_port_position(p, integer(0)) or { panic(err.msg()) }
	vm.write_u8(p, `Y`) or { panic(err.msg()) }
	vm.close_port(p) or { panic(err.msg()) }
	assert (os.read_file(path) or { panic(err.msg()) }) == 'YbcdZf'
	assert !(vm.port_has_position(p) or { panic(err.msg()) })
	assert !(vm.port_has_set_position(p) or { panic(err.msg()) })
	if _ := vm.port_position(p) {
		assert false
	}
	if _ := vm.set_port_position(p, integer(0)) {
		assert false
	}
}

fn test_cfi_review_eof_write_extension_and_seek_restore_share_one_binary_cursor() {
	root := cfi_review_directory()
	defer { os.rmdir_all(root) or {} }
	mut vm := new()
	path := os.join_path(root, 'eof.bin')
	os.write_file(path, 'abcdef') or { panic(err.msg()) }
	p := cfi_review_preserve(mut vm, path, .block)
	assert (vm.read_bytevector(p, 6) or { panic(err.msg()) }).bytevector_pointer().bytes == 'abcdef'.bytes()
	assert (vm.peek_u8(p) or { panic(err.msg()) }).tag == .eof
	assert (vm.port_position(p) or { panic(err.msg()) }).whole() == 6
	vm.write_u8(p, `Z`) or { panic(err.msg()) }
	assert (vm.port_position(p) or { panic(err.msg()) }).whole() == 7
	assert (vm.peek_u8(p) or { panic(err.msg()) }).tag == .eof
	vm.set_port_position(p, integer(6)) or { panic(err.msg()) }
	assert (vm.read_u8(p) or { panic(err.msg()) }).whole() == `Z`
	vm.set_port_position(p, integer(0)) or { panic(err.msg()) }
	assert (vm.read_bytevector(p, 7) or { panic(err.msg()) }).bytevector_pointer().bytes == 'abcdefZ'.bytes()
	vm.close_port(p) or { panic(err.msg()) }
	assert (os.read_file(path) or { panic(err.msg()) }) == 'abcdefZ'
}

fn test_cfi_review_invalid_seek_leaves_cursor_and_pending_write_result_unchanged() {
	root := cfi_review_directory()
	defer { os.rmdir_all(root) or {} }
	mut vm := new()
	path := os.join_path(root, 'seek-error.bin')
	os.write_file(path, 'abcdef') or { panic(err.msg()) }
	p := cfi_review_preserve(mut vm, path, .block)
	vm.write_bytevector(p, bytevector('XY'.bytes()), 0, 2) or { panic(err.msg()) }
	for position in [integer(-1), boolean(false), real(1.0)] {
		if _ := vm.set_port_position(p, position) {
			assert false
		}
		assert (vm.port_position(p) or { panic(err.msg()) }).whole() == 2
	}
	assert (vm.read_u8(p) or { panic(err.msg()) }).whole() == `c`
	vm.close_port(p) or { panic(err.msg()) }
	assert (os.read_file(path) or { panic(err.msg()) }) == 'XYcdef'
}

fn test_cfi_review_owned_descriptor_survives_first_half_close_and_is_released_on_final_close_once() {
	root := cfi_review_directory()
	defer { os.rmdir_all(root) or {} }
	mut vm := new()
	for input_first in [true, false] {
		path := os.join_path(root, '${input_first}.bin')
		os.write_file(path, 'abcdef') or { panic(err.msg()) }
		p := cfi_review_preserve(mut vm, path, .block)
		// Existing owned-port descriptor observation, not a proposed combined layout.
		fd := p.output_pointer().stream.file.fd
		vm.peek_u8(p) or { panic(err.msg()) }
		if input_first {
			vm.close_input_port(p) or { panic(err.msg()) }
			vm.write_u8(p, `X`) or { panic(err.msg()) }
		} else {
			vm.close_output_port(p) or { panic(err.msg()) }
			assert (vm.read_u8(p) or { panic(err.msg()) }).whole() == `a`
		}
		assert (file_port_position(fd, 0, true) or { panic(err.msg()) }) >= 0
		gc_collect()
		vm.close_port(p) or { panic(err.msg()) }
		if _ := file_port_position(fd, 0, true) {
			assert false
		} else {
			assert err.code() == C.EBADF, err.msg()
		}
		vm.close_input_port(p) or { panic(err.msg()) }
		vm.close_output_port(p) or { panic(err.msg()) }
		vm.close_port(p) or { panic(err.msg()) }
		assert (os.read_file(path) or { panic(err.msg()) }) == if input_first {
			'Xbcdef'
		} else {
			'abcdef'
		}
	}
}

fn test_cfi_review_invalid_optional_arguments_and_nul_paths_have_no_create_or_truncate_effects() {
	root := cfi_review_directory()
	defer { os.rmdir_all(root) or {} }
	mut vm := new()
	for existing in [false, true] {
		path := os.join_path(root, '${existing}.bin')
		if existing { os.write_file(path, 'KEEP') or { panic(err.msg()) } }
		vm.define('cfi-path', string_value(path)) or { panic(err.msg()) }
		for code in ['(open-file-input/output-port)', '(open-file-input/output-port 0)',
			'(open-file-input/output-port cfi-path #f)',
			'(open-file-input/output-port cfi-path (file-options no-fail) 0)',
			'(open-file-input/output-port cfi-path (file-options no-fail) (quote bad))',
			'(open-file-input/output-port cfi-path (file-options no-fail) (buffer-mode none) #t)',
			'(open-file-input/output-port cfi-path (file-options no-fail) (buffer-mode none) (utf-8-codec))',
			'(open-file-input/output-port cfi-path (make-enumeration (quote (no-fail unknown))))',
			'(open-file-input/output-port cfi-path (file-options no-fail) (buffer-mode none) #f 0)'] {
			if _ := vm.eval(code) {
				assert false, code
			}
			assert os.exists(path) == existing
			if existing {
				assert (os.read_file(path) or { panic(err.msg()) }) == 'KEEP'
			}
		}
		for options in [
			FilePortOptions{ no_fail: true, buffer_mode: unsafe { PortBufferMode(255) } },
			FilePortOptions{ no_fail: true, transcoder: boolean(true) },
		] {
			if _ := vm.open_file_input_output_port(path, options) {
				assert false
			}
			assert os.exists(path) == existing
			if existing {
				assert (os.read_file(path) or { panic(err.msg()) }) == 'KEEP'
			}
		}
		if _ := vm.open_file_input_output_port(path + '\x00suffix', no_fail: true) {
			assert false
		}
		assert os.exists(path) == existing
		if existing {
			assert (os.read_file(path) or { panic(err.msg()) }) == 'KEEP'
		}
	}
	assert vm.active.len == 0
}

fn test_cfi_review_vile_escaped_constructor_name_shares_scheme_port_and_cursor() {
	root := cfi_review_directory()
	defer { os.rmdir_all(root) or {} }
	path := os.join_path(root, 'λ😀.bin')
	os.write_file(path, 'abcdef') or { panic(err.msg()) }
	mut vm := new()
	vm.define('cfi-path', string_value(path)) or { panic(err.msg()) }
	result := vm.eval_alt('cfi-p := |open-file-input/output-port|(cfi-path, file-options(no-create, no-truncate), buffer-mode(none), #f)
 peek-u8(cfi-p)
 put-u8(cfi-p, 88)
 read-u8(cfi-p)') or { panic(err.msg()) }
	assert result.whole() == `b`
	assert cfi_review_eval(mut vm, '(list (binary-port? cfi-p) (port-position cfi-p) (output-port-buffer-mode cfi-p))') == '(#t 2 none)'
	vm.eval('(close-port cfi-p)') or { panic(err.msg()) }
	assert (os.read_file(path) or { panic(err.msg()) }) == 'Xbcdef'
}

fn test_cfi_review_controller_escape_after_input_half_close_keeps_output_until_resumed_return() {
	root := cfi_review_directory()
	defer { os.rmdir_all(root) or {} }
	path := os.join_path(root, 'controller.bin')
	os.write_file(path, 'abcdef') or { panic(err.msg()) }
	mut vm := new()
	vm.define('cfi-path', string_value(path)) or { panic(err.msg()) }
	assert cfi_review_eval(mut vm, '(define cfi-k #f) (define cfi-leave #f)
 (define cfi-p (open-file-input/output-port cfi-path (file-options no-create no-truncate)))
 (call/cc (lambda (leave) (set! cfi-leave leave)
  (call-with-values (lambda () (call-with-port cfi-p (lambda (q)
   (peek-u8 q) (close-input-port q)
   (call/cc (lambda (k) (set! cfi-k k) (cfi-leave 23))) (values 7 8)))) list)))') == '23'
	assert cfi_review_eval(mut vm, '(list (input-port-open? cfi-p) (output-port-open? cfi-p) (port-position cfi-p))') == '(#f #t 0)'
	vm.eval('(put-u8 cfi-p 88)') or { panic(err.msg()) }
	gc_collect()
	assert cfi_review_eval(mut vm, '(cfi-k 1)') == '(7 8)'
	assert cfi_review_eval(mut vm, '(list (input-port-open? cfi-p) (output-port-open? cfi-p))') == '(#f #f)'
	assert (os.read_file(path) or { panic(err.msg()) }) == 'Xbcdef'
	assert vm.active.len == 0
}

fn test_cfi_review_cold_caller_arena_files_close_before_free_while_vm_persists() {
	root := cfi_review_directory()
	defer { os.rmdir_all(root) or {} }
	path := os.join_path(root, 'arena.bin')
	mut vm := new()
	vm.define('cfi-live', boolean(false)) or { panic(err.msg()) }
	for _ in 0 .. 3 {
		os.write_file(path, 'abcdef') or { panic(err.msg()) }
		mut region := arena.new()
		region.push()
		p := cfi_review_preserve(mut vm, path, .block)
		vm.define('cfi-live', p) or { panic(err.msg()) }
		gc_collect()
		assert (vm.read_u8(p) or { panic(err.msg()) }).whole() == `a`
		vm.write_u8(p, `X`) or { panic(err.msg()) }
		assert (vm.read_u8(p) or { panic(err.msg()) }).whole() == `c`
		vm.close_input_port(p) or { panic(err.msg()) }
		vm.close_port(p) or { panic(err.msg()) }
		assert vm.active.len == 0
		vm.define('cfi-live', boolean(false)) or { panic(err.msg()) }
		region.pop()
		region.free()
		assert (os.read_file(path) or { panic(err.msg()) }) == 'aXcdef'
	}
	gc_collect()
	assert cfi_review_eval(mut vm, '(list cfi-live (+ 20 22))') == '(#f 42)'
}
