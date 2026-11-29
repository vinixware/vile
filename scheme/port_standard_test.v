module scheme

import arena
import os
import rand

fn standard_test_text(mut vm VM, source string) string {
	return write(vm.eval(source) or { panic(err.msg()) }) or { panic(err.msg()) }
}

fn test_standard_constructors_return_fresh_binary_ports_with_independent_close_state() {
	mut vm := new()
	a := vm.standard_input_port() or { panic(err.msg()) }
	b := vm.standard_input_port() or { panic(err.msg()) }
	x := vm.standard_output_port() or { panic(err.msg()) }
	y := vm.standard_output_port() or { panic(err.msg()) }
	e := vm.standard_error_port() or { panic(err.msg()) }
	f := vm.standard_error_port() or { panic(err.msg()) }
	assert !eqv(a, b) && !eqv(x, y) && !eqv(e, f)
	assert a.input_pointer().binary && x.output_pointer().binary && e.output_pointer().binary
	assert !(vm.port_transcoder(a) or { panic(err.msg()) }).is_true()
	vm.close_input_port(a) or { panic(err.msg()) }
	vm.close_output_port(x) or { panic(err.msg()) }
	vm.close_output_port(e) or { panic(err.msg()) }
	assert !b.input_pointer().closed && !y.output_pointer().closed && !f.output_pointer().closed
	vm.close_input_port(b) or { panic(err.msg()) }
	vm.close_output_port(y) or { panic(err.msg()) }
	vm.close_output_port(f) or { panic(err.msg()) }
}

fn test_standard_constructors_ignore_current_parameter_bindings_and_name_rebindings() {
	mut vm := new()
	assert standard_test_text(mut vm, '(define input (open-input-string "memory"))
	 (define output (open-output-string)) (define errors (open-output-string))
	 (parameterize ((current-input-port input) (current-output-port output) (current-error-port errors))
	   (let ((a (standard-input-port)) (b (standard-output-port)) (c (standard-error-port)))
	     (close-port a) (close-port b) (close-port c)
	     (list (eq? (current-input-port) input) (eq? (current-output-port) output)
	           (eq? (current-error-port) errors) (input-port-open? input) (output-port-open? output))))') == '(#t #t #t #t #t)'
	vm.eval('(define current-input-port 0) (define current-output-port 0) (define current-error-port 0)') or { panic(err.msg()) }
	port := vm.standard_output_port() or { panic(err.msg()) }
	assert port.output_pointer().binary
	vm.close_output_port(port) or { panic(err.msg()) }
}

fn test_standard_mixed_text_and_binary_reads_share_c_stdio_read_ahead() {
	$if windows {
		return
	}
	path := os.join_path(os.vtmp_dir(), 'vile-standard-' + rand.ulid())
	os.write_file(path, 'AλBCD\x00Z') or { panic(err.msg()) }
	defer { os.rm(path) or {} }
	mut file := os.open_file(path, 'rb') or { panic(err.msg()) }
	defer { file.close() }
	mut vm := new()
	// Substitute a real FILE stream without redirecting the test runner's fd0.
	mut standard := vm.standard_stream(0)
	standard.file = file
	text := vm.current_input_port() or { panic(err.msg()) }
	a := vm.standard_input_port() or { panic(err.msg()) }
	b := vm.standard_input_port() or { panic(err.msg()) }
	assert (vm.read_char(text) or { panic(err.msg()) }).whole() == `A`
	assert (vm.read_u8(a) or { panic(err.msg()) }).whole() == 0xce
	assert (vm.read_u8(b) or { panic(err.msg()) }).whole() == 0xbb
	assert (vm.read_char(text) or { panic(err.msg()) }).whole() == `B`
	vm.close_input_port(a) or { panic(err.msg()) }
	c := vm.standard_input_port() or { panic(err.msg()) }
	assert (vm.read_u8(c) or { panic(err.msg()) }).whole() == `C`
	assert (vm.read_u8(b) or { panic(err.msg()) }).whole() == `D`
	assert (vm.read_u8(c) or { panic(err.msg()) }).whole() == 0
	assert (vm.read_u8(b) or { panic(err.msg()) }).whole() == `Z`
	assert (vm.read_u8(c) or { panic(err.msg()) }).tag == .eof
	vm.close_input_port(b) or { panic(err.msg()) }
	vm.close_input_port(c) or { panic(err.msg()) }
	vm.close_input_port(text) or { panic(err.msg()) }
	assert file.is_opened
}

fn test_standard_peek_belongs_to_one_wrapper_and_attachment_does_not_close_process_stream() {
	$if windows {
		return
	}
	path := os.join_path(os.vtmp_dir(), 'vile-standard-peek-' + rand.ulid())
	os.write_file(path, 'ABCλZ') or { panic(err.msg()) }
	defer { os.rm(path) or {} }
	mut file := os.open_file(path, 'rb') or { panic(err.msg()) }
	defer { file.close() }
	mut vm := new()
	mut standard := vm.standard_stream(0)
	standard.file = file
	a := vm.standard_input_port() or { panic(err.msg()) }
	b := vm.standard_input_port() or { panic(err.msg()) }
	assert (vm.peek_u8(a) or { panic(err.msg()) }).whole() == `A`
	assert (vm.read_u8(b) or { panic(err.msg()) }).whole() == `B`
	assert (vm.read_u8(a) or { panic(err.msg()) }).whole() == `A`
	assert (vm.read_u8(b) or { panic(err.msg()) }).whole() == `C`
	vm.close_input_port(a) or { panic(err.msg()) }
	vm.close_input_port(b) or { panic(err.msg()) }
	raw := vm.standard_input_port() or { panic(err.msg()) }
	text := vm.transcoded_port(raw, transcoder_value(.utf8, .none, .raise)) or { panic(err.msg()) }
	assert (vm.read_char(text) or { panic(err.msg()) }).whole() == `λ`
	vm.close_input_port(text) or { panic(err.msg()) }
	next := vm.standard_input_port() or { panic(err.msg()) }
	assert (vm.read_u8(next) or { panic(err.msg()) }).whole() == `Z`
	vm.close_input_port(next) or { panic(err.msg()) }
	assert file.is_opened
}

fn test_standard_cold_construction_and_close_do_not_cache_a_borrowed_arena() {
	mut vm := new()
	for _ in 0 .. 3 {
		mut region := arena.new()
		region.push()
		input := vm.standard_input_port() or { panic(err.msg()) }
		output := vm.standard_output_port() or { panic(err.msg()) }
		errors := vm.standard_error_port() or { panic(err.msg()) }
		assert region.owns(input.input_pointer()) && region.owns(output.output_pointer())
		vm.close_input_port(input) or { panic(err.msg()) }
		vm.close_output_port(output) or { panic(err.msg()) }
		vm.close_output_port(errors) or { panic(err.msg()) }
		region.pop()
		region.free()
	}
	default_output := vm.current_output_port() or { panic(err.msg()) }
	assert !default_output.output_pointer().closed
	assert !default_output.output_pointer().binary
}

fn test_selected_ports_common_exports_retain_pristine_identities_and_current_locations() {
	mut vm := new()
	vm.eval('(define saved-port? port?) (define port? 0) (define call-with-port 0)
	 (import (prefix (rnrs io ports) io:))') or { panic(err.msg()) }
	assert standard_test_text(mut vm, '(list (eq? saved-port? io:port?)
	 (io:port? (open-output-string)) (io:textual-port? (open-input-string ""))
	 (io:binary-port? (open-output-bytevector)) (io:eof-object? (io:eof-object))
	 (eq? (current-output-port) (io:current-output-port)))') == '(#t #t #t #t #t #t)'
	assert standard_test_text(mut vm, '(define p (open-output-string))
	 (call-with-values (lambda () (io:call-with-port p (lambda (q) (put-string q "kept") (values 1 2))))
	   (lambda (a b) (list a b (output-port-open? p) (get-output-string p))))') == '(1 2 #f "kept")'
}

fn test_selected_common_exports_work_in_vile_syntax_and_constructor_arities_are_checked() {
	mut vm := new()
	assert write(vm.eval_alt('import(prefix((rnrs,io,ports),io:))
	 p := io:open-string-input-port("x")
	 [io:port?(p),io:input-port?(p),io:port-eof?(p)]') or { panic(err.msg()) }) or { panic(err.msg()) } == '#(#t #t #f)'
	for source in ['(standard-input-port 1)', '(standard-output-port 1)', '(standard-error-port 1)',
		'(standard-input-port 1 2)'] {
		if _ := vm.eval(source) {
			assert false, source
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
}
