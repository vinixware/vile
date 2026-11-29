module scheme

import os

enum CombinedFileDirection {
	idle
	input
	output
}

// Both endpoint interfaces retain this same base object. The actual stream
// remains a separate GC object so the existing descriptor finalizer applies;
// a stream embedded in another allocation would fail GC_base's ownership test.
// Typed raw facets can later move into transcoder adapters without retaining
// a closed binary facade. The input currently points at its owner's base.
@[heap]
struct CombinedFileState {
	stream   &PortFileStream
	seekable bool
mut:
	input     &InputPort  = unsafe { nil }
	output    &OutputPort = unsafe { nil }
	direction CombinedFileDirection
}

fn combined_file_resource(value Value) &CombinedFileState {
	if value.tag != .input_output_port { return unsafe { nil } }
	input := value.input_pointer()
	if input.source is CombinedFileState { return input.source }
	output := value.output_pointer()
	if output.sink is CombinedFileState { return output.sink }
	return unsafe { nil }
}

fn file_open_selected_combined(mut vm VM, args []Value) !Value {
	check_arity('open-file-input/output-port', args.len, 1, 4)!
	return vm.open_file_input_output_port(args[0].as_string()!, file_port_options(args)!)
}

pub fn (mut vm VM) open_file_input_output_port(path string, options FilePortOptions) !Value {
	vm.ready()!
	checked_file_port_options(path, options)!
	mask := u8(if options.no_create { 1 } else { 0 }) | u8(if options.no_fail { 2 } else { 0 }) | u8(if options.no_truncate {
		4
	} else {
		0
	})
	mut reservation := vm.reserve_file_resource()!
	defer { reservation.rollback() }
	mut stream := &PortFileStream{ raw: true, descriptor_only: true, buffer_mode: options.buffer_mode }
	reservation.attach(mut stream)
	fd := file_open_descriptor(path, mask, true)!
	stream.file = os.File{ fd: fd, is_opened: true }
	register_port_file(stream)
	mut file := &CombinedFileState{ stream: stream, seekable: file_has_position(fd) }
	result := vm.input_output_port(file, file,
		binary:    true
		read_size: if options.buffer_mode == .none { 1 } else { 4096 }
	)!
	mut input := result.input_pointer()
	mut output := result.output_pointer()
	file.input = input
	file.output = output
	input.file = &stream.file
	input.stream = stream
	output.file = &stream.file
	output.stream = stream
	output.buffer_mode = options.buffer_mode
	value := maybe_transcode(mut vm, result, options.transcoder)!
	reservation.commit()
	return value
}

fn (mut file CombinedFileState) before_read() ! {
	// Seekable files share one cursor, so pending TX must be committed first.
	// Nonseekable RX is independent: reading, especially read_ready, must
	// not block while flushing unrelated TX. Callers explicitly flush it.
	if file.seekable && file.direction == .output { file.stream.flush_pending()! }
	file.direction = .input
}

fn (file &CombinedFileState) rewind_unread() ! {
	input := file.input
	unread := input.buffer.len - input.position
	if unread > 0 { file_port_position(file.stream.file.fd, -i64(unread), true)! }
}

fn (file &CombinedFileState) invalidate_input() {
	mut input := file.input
	unsafe { input.buffer.len = 0 }
	input.position = 0
	input.mark = -1
	input.ended = false
}

fn (mut file CombinedFileState) before_write() ! {
	if file.seekable {
		if file.direction == .input { file.rewind_unread()! }
		file.invalidate_input()
	}
	// Nonseekable duplex streams retain buffered RX across independent TX.
	file.direction = .output
}

fn (mut file CombinedFileState) read(mut bytes []u8) !int {
	file.before_read()!
	return file.stream.read(mut bytes)
}

fn (mut file CombinedFileState) read_ready(mut bytes []u8) !int {
	file.before_read()!
	return file.stream.read_ready(mut bytes)
}

fn (mut file CombinedFileState) write(bytes []u8) !int {
	file.before_write()!
	return file.stream.write(bytes)
}

fn (mut file CombinedFileState) flush() ! {
	file.stream.flush_pending()!
}

fn (file &CombinedFileState) position() !i64 {
	if !file.seekable { return failure('combined file does not support positions') }
	if !file.stream.file.is_opened { return failure('combined file is closed') }
	raw := file_port_position(file.stream.file.fd, 0, true)!
	if file.direction == .input {
		input := file.input
		unread := input.buffer.len - input.position
		if raw < unread { return failure('source position precedes buffered input') }
		return raw - unread
	}
	pending := file.stream.pending.len
	if raw > max_i64 - pending { return failure('output position exceeds supported range') }
	return raw + pending
}

fn (mut file CombinedFileState) seek(offset i64) ! {
	if !file.seekable { return failure('combined file does not support setting positions') }
	if !file.stream.file.is_opened { return failure('combined file is closed') }
	file.stream.flush_pending()!
	file_port_position(file.stream.file.fd, offset, false)!
	file.invalidate_input()
	file.direction = .idle
}

fn (mut file CombinedFileState) close_half(input bool) ! {
	if file.input.closed && file.output.closed {
		file.stream.close()!
		return
	}
	if input {
		if file.seekable && file.direction == .input {
			file.rewind_unread()!
			file.direction = .idle
		}
	} else {
		file.stream.flush_pending()!
	}
}

fn (file &CombinedFileState) close_all() ! {
	mut input := file.input
	mut output := file.output
	input.closed = true
	output.closed = true
	defer {
		input.buffer = []u8{}
		input.source = &closed_port
		output.sink = &closed_port
	}
	// No cursor rewind is needed when neither direction will survive.
	file.stream.close()!
}
