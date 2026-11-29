module scheme

import io

// The input raw facet is first all the way to this allocation's base. Shared
// file state can therefore retain it as a GC root while its output raw facet
// points into the same allocation. Both public endpoint interfaces own this base.
@[heap]
struct CombinedTranscodedPort {
mut:
	input       TranscodedInput
	output      TranscodedOutput
	facade      Value
	file        &CombinedFileState = unsafe { nil }
	boundaries  TranscodedBoundaries[i64]
	track       TranscodedBoundaryDecoder
	emitted     i64
	initialized bool
	reading     bool
}

fn combined_transcoded_resource(value Value) &CombinedTranscodedPort {
	if value.tag != .input_output_port { return unsafe { nil } }
	input := value.input_pointer()
	if input.source is CombinedTranscodedPort { return input.source }
	output := value.output_pointer()
	if output.sink is CombinedTranscodedPort { return output.sink }
	return unsafe { nil }
}

fn (mut vm VM) attach_combined_transcoder(value Value, codec CodecKind, eol EolStyle, mode ErrorHandlingMode, code u8) !Value {
	mut input := vm.input_owner(value)!
	mut output := vm.output_owner(value)!
	check_combined_busy(value)!
	if !input.binary || !output.binary { return failure('expected a binary input/output port') }
	if input.closed && output.closed { return failure('input/output port is closed') }
	if !isnil(custom_input_resource(value)) || !isnil(custom_output_resource(value)) {
		return vm.attach_custom_combined(value, codec, eol, mode, code)
	}
	mut group := &CombinedTranscodedPort{
		input:  TranscodedInput{ raw: InputPort{ ...input, buffer: unsafe { input.buffer } }, cursor: TranscoderDecoder{ eol: eol, mode: mode, decoder: CodecDecoder{ codec: codec } } }
		output: TranscodedOutput{ raw: OutputPort{ ...output }, codec: codec, eol: eol, mode: mode }
		file:   combined_file_resource(value)
	}
	if input.closed {
		// Binary close discarded its buffer after reconciling the file cursor,
		// but its old byte index is intentionally no longer meaningful.
		group.input.raw.position = 0
		group.input.raw.mark = -1
		group.input.raw.ended = false
	}
	result := vm.input_output_port(group, group,
		read_size: input.read_size
		fold_case: !input.no_fold
	)!
	group.facade = result
	mut new_input := result.input_pointer()
	mut new_output := result.output_pointer()
	new_input.file_backed = input.file_backed
	new_output.file_backed = output.file_backed
	new_input.transcoder_code = code
	new_output.transcoder_code = code
	new_input.closed = input.closed
	new_output.closed = output.closed
	new_output.buffer_mode = output.buffer_mode
	if !isnil(group.file) {
		group.file.input = &group.input.raw
		group.file.output = &group.output.raw
		// A half-closed binary facade has dropped its endpoint interface. The
		// owned shared backend still needs that internal capability for pending
		// output cleanup and lazy native BOM inspection; it is not public access.
		group.input.raw.source = group.file
		group.output.raw.sink = group.file
	}
	input.closed = true
	input.owns_file = false
	input.file = unsafe { nil }
	input.stream = unsafe { nil }
	input.source = &closed_port
	input.buffer = []u8{}
	input.location = unsafe { nil }
	output.closed = true
	output.owns_file = false
	output.file = unsafe { nil }
	output.stream = unsafe { nil }
	output.sink = &closed_port
	if new_input.closed { new_input.source = &closed_port }
	if new_output.closed { new_output.sink = &closed_port }
	return result
}

fn (group &CombinedTranscodedPort) shared_cursor() bool {
	return !isnil(group.file) && group.file.seekable
}

// The existing binary read buffer is sufficient for header detection; no new
// positional I/O API or temporary byte allocation is needed. On first write,
// sync_output rewinds that read-ahead just as it does after a user peek. This
// only probes native seekable files; independent host duplex never probes TX.
fn (mut group CombinedTranscodedPort) initialize(nonblocking bool) !bool {
	if group.initialized { return true }
	origin := group.file.position()!
	mut header := 0
	if group.input.cursor.decoder.codec == .utf16 {
		for group.input.raw.buffer.len - group.input.raw.position < 2 && !group.input.raw.ended {
			if nonblocking {
				if !group.input.raw.fill_buffer(true)! { return false }
			} else {
				group.input.raw.refill()!
			}
		}
		raw := &group.input.raw
		if raw.buffer.len - raw.position >= 2 {
			a, b := raw.buffer[raw.position], raw.buffer[raw.position + 1]
			if (a == 0xfe && b == 0xff) || (a == 0xff && b == 0xfe) {
				header = 2
				group.input.raw.position += 2
				group.input.cursor.decoder.little = a == 0xff
			}
		}
		group.input.cursor.decoder.started = true
		group.output.little = group.input.cursor.decoder.little
	}
	group.boundaries.reset(origin + header)
	group.track = TranscodedBoundaryDecoder{ consumed: origin + header }
	group.reading = true
	group.initialized = true
	return true
}

fn (mut group CombinedTranscodedPort) reset_decoder(raw i64) {
	old := group.input.cursor
	group.input.cursor = TranscoderDecoder{ eol: old.eol, mode: old.mode, decoder: CodecDecoder{ codec: old.decoder.codec, started: old.decoder.started, little: old.decoder.little } }
	group.input.pending = 0
	group.input.pending_count = 0
	group.input.finished = false
	group.boundaries.reset(raw)
	group.track = TranscodedBoundaryDecoder{ consumed: raw }
	group.emitted = 0
}

fn (mut group CombinedTranscodedPort) sync_output() ! {
	if !group.shared_cursor() { return }
	group.initialize(false)!
	if !group.reading { return }
	outer := group.facade.input_pointer()
	unread := outer.buffer.len - outer.position
	decoded := group.emitted - unread
	raw := group.boundaries.at(decoded)!
	// Prefer a cached byte boundary and one relative rewind. Older decoded
	// lookahead can outlive the raw refill that supplied it; seek once then.
	buffer_start := group.track.consumed - group.input.raw.position
	buffer_end := buffer_start + group.input.raw.buffer.len
	if raw >= buffer_start && raw <= buffer_end {
		group.input.raw.position = int(raw - buffer_start)
		group.file.before_write()!
	} else {
		group.file.seek(raw)!
		group.file.before_write()!
	}
	mut input := group.facade.input_pointer()
	input.checkpoint_input()
	unsafe { input.buffer.len = 0 }
	input.position = 0
	input.mark = -1
	input.ended = false
	group.reset_decoder(raw)
	group.reading = false
}

fn (mut group CombinedTranscodedPort) read(mut bytes []u8) !int {
	return group.read_impl(mut bytes, false)
}

fn (mut group CombinedTranscodedPort) read_ready(mut bytes []u8) !int {
	return group.read_impl(mut bytes, true)
}

fn (mut group CombinedTranscodedPort) read_impl(mut destination []u8, nonblocking bool) !int {
	if destination.len == 0 { return 0 }
	if !group.shared_cursor() { return group.input.read_impl(mut destination, nonblocking) }
	if !group.initialize(nonblocking)! { return -1 }
	// Encoded retry bytes survive an output half-close failure. A shared file
	// must finish them before RX, while independent duplex leaves RX usable.
	group.output.flush_pending()!
	if !group.reading {
		group.file.before_read()!
		group.reset_decoder(group.file.position()!)
		group.reading = true
	}
	outer := group.facade.input_pointer()
	// fill_buffer has temporarily extended outer.buffer.len for this call.
	// Its destination starts at the end of the retained, published prefix.
	retained := outer.buffer.len - destination.len
	group.boundaries.prune(group.emitted - (retained - outer.position))!
	mut produced := 0
	defer { group.emitted += produced }
	for produced < destination.len {
		if group.input.pending_count > 0 {
			count := int_min(group.input.pending_count, destination.len - produced)
			unsafe { vmemcpy(&u8(destination.data) + produced, &group.input.pending, count) }
			group.input.pending_count -= count
			if group.input.pending_count > 0 {
				unsafe { vmemmove(&group.input.pending, &u8(&group.input.pending) + count, group.input.pending_count) }
			}
			produced += count
		}
		if produced == destination.len || group.input.finished { break }
		before_ascii := group.track.consumed
		copied := group.input.copy_ascii(mut destination, produced)
		if copied > 0 {
			group.track.consumed += copied
			if group.boundaries.raw_end != before_ascii {
				group.boundaries.append(1, before_ascii + 1)
				if copied > 1 { group.boundaries.append(copied - 1, group.track.consumed) }
			} else {
				group.boundaries.append(copied, group.track.consumed)
			}
			produced += copied
			continue
		}
		previous := group.input.cursor
		previous_track := group.track
		// A generic mut-argument chain can promote a local cursor in V. Reuse
		// this adapter-owned scalar view, clearing it before any refill/callback.
		group.input.step_input = codec_input(unsafe { group.input.raw.buffer[group.input.raw.position..] }, group.input.raw.ended)
		step := group.track.next(mut group.input.cursor, mut group.input.step_input) or {
			if produced > 0 {
				group.input.cursor = previous
				group.track = previous_track
				group.input.step_input = CodecInput{}
				return produced
			}
			group.input.raw.position += group.input.step_input.position
			group.input.step_input = CodecInput{}
			group.boundaries.commit(group.track.scalar_end)
			return err
		}
		group.input.raw.position += group.input.step_input.position
		group.input.step_input = CodecInput{}
		match step.kind {
			.scalar {
				width := step.scalar.length_in_bytes()
				group.boundaries.append(width, group.track.scalar_end)
				if destination.len - produced >= width {
					produced += unsafe { utf32_decode_to_buffer(u32(step.scalar), mut &destination[produced]) }
				} else {
					group.input.pending = 0
					group.input.pending_count = unsafe { utf32_decode_to_buffer(u32(step.scalar), mut &u8(&group.input.pending)) }
				}
			}
			.need_input {
				if produced > 0 { return produced }
				if nonblocking {
					if !group.input.raw.fill_buffer(true)! { return -1 }
				} else {
					group.input.raw.ensure_bytes(1)!
				}
			}
			.finished { group.input.finished = true }
			.malformed { return failure('unhandled transcoder decoding step') }
		}
	}
	if produced == 0 && group.input.finished {
		group.boundaries.commit(group.track.consumed)
		return io.Eof{}
	}
	return produced
}

fn (mut group CombinedTranscodedPort) write(bytes []u8) !int {
	if bytes.len == 0 { return group.output.write(bytes) }
	group.sync_output()!
	return group.output.write(bytes)
}

fn (mut group CombinedTranscodedPort) flush() ! { group.output.flush()! }

fn (mut group CombinedTranscodedPort) close_half(input bool) ! {
	outer_input := group.facade.input_pointer()
	outer_output := group.facade.output_pointer()
	if outer_input.closed && outer_output.closed {
		group.close_all()!
		return
	}
	if input {
		group.sync_output()!
		group.input.raw.closed = true
		group.input.raw.buffer = []u8{}
		group.input.raw.source = &closed_port
		group.input.raw.location = unsafe { nil }
	} else {
		group.output.raw.closed = true
		group.flush()!
		group.output.raw.sink = &closed_port
		group.output.pending = []u8{}
	}
}

fn (mut group CombinedTranscodedPort) close_all() ! {
	mut input := group.facade.input_pointer()
	mut output := group.facade.output_pointer()
	input.closed = true
	output.closed = true
	group.input.raw.closed = true
	group.output.raw.closed = true
	defer {
		input.buffer = []u8{}
		input.source = &closed_port
		output.sink = &closed_port
		group.input.raw.buffer = []u8{}
		group.input.raw.source = &closed_port
		group.input.raw.location = unsafe { nil }
		group.output.raw.sink = &closed_port
		group.output.pending = []u8{}
		group.boundaries.spans = []TranscodedBoundarySpan[i64]{}
	}
	group.flush() or {
		if !isnil(group.file) { group.file.close_all() or {} }
		return err
	}
	if !isnil(group.file) { group.file.close_all()! }
}
