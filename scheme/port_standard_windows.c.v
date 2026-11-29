module scheme

import os

#include "@VMODROOT/scheme/port_standard.h"

$if windows {
	fn C.vile_binary_standard_duplicate(int) int
	fn C.vile_binary_standard_read(voidptr, u32) int

	struct WindowsBinaryStandardInput {}

	fn (_ &WindowsBinaryStandardInput) read(mut bytes []u8) !int {
		count := C.vile_binary_standard_read(bytes.data, u32(int_min(bytes.len, max_i32)))
		if count < 0 { return error_with_code('standard input failed (errno ${-count})', -count) }
		return count
	}

	fn (mut vm VM) windows_standard_input() !Value {
		value := vm.input_port(&WindowsBinaryStandardInput{}, binary: true, read_size: 1)!
		value.input_pointer().file_backed = true
		return value
	}

	fn (mut vm VM) windows_standard_output(index int) !Value {
		mut reservation := vm.reserve_file_resource()!
		defer { reservation.rollback() }
		mut stream := &PortFileStream{ raw: true, descriptor_only: true, buffer_mode: .none }
		reservation.attach(mut stream)
		fd := C.vile_binary_standard_duplicate(index)
		if fd < 0 { return error_with_code('standard port duplicate failed (errno ${-fd})', -fd) }
		stream.file = os.File{fd: fd, is_opened: true}
		register_port_file(stream)
		value := vm.output_port(&WindowsBinaryStandardOutput{ stream: stream, standard: index },
			binary: true
		)!
		mut port := value.output_pointer()
		port.file_backed = true
		port.file = &stream.file
		port.stream = stream
		port.owns_file = true
		reservation.commit()
		return value
	}

	struct WindowsBinaryStandardOutput {
		standard int
	mut:
		stream &PortFileStream
	}

	fn (mut sink WindowsBinaryStandardOutput) write(bytes []u8) !int {
		// Drain earlier text output before bypassing C stdio through the binary
		// duplicate. A failed drain has accepted none of this new byte slice.
		flush_standard_output(sink.standard)!
		return sink.stream.write(bytes)
	}

	fn (mut sink WindowsBinaryStandardOutput) flush() ! {
		flush_standard_output(sink.standard)!
		sink.stream.flush()!
	}
}
