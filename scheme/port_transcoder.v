module scheme

// Only attached transcoders implement this private ownership transfer hook.
// Ordinary borrowed host Readers/Writers retain their existing close policy.
interface TranscodedResourceCloser {
mut:
	close_original() !
}

fn transcoder_attach(mut vm VM, args []Value) !Value {
	check_arity('transcoded-port', args.len, 2, 2)!
	return vm.transcoded_port(args[0], args[1])
}

fn transcoder_port_options(mut vm VM, args []Value) !Value {
	check_arity('port-transcoder', args.len, 1, 1)!
	return vm.port_transcoder(args[0])
}

// A byte of immutable options keeps metadata available after close without
// retaining a codec wrapper, VM, stream, or source graph for an accessor.
pub fn (mut vm VM) port_transcoder(value Value) !Value {
	vm.ready()!
	code := if value.tag in [.input_port, .input_output_port] {
		vm.input_owner(value)!.transcoder_code
	} else {
		vm.output_owner(value)!.transcoder_code
	}
	if code == 0 { return boolean(false) }
	return Value{ tag: .transcoder, bits: ValueBits{ whole: i64(code) - 1 } }
}

// Resource state moves into the adapter; closed aliases cannot keep files or
// reader buffers alive. Memory-output aliases retain their existing snapshot
// association. Array headers move, but the byte storage is never copied here.
pub fn (mut vm VM) transcoded_port(value Value, options Value) !Value {
	vm.ready()!
	codec, eol, mode := options.as_transcoder()!
	code := u8(options.whole() + 1)
	if value.tag == .input_output_port {
		return vm.attach_combined_transcoder(value, codec, eol, mode, code)
	}
	if value.tag == .input_port {
		mut original := vm.checked_binary_input(value)!
		if !isnil(custom_input_resource(value)) {
			return vm.attach_custom_input(value, codec, eol, mode, code)
		}
		adapter := &TranscodedInput{
			raw:    InputPort{ ...original, buffer: unsafe { original.buffer } }
			cursor: TranscoderDecoder{ eol: eol, mode: mode, decoder: CodecDecoder{ codec: codec } }
		}
		result := vm.input_port(adapter,
			read_size: original.read_size
			fold_case: !original.no_fold
		)!
		result.input_pointer().transcoder_code = code
		result.input_pointer().file_backed = original.file_backed
		original.closed = true
		original.owns_file = false
		original.file = unsafe { nil }
		original.stream = unsafe { nil }
		original.source = &closed_port
		original.buffer = []u8{}
		original.location = unsafe { nil }
		return result
	}
	mut original := vm.checked_binary_output(value)!
	if !isnil(custom_output_resource(value)) {
		return vm.attach_custom_output(value, codec, eol, mode, code)
	}
	adapter := &TranscodedOutput{
		raw:   OutputPort{ ...original }
		codec: codec
		eol:   eol
		mode:  mode
	}
	result := vm.output_port(adapter)!
	result.output_pointer().transcoder_code = code
	result.output_pointer().file_backed = original.file_backed
	result.output_pointer().buffer_mode = original.buffer_mode
	original.closed = true
	original.owns_file = false
	original.file = unsafe { nil }
	original.stream = unsafe { nil }
	original.sink = &closed_port
	return result
}
