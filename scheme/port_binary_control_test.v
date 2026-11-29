module scheme

import os
import time

fn binary_control_eval(mut vm VM, source string) Value {
	return vm.eval(source) or { panic('${source}: ${err}') }
}

@[heap]
struct BinaryReadyReader {
mut:
	bytes    []u8
	position int
	ended    bool
	calls    int
	invalid  int
}

fn (mut source BinaryReadyReader) read(mut _bytes []u8) !int {
	return failure('unexpected blocking read')
}

fn (mut source BinaryReadyReader) read_ready(mut bytes []u8) !int {
	source.calls++
	if source.invalid != 0 { return source.invalid }
	if source.position == source.bytes.len { return if source.ended { 0 } else { -1 } }
	count := int_min(bytes.len, source.bytes.len - source.position)
	copy(mut bytes[..count], source.bytes[source.position..source.position + count])
	source.position += count
	return count
}

fn test_u8_ready_handles_partial_and_invalid_utf8_as_bytes_without_blocking() {
	mut vm := new()
	mut source := &BinaryReadyReader{}
	port := vm.input_port(source, binary: true, read_size: 8) or { panic(err) }
	assert !(vm.u8_ready(port) or { panic(err) })
	for byte in [u8(0xf0), 0xff, 0x80, 0] {
		source.bytes << byte
		assert vm.u8_ready(port) or { panic(err) }
		calls := source.calls
		assert vm.u8_ready(port) or { panic(err) }
		assert source.calls == calls
		assert vm.peek_u8(port) or { panic(err) }.whole() == byte
		assert vm.read_u8(port) or { panic(err) }.whole() == byte
		assert !(vm.u8_ready(port) or { panic(err) })
	}
	for invalid in [-2, 9] {
		source.invalid = invalid
		if _ := vm.u8_ready(port) {
			assert false
		}
		assert !port.input_pointer().busy
		assert port.input_pointer().position == port.input_pointer().buffer.len
	}
	source.invalid = 0
	source.ended = true
	assert vm.u8_ready(port) or { panic(err) }
	assert vm.read_u8(port) or { panic(err) }.tag == .eof
}

fn test_binary_defaults_parameters_reentry_multiple_values_and_frontend_calls() {
	mut vm := new()
	base := vm.open_output_string() or { panic(err) }
	vm.set_output_port(base) or { panic(err) }
	binary_control_eval(mut vm, '(define input (open-input-bytevector (bytevector 20 22)))
	 (define out (open-output-bytevector)) (define dest (make-bytevector 2))
	 (parameterize ((current-input-port input) (current-output-port out))
	  (write-u8 (+ (read-u8) (peek-u8))) (read-bytevector! dest) (write-bytevector dest))')
	assert binary_control_eval(mut vm, '(get-output-bytevector out)').bytevector_items() or { panic(err) } == [
		u8(42),
		22,
		0,
	]
	assert eqv(vm.current_output_port() or { panic(err) }, base)
	assert vm.eval_alt('utf8->string(call-with-port(open-output-bytevector(),fn(p){write-bytevector(string->utf8("λ😀"),p)\nget-output-bytevector(p)}))') or { panic(err) }.text() == 'λ😀'
	assert binary_control_eval(mut vm, '(call-with-values
	 (lambda () (call-with-port (open-output-bytevector) (lambda (p) (values 20 22)))) +)').whole() == 42
	vm.register('host-binary', fn (mut vm VM, _args []Value) !Value {
		if !vm.current_output_port()!.output_pointer().binary {
			return failure('lost binary parameter')
		}
		return vm.eval('(write-u8 255)')
	}) or { panic(err) }
	binary_control_eval(mut vm, '(parameterize ((current-output-port out)) (host-binary))')
	assert binary_control_eval(mut vm, '(get-output-bytevector out)').bytevector_items() or { panic(err) } == [
		u8(42),
		22,
		0,
		255,
	]
	for code in ['(begin\n (read-u8))', '(begin\n (write-u8 256 (open-output-bytevector)))'] {
		if _ := vm.eval(code) {
			assert false
		} else {
			assert err is EvalError
			if err is EvalError {
				assert err.line == 2
			}
		}
	}
	assert vm.active.len == 0
}

fn test_binary_file_roundtrip_flush_large_buffers_and_textual_separation() {
	root := os.join_path(os.temp_dir(), 'vile-binary-${os.getpid()}-${time.sys_mono_now()}')
	os.mkdir_all(root) or { panic(err) }
	defer { os.rmdir_all(root) or {} }
	path := os.join_path(root, 'bytes')
	mut vm := new()
	for count in [0, 1, 4095, 4096, 4097, 65537] {
		bytes := []u8{len: count, init: u8(index)}
		out := vm.open_binary_output_file(path) or { panic(err) }
		vm.write_bytevector(out, bytevector(bytes), 0, count) or { panic(err) }
		vm.flush_output_port(out) or { panic(err) }
		assert os.read_bytes(path) or { panic(err) } == bytes
		assert !out.output_pointer().closed
		vm.close_output_port(out) or { panic(err) }
		input := vm.open_binary_input_file(path) or { panic(err) }
		vm.define('in', input) or { panic(err) }
		assert binary_control_eval(mut vm, '(binary-port? in)').is_true()
		if _ := vm.read_char(input) {
			assert false
		}
		read := vm.read_bytevector(input, count + 1) or { panic(err) }
		if count == 0 {
			assert read.tag == .eof
		} else {
			assert read.bytevector_items() or { panic(err) } == bytes
		}
		assert vm.read_u8(input) or { panic(err) }.tag == .eof
		vm.close_input_port(input) or { panic(err) }
	}
	vm.define('path', string_value(path)) or { panic(err) }
	binary_control_eval(mut vm, '(call-with-port (open-binary-output-file path)
	 (lambda (p) (write-bytevector (bytevector 0 255 128) p)))')
	assert binary_control_eval(mut vm, '(call-with-port (open-binary-input-file path)
	 (lambda (p) (read-bytevector 3 p)))').bytevector_items() or { panic(err) } == [
		u8(0),
		255,
		128,
	]
	assert isnil(vm.ports.bindings)
	$if linux {
		if os.exists('/dev/full') {
			out := vm.open_binary_output_file('/dev/full') or { panic(err) }
			vm.write_u8(out, 1) or { panic(err) }
			if _ := vm.flush_output_port(out) {
				assert false
			}
			assert !out.output_pointer().busy
			if _ := vm.close_output_port(out) {
			} else {
				assert out.output_pointer().closed
			}
			assert !out.output_pointer().file.is_opened
		}
	}
}

fn test_call_with_binary_port_continuation_escape_and_closed_reentry() {
	mut vm := new()
	assert binary_control_eval(mut vm, '(define saved #f) (define out (open-output-bytevector))
	 (call/cc (lambda (exit) (call-with-port out (lambda (p)
	 (write-u8 1 p) (call/cc (lambda (k) (set! saved k) (exit 10))) (write-u8 2 p) 42))))').whole() == 10
	assert binary_control_eval(mut vm, '(output-port-open? out)').is_true()
	gc_collect()
	assert vm.call(vm.lookup('saved') or { panic(err) }, [integer(0)]) or { panic(err) }.whole() == 42
	assert !binary_control_eval(mut vm, '(output-port-open? out)').is_true()
	assert binary_control_eval(mut vm, '(get-output-bytevector out)').bytevector_items() or { panic(err) } == [
		u8(1),
		2,
	]
	if _ := vm.call(vm.lookup('saved') or { panic(err) }, [integer(0)]) {
		assert false
	} else {
		assert err.msg().contains('closed')
	}
	assert isnil(vm.ports.bindings)
}

@[heap]
struct JumpingBinaryReader {
	vm &VM
mut:
	port    Value
	jump    bool = true
	reenter bool
}

fn (mut source JumpingBinaryReader) read(mut bytes []u8) !int {
	if source.reenter { source.vm.read_u8(source.port)! }
	if source.jump { source.vm.eval('(escape 42)')! }
	bytes[0] = 7
	return 1
}

fn test_direct_binary_reads_keep_guards_and_destination_safe_during_native_transfers() {
	mut vm := new()
	mut source := &JumpingBinaryReader{ vm: vm }
	port := vm.input_port(source, binary: true) or { panic(err) }
	source.port = port
	vm.define('input', port) or { panic(err) }
	binary_control_eval(mut vm, '(define dest (make-bytevector 2))')
	assert binary_control_eval(mut vm, '(define escape #f)
	 (call/cc (lambda (k) (set! escape k) (read-bytevector! dest input) 0))').whole() == 42
	assert !port.input_pointer().busy
	assert binary_control_eval(mut vm, 'dest').bytevector_items() or { panic(err) } == [
		u8(0),
		0,
	]
	source.jump = false
	source.reenter = true
	if _ := vm.eval('(read-bytevector! dest input)') {
		assert false
	} else {
		assert err.msg().contains('already active')
	}
	assert !port.input_pointer().busy
	source.reenter = false
	assert binary_control_eval(mut vm, '(read-bytevector! dest input)').whole() == 2
	assert binary_control_eval(mut vm, 'dest').bytevector_items() or { panic(err) } == [
		u8(7),
		7,
	]
}
