module scheme

import os

fn (mut stream PortFileStream) flush() ! {
	if stream.raw { stream.flush_pending()! } else { flush_standard_output(stream.file.fd)! }
}

// Owned files use descriptor reads, so a pipe can return a short available
// chunk without waiting to fill a C stdio request. Only owned output files use
// the private buffer; borrowed standard streams keep sharing C stdio state.
fn (mut stream PortFileStream) flush_pending() ! {
	mut offset := 0
	for offset < stream.pending.len {
		count := file_write_bytes(stream.file.fd, unsafe { stream.pending[offset..] }) or {
			// A later retry must not duplicate a prefix already written.
			if offset > 0 {
				remaining := stream.pending.len - offset
				unsafe { vmemmove(stream.pending.data, &u8(stream.pending.data) + offset, remaining) }
				unsafe { stream.pending.len = remaining }
			}
			return err
		}
		offset += count
	}
	unsafe { stream.pending.len = 0 }
}

fn (mut stream PortFileStream) close() ! {
	if !stream.file.is_opened {
		stream.release_file_resource()
		return
	}
	defer {
		stream.pending = []u8{}
		stream.release_file_resource()
	}
	if stream.raw {
		stream.flush_pending() or {
			// Preserve the flush error, while still releasing the descriptor.
			stream.close_resource() or {}
			return err
		}
	}
	stream.close_resource()!
}

fn (mut stream PortFileStream) close_resource() ! {
	if stream.descriptor_only {
		stream.file.is_opened = false
		file_close_descriptor(stream.file.fd)!
	} else {
		stream.file.close()
	}
}

pub fn (mut vm VM) open_input_file(path string) !Value {
	vm.ready()!
	if path.contains('\x00') { return failure('file name contains NUL') }
	mut reservation := vm.reserve_file_resource()!
	defer { reservation.rollback() }
	mut stream := &PortFileStream{ raw: true }
	reservation.attach(mut stream)
	stream.file = os.open_file(path, 'rb')!
	register_port_file(stream)
	value := vm.input_port(stream)!
	mut port := value.input_pointer()
	port.file = &stream.file
	port.stream = stream
	port.owns_file = true
	reservation.commit()
	return value
}

pub fn (mut vm VM) open_output_file(path string) !Value {
	vm.ready()!
	if path.contains('\x00') { return failure('file name contains NUL') }
	mut reservation := vm.reserve_file_resource()!
	defer { reservation.rollback() }
	mut stream := &PortFileStream{ raw: true }
	reservation.attach(mut stream)
	stream.file = os.open_file(path, 'wb')!
	register_port_file(stream)
	value := vm.output_port(stream)!
	mut port := value.output_pointer()
	port.file = &stream.file
	port.stream = stream
	port.owns_file = true
	port.buffer_mode = .block
	reservation.commit()
	return value
}

fn port_open_input(mut vm VM, args []Value) !Value {
	check_arity('open-input-file', args.len, 1, 1)!
	return vm.open_input_file(args[0].as_string()!)
}

fn port_open_output(mut vm VM, args []Value) !Value {
	check_arity('open-output-file', args.len, 1, 1)!
	return vm.open_output_file(args[0].as_string()!)
}
