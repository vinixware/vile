module scheme

// Both endpoints share the existing resumable resource, not a synchronous
// Reader/Writer bridge. No callback runs during ownership transfer.
fn (mut vm VM) attach_custom_combined(value Value, codec CodecKind, eol EolStyle, mode ErrorHandlingMode, code u8) !Value {
	mut original_input := value.input_pointer()
	mut original_output := value.output_pointer()
	mut resource := custom_port_resource(value)
	mut source := &CustomTranscodedInput{
		resource: resource
		raw:      InputPort{ ...original_input, buffer: unsafe { original_input.buffer } }
		cursor:   TranscoderDecoder{ eol: eol, mode: mode, decoder: CodecDecoder{ codec: codec } }
	}
	if original_input.closed {
		source.raw.position = 0
		source.raw.mark = -1
		source.raw.ended = false
	}
	sink := &CustomTranscodedOutput{ resource: resource, raw: OutputPort{ ...original_output }, codec: codec, eol: eol, mode: mode }
	result := vm.input_output_port(source, sink,
		read_size: original_input.read_size
		fold_case: !original_input.no_fold
	)!
	mut input := result.input_pointer()
	mut output := result.output_pointer()
	input.transcoder_code = code
	output.transcoder_code = code
	input.closed = original_input.closed
	output.closed = original_output.closed
	output.buffer_mode = original_output.buffer_mode
	resource.input_adapter = source
	resource.output_adapter = sink
	resource.duplex = unsafe { &InputOutputPort(result.pointer()) }
	initialize_custom_attached_position(mut source)!
	original_input.closed = true
	original_input.owns_file = false
	original_input.file = unsafe { nil }
	original_input.stream = unsafe { nil }
	original_input.source = &closed_port
	original_input.buffer = []u8{}
	original_input.location = unsafe { nil }
	original_output.closed = true
	original_output.owns_file = false
	original_output.file = unsafe { nil }
	original_output.stream = unsafe { nil }
	original_output.sink = &closed_port
	if input.closed { input.source = &closed_port }
	if output.closed { output.sink = &closed_port }
	return result
}

// Closing RX can release its high-water decoded and callback buffers while TX
// stays open. Read-continuation reentry checks the closed lease before using
// the adapter again; closing continuations do not decode from these buffers.
fn (mut resource CustomPortResource) release_transcoded_input_storage() {
	if isnil(resource.input_adapter) { return }
	mut source := resource.input_adapter
	source.raw.closed = true
	source.raw.buffer = []u8{}
	source.raw.source = &closed_port
	source.raw.location = unsafe { nil }
	source.decoded = []u8{}
	source.step_input = CodecInput{}
	if !isnil(source.position) {
		mut position := source.position
		position.history.reset(position.physical)
		position.history.spans = []TranscodedBoundarySpan[CustomRawPoint]{}
		position.track = CustomRawBoundaryDecoder{}
		position.prefix = [4]CustomRawPoint{}
		position.prefix_len = 0
	}
}
