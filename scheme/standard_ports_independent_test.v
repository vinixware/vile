module scheme

import arena
import os
import rand

// Isolated Owner stdio fixtures, never process-wide fd redirection. Authored
// against io35 without compiler/test execution. Fake FILE reads are POSIX-only.
fn review_standard_path(text string) string {
	path := os.join_path(os.vtmp_dir(), 'vile-standard-independent-' + rand.ulid())
	os.write_file(path, text) or { panic(err.msg()) }
	return path
}

fn review_standard_text(mut vm VM, source string) string {
	return write(vm.eval(source) or { panic('${source}: ${err.msg()}') }) or { panic(err.msg()) }
}

fn review_standard_clean(vm &VM) {
	assert vm.active.len == 0
	assert isnil(vm.ports) || isnil(vm.ports.bindings)
}

fn test_review_standard_default_and_binary_initialization_order_share_one_live_file_cursor() {
	$if windows {
		return
	}
	for binary_first in [false, true] {
		path := review_standard_path('ABCD')
		mut file := os.open_file(path, 'rb') or { panic(err.msg()) }
		mut vm := new()
		mut fixture_stream := vm.standard_stream(0)
		fixture_stream.file = file
		mut text := unspecified()
		mut binary := unspecified()
		if binary_first {
			binary = vm.standard_input_port() or { panic(err.msg()) }
			text = vm.current_input_port() or { panic(err.msg()) }
		} else {
			text = vm.current_input_port() or { panic(err.msg()) }
			binary = vm.standard_input_port() or { panic(err.msg()) }
		}
		assert !eqv(text, binary)
		assert !text.input_pointer().binary && binary.input_pointer().binary
		assert (vm.read_char(text) or { panic(err.msg()) }).as_character() or { panic(err.msg()) } == `A`
		assert (vm.read_u8(binary) or { panic(err.msg()) }).whole() == `B`
		vm.close_input_port(binary) or { panic(err.msg()) }
		next := vm.standard_input_port() or { panic(err.msg()) }
		assert (vm.read_u8(next) or { panic(err.msg()) }).whole() == `C`
		assert (vm.read_char(text) or { panic(err.msg()) }).as_character() or { panic(err.msg()) } == `D`
		assert (vm.read_u8(next) or { panic(err.msg()) }).tag == .eof
		vm.close_input_port(text) or { panic(err.msg()) }
		vm.close_input_port(next) or { panic(err.msg()) }
		assert file.is_opened && vm.owner.stdio.streams[0].file.is_opened
		file.close()
		os.rm(path) or { panic(err.msg()) }
	}
}

fn test_review_standard_text_scalar_peek_and_binary_byte_peek_belong_to_separate_wrappers() {
	$if windows {
		return
	}
	path := review_standard_path('λABC')
	defer { os.rm(path) or {} }
	mut file := os.open_file(path, 'rb') or { panic(err.msg()) }
	defer { file.close() }
	mut vm := new()
	mut fixture_stream := vm.standard_stream(0)
	fixture_stream.file = file
	text := vm.current_input_port() or { panic(err.msg()) }
	a := vm.standard_input_port() or { panic(err.msg()) }
	b := vm.standard_input_port() or { panic(err.msg()) }
	assert (vm.peek_char(text) or { panic(err.msg()) }).as_character() or { panic(err.msg()) } == `λ`
	assert (vm.read_u8(a) or { panic(err.msg()) }).whole() == `A`
	assert (vm.peek_u8(b) or { panic(err.msg()) }).whole() == `B`
	assert (vm.read_char(text) or { panic(err.msg()) }).as_character() or { panic(err.msg()) } == `λ`
	vm.close_input_port(b) or { panic(err.msg()) }
	// Closing b discards only its private lookahead; B is already consumed from
	// the shared FILE and does not reappear in another wrapper.
	assert (vm.read_u8(a) or { panic(err.msg()) }).whole() == `C`
	assert (vm.read_char(text) or { panic(err.msg()) }).tag == .eof
	vm.close_input_port(a) or { panic(err.msg()) }
	vm.close_input_port(text) or { panic(err.msg()) }
	assert file.is_opened
}

fn test_review_standard_alternating_binary_and_text_reads_keep_c_stdio_read_ahead_in_order() {
	$if windows {
		return
	}
	path := review_standard_path('A'.repeat(8193) + 'λ\x00Z')
	defer { os.rm(path) or {} }
	mut file := os.open_file(path, 'rb') or { panic(err.msg()) }
	defer { file.close() }
	mut vm := new()
	mut fixture_stream := vm.standard_stream(0)
	fixture_stream.file = file
	text := vm.current_input_port() or { panic(err.msg()) }
	binary := vm.standard_input_port() or { panic(err.msg()) }
	for index in 0 .. 8193 {
		if index % 2 == 0 {
			assert (vm.read_char(text) or { panic(err.msg()) }).as_character() or { panic(err.msg()) } == `A`
		} else {
			assert (vm.read_u8(binary) or { panic(err.msg()) }).whole() == 65
		}
	}
	assert (vm.read_char(text) or { panic(err.msg()) }).as_character() or { panic(err.msg()) } == `λ`
	assert (vm.read_u8(binary) or { panic(err.msg()) }).whole() == 0
	assert (vm.read_char(text) or { panic(err.msg()) }).as_character() or { panic(err.msg()) } == `Z`
	assert (vm.read_u8(binary) or { panic(err.msg()) }).tag == .eof
	vm.close_input_port(binary) or { panic(err.msg()) }
	vm.close_input_port(text) or { panic(err.msg()) }
}

fn test_review_standard_attachment_preserves_peeked_bom_and_closes_only_wrapper() {
	$if windows {
		return
	}
	path := review_standard_path('')
	os.write_bytes(path, [u8(0xff), 0xfe, 65, 0, 66, 0]) or { panic(err.msg()) }
	defer { os.rm(path) or {} }
	mut file := os.open_file(path, 'rb') or { panic(err.msg()) }
	defer { file.close() }
	mut vm := new()
	mut fixture_stream := vm.standard_stream(0)
	fixture_stream.file = file
	binary := vm.standard_input_port() or { panic(err.msg()) }
	assert (vm.peek_u8(binary) or { panic(err.msg()) }).whole() == 0xff
	options := transcoder_value(.utf16, .none, .raise)
	text := vm.transcoded_port(binary, options) or { panic(err.msg()) }
	assert binary.input_pointer().closed
	vm.close_input_port(binary) or { panic(err.msg()) }
	assert (vm.read_char(text) or { panic(err.msg()) }).as_character() or { panic(err.msg()) } == `A`
	vm.close_input_port(text) or { panic(err.msg()) }
	assert eqv(vm.port_transcoder(text) or { panic(err.msg()) }, options)
	next := vm.standard_input_port() or { panic(err.msg()) }
	assert (vm.read_u8(next) or { panic(err.msg()) }).whole() == 66
	assert (vm.read_u8(next) or { panic(err.msg()) }).whole() == 0
	vm.close_input_port(next) or { panic(err.msg()) }
	assert file.is_opened
}

fn test_review_standard_attachment_raised_decode_error_does_not_close_shared_file() {
	$if windows {
		return
	}
	path := review_standard_path('')
	os.write_bytes(path, [u8(255), 65]) or { panic(err.msg()) }
	defer { os.rm(path) or {} }
	mut file := os.open_file(path, 'rb') or { panic(err.msg()) }
	defer { file.close() }
	mut vm := new()
	mut fixture_stream := vm.standard_stream(0)
	fixture_stream.file = file
	text := vm.transcoded_port(vm.standard_input_port() or { panic(err.msg()) }, transcoder_value(.utf8, .none, .raise)) or { panic(err.msg()) }
	if _ := vm.read_char(text) {
		assert false
	}
	vm.close_input_port(text) or { panic(err.msg()) }
	next := vm.standard_input_port() or { panic(err.msg()) }
	assert (vm.read_u8(next) or { panic(err.msg()) }).whole() == 65
	vm.close_input_port(next) or { panic(err.msg()) }
	assert file.is_opened
}

fn test_review_standard_closing_default_wrapper_does_not_reopen_it_or_close_fresh_wrappers() {
	$if windows {
		return
	}
	path := review_standard_path('AB')
	defer { os.rm(path) or {} }
	mut file := os.open_file(path, 'rb') or { panic(err.msg()) }
	defer { file.close() }
	mut vm := new()
	mut fixture_stream := vm.standard_stream(0)
	fixture_stream.file = file
	text := vm.current_input_port() or { panic(err.msg()) }
	vm.close_input_port(text) or { panic(err.msg()) }
	assert eqv(vm.current_input_port() or { panic(err.msg()) }, text)
	assert text.input_pointer().closed
	a := vm.standard_input_port() or { panic(err.msg()) }
	assert (vm.read_u8(a) or { panic(err.msg()) }).whole() == 65
	vm.close_input_port(a) or { panic(err.msg()) }
	b := vm.standard_input_port() or { panic(err.msg()) }
	assert (vm.read_u8(b) or { panic(err.msg()) }).whole() == 66
	vm.close_input_port(b) or { panic(err.msg()) }
	assert file.is_opened
}

fn test_review_standard_cold_default_ports_survive_first_access_in_freed_borrowed_arena() {
	mut vm := new()
	mut defaults := [3]Value{}
	mut region := arena.new()
	region.push()
	defaults[0] = vm.current_input_port() or { panic(err.msg()) }
	defaults[1] = vm.current_output_port() or { panic(err.msg()) }
	defaults[2] = vm.current_error_port() or { panic(err.msg()) }
	assert !region.owns(defaults[0].input_pointer())
	assert !region.owns(defaults[1].output_pointer())
	assert !region.owns(defaults[2].output_pointer())
	a := vm.standard_input_port() or { panic(err.msg()) }
	b := vm.standard_output_port() or { panic(err.msg()) }
	c := vm.standard_error_port() or { panic(err.msg()) }
	assert region.owns(a.input_pointer()) && region.owns(b.output_pointer()) && region.owns(c.output_pointer())
	vm.close_input_port(a) or { panic(err.msg()) }
	vm.close_output_port(b) or { panic(err.msg()) }
	vm.close_output_port(c) or { panic(err.msg()) }
	region.pop()
	region.free()
	gc_collect()
	assert eqv(vm.current_input_port() or { panic(err.msg()) }, defaults[0])
	assert eqv(vm.current_output_port() or { panic(err.msg()) }, defaults[1])
	assert eqv(vm.current_error_port() or { panic(err.msg()) }, defaults[2])
	for port in defaults {
		assert !(vm.port_transcoder(port) or { panic(err.msg()) }).is_true()
	}
	next := vm.standard_input_port() or { panic(err.msg()) }
	vm.close_input_port(next) or { panic(err.msg()) }
}

fn test_review_standard_fresh_wrappers_first_in_borrowed_arena_do_not_publish_dead_default_state() {
	mut vm := new()
	for _ in 0 .. 3 {
		mut region := arena.new()
		region.push()
		a := vm.standard_input_port() or { panic(err.msg()) }
		b := vm.standard_output_port() or { panic(err.msg()) }
		c := vm.standard_error_port() or { panic(err.msg()) }
		vm.close_input_port(a) or { panic(err.msg()) }
		vm.close_output_port(b) or { panic(err.msg()) }
		vm.close_output_port(c) or { panic(err.msg()) }
		region.pop()
		region.free()
	}
	gc_collect()
	assert !(vm.current_input_port() or { panic(err.msg()) }).input_pointer().closed
	assert !(vm.current_output_port() or { panic(err.msg()) }).output_pointer().closed
	assert !(vm.current_error_port() or { panic(err.msg()) }).output_pointer().closed
	review_standard_clean(vm)
}

fn test_review_standard_selected_aliases_retain_all_pristine_common_and_constructor_identities() {
	mut vm := new()
	names := ['port?', 'input-port?', 'output-port?', 'binary-port?', 'textual-port?', 'close-port',
		'call-with-port', 'current-input-port', 'current-output-port', 'current-error-port',
		'eof-object', 'eof-object?', 'flush-output-port', 'standard-input-port', 'standard-output-port',
		'standard-error-port']
	mut original := []Value{}
	for name in names {
		original << vm.lookup(name) or { panic(err.msg()) }
		vm.define(name, integer(0)) or { panic(err.msg()) }
	}
	vm.eval('(import (prefix (vile io ports) v:) (prefix (rnrs io ports) r:))') or { panic(err.msg()) }
	for index, name in names {
		assert eqv(original[index], vm.lookup('v:' + name) or { panic(err.msg()) })
		assert eqv(original[index], vm.lookup('r:' + name) or { panic(err.msg()) })
	}
	assert review_standard_text(mut vm, '
 (define out (open-output-string))
 (parameterize ((r:current-output-port out))
  (let ((binary (v:standard-output-port)))
   (r:close-port binary)
   (display "kept")
   (list (eq? (v:current-output-port) out)
         (v:output-port? binary) (v:binary-port? binary))))') == '(#t #t #t)'
	assert review_standard_text(mut vm, '(get-output-string out)') == '"kept"'
	assert review_standard_text(mut vm, '(list (r:eof-object? (v:eof-object)) (r:port? (v:eof-object)))') == '(#t #f)'
	review_standard_clean(vm)
}

fn test_review_standard_parameters_and_rebound_public_names_do_not_change_process_constructors() {
	mut vm := new()
	input := vm.open_input_string('memory') or { panic(err.msg()) }
	output := vm.open_output_string() or { panic(err.msg()) }
	errors := vm.open_output_string() or { panic(err.msg()) }
	vm.set_input_port(input) or { panic(err.msg()) }
	vm.set_output_port(output) or { panic(err.msg()) }
	vm.set_error_port(errors) or { panic(err.msg()) }
	vm.eval('(define current-input-port 0) (define current-output-port 0) (define current-error-port 0)') or { panic(err.msg()) }
	a := vm.standard_input_port() or { panic(err.msg()) }
	b := vm.standard_output_port() or { panic(err.msg()) }
	c := vm.standard_error_port() or { panic(err.msg()) }
	assert !eqv(a, input) && !eqv(b, output) && !eqv(c, errors)
	vm.close_input_port(a) or { panic(err.msg()) }
	vm.close_output_port(b) or { panic(err.msg()) }
	vm.close_output_port(c) or { panic(err.msg()) }
	assert eqv(vm.current_input_port() or { panic(err.msg()) }, input)
	assert eqv(vm.current_output_port() or { panic(err.msg()) }, output)
	assert eqv(vm.current_error_port() or { panic(err.msg()) }, errors)
	assert (vm.read_char(input) or { panic(err.msg()) }).as_character() or { panic(err.msg()) } == `m`
	vm.close_input_port(input) or { panic(err.msg()) }
	vm.close_output_port(output) or { panic(err.msg()) }
	vm.close_output_port(errors) or { panic(err.msg()) }
}

fn test_review_standard_imported_call_with_port_continuations_close_wrapper_only_and_keep_multiple_values() {
	$if windows {
		return
	}
	path := review_standard_path('AB')
	defer { os.rm(path) or {} }
	mut file := os.open_file(path, 'rb') or { panic(err.msg()) }
	defer { file.close() }
	mut vm := new()
	mut fixture_stream := vm.standard_stream(0)
	fixture_stream.file = file
	port := vm.standard_input_port() or { panic(err.msg()) }
	vm.define('held', port) or { panic(err.msg()) }
	assert review_standard_text(mut vm, '
 (import (prefix (rnrs io ports) io:))
 (define saved #f)
 (call/cc (lambda (escape)
  (io:call-with-port held
   (lambda (p)
    (get-u8 p)
    (call/cc (lambda (k) (set! saved k) (escape 17)))))))') == '17'
	assert !port.input_pointer().closed
	first := vm.eval('(saved)') or { panic(err.msg()) }
	assert first.as_values().len == 0
	assert port.input_pointer().closed && file.is_opened
	gc_collect()
	second := (vm.eval('(saved 7 8)') or { panic(err.msg()) }).as_values()
	assert second.len == 2 && second[0].whole() == 7 && second[1].whole() == 8
	next := vm.standard_input_port() or { panic(err.msg()) }
	assert (vm.read_u8(next) or { panic(err.msg()) }).whole() == 66
	vm.close_input_port(next) or { panic(err.msg()) }
	review_standard_clean(vm)
}

fn test_review_standard_imported_call_with_port_error_closes_wrapper_but_keeps_source_available() {
	$if windows {
		return
	}
	path := review_standard_path('AB')
	defer { os.rm(path) or {} }
	mut file := os.open_file(path, 'rb') or { panic(err.msg()) }
	defer { file.close() }
	mut vm := new()
	mut fixture_stream := vm.standard_stream(0)
	fixture_stream.file = file
	port := vm.standard_input_port() or { panic(err.msg()) }
	vm.define('held', port) or { panic(err.msg()) }
	vm.eval('(import (prefix (vile io ports) io:))') or { panic(err.msg()) }
	if _ := vm.eval('(io:call-with-port held (lambda (p) (get-u8 p) (car 0)))') {
		assert false
	}
	assert port.input_pointer().closed && file.is_opened
	next := vm.standard_input_port() or { panic(err.msg()) }
	assert (vm.read_u8(next) or { panic(err.msg()) }).whole() == 66
	vm.close_input_port(next) or { panic(err.msg()) }
	review_standard_clean(vm)
}

fn test_review_standard_native_arity_uninitialized_vm_foreign_close_and_wrong_direction_errors() {
	mut vm := new()
	mut foreign := new()
	for name in ['standard-input-port', 'standard-output-port', 'standard-error-port'] {
		procedure := vm.lookup(name) or { panic(err.msg()) }
		if _ := vm.call(procedure, [integer(1)]) {
			assert false
		}
		if _ := vm.call(procedure, [integer(1), integer(2)]) {
			assert false
		}
	}
	mut empty := VM{}
	if _ := empty.standard_input_port() {
		assert false
	}
	if _ := empty.standard_output_port() {
		assert false
	}
	if _ := empty.standard_error_port() {
		assert false
	}
	input := vm.standard_input_port() or { panic(err.msg()) }
	output := vm.standard_output_port() or { panic(err.msg()) }
	mut rejected := false
	foreign.close_input_port(input) or { rejected = true }
	assert rejected && !input.input_pointer().closed
	if _ := vm.read_u8(output) {
		assert false
	}
	rejected = false
	vm.write_u8(input, 0) or { rejected = true }
	assert rejected
	vm.close_input_port(input) or { panic(err.msg()) }
	vm.close_output_port(output) or { panic(err.msg()) }
	review_standard_clean(vm)
}
