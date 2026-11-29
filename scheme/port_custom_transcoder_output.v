module scheme

// Encoded bytes must outlive Scheme callbacks and retained continuations.
// Each bounded packet owns its payload once; retries and captures share it.
@[heap]
struct CustomEncodedPacket {
	bytes Value
mut:
	offset int
}

@[heap]
struct CustomTranscodedOutput {
	resource &CustomPortResource
	codec    CodecKind
	eol      EolStyle
	mode     ErrorHandlingMode
mut:
	raw     OutputPort
	pending &CustomEncodedPacket = unsafe { nil }
}

fn (_ &CustomTranscodedOutput) write(_bytes []u8) !int {
	return failure('Scheme port operation needs the resumable I/O driver')
}

fn (mut vm VM) attach_custom_output(value Value, codec CodecKind, eol EolStyle, mode ErrorHandlingMode, code u8) !Value {
	mut original := value.output_pointer()
	mut resource := custom_output_resource(value)
	adapter := &CustomTranscodedOutput{ resource: resource, raw: OutputPort{ ...original }, codec: codec, eol: eol, mode: mode }
	result := vm.output_port(adapter)!
	result.output_pointer().transcoder_code = code
	result.output_pointer().buffer_mode = original.buffer_mode
	resource.output_adapter = adapter
	original.closed = true
	original.owns_file = false
	original.file = unsafe { nil }
	original.stream = unsafe { nil }
	original.sink = &closed_port
	return result
}

// This state is private to the suspended operation; pending output belongs
// to the shared sink. The identity/start check on acknowledgment prevents a
// replayed callback from rewinding a backlog already progressed elsewhere.
@[heap]
struct CustomEncodedState {
	adapter &CustomTranscodedOutput
mut:
	packet           Value
	offset           int
	characters       int
	active           &CustomEncodedPacket = unsafe { nil }
	request          &CustomEncodedPacket = unsafe { nil }
	request_own      bool
	closing_callback bool
	revision         u64
	have_revision    bool
	byte_offset      int
	byte_limit       int
	encoding_error   IError = IError(unsafe { nil })
	failed           bool
	drain_only       bool
}

fn (mut state CustomPortOperation) encode_custom_packet() ! {
	mut encoded := state.encoded
	data := state.source.string_pointer()
	if !encoded.have_revision || encoded.revision != data.revision {
		encoded.byte_offset = text_offset(data, state.offset)!
		encoded.byte_limit = text_offset(data, state.end)!
		encoded.revision = data.revision
		encoded.have_revision = true
	}
	adapter := encoded.adapter
	first := encoded.byte_offset
	mut cursor := TranscoderEncoder{
		text:   text_view(data.value, 0, encoded.byte_limit)
		offset: first
		codec:  adapter.codec
		eol:    adapter.eol
		mode:   adapter.mode
	}
	// Small writes need only a scalar-sized packet; large writes stay bounded.
	// Four bytes cover any source scalar or translated line ending. The extra
	// eight bytes let a CR/LF pair finish in the same packet without a copy.
	remaining := state.end - state.offset
	capacity := if remaining < 1022 { remaining * 4 + 8 } else { 4096 }
	mut bytes := []u8{len: capacity}
	mut used := 0
	for used <= bytes.len - 8 || cursor.has_pending {
		step := cursor.next() or {
			encoded.encoding_error = err
			encoded.failed = true
			break
		}
		if step.kind == .finished { break }
		match adapter.codec {
			.latin1 {
				bytes[used] = u8(step.scalar)
				used++
			}
			.utf8 { used += unsafe { utf32_decode_to_buffer(u32(step.scalar), mut &bytes[used]) } }
			.utf16 { used += bytevector_put_utf16(mut bytes, used, false, step.scalar) }
		}
	}
	encoded.characters = unicode_length(text_view(data.value, first, cursor.offset))
	encoded.byte_offset = cursor.offset
	encoded.offset = 0
	if used == 0 {
		state.offset += encoded.characters
		encoded.packet = unspecified()
		return
	}
	unsafe { bytes.len = used }
	packet := owned_bytevector(bytes)
	encoded.packet = Value{ ...packet, read_only: true }
}

fn (mut m Machine) step_custom_encoded_output(mut vm VM) ! {
	mut state := custom_port_operation(m.env.slots[0])
	if state.lease.closing && (state.lease.close_attempted
		|| (!isnil(state.resource.duplex) && state.resource.close_attempted)) {
		// An in-flight callback may resume its Scheme code after cleanup,
		// but physical release is terminal for fresh wrapper I/O requests.
		m.finish_custom_port_operation(unspecified())
		return
	}
	if isnil(state.encoded) {
		state.encoded = &CustomEncodedState{ adapter: state.resource.output_adapter }
	}
	mut encoded := state.encoded
	mut adapter := encoded.adapter
	for {
		if !isnil(adapter.pending) {
			packet := adapter.pending
			count := packet.bytes.bytevector_pointer().bytes.len - packet.offset
			if count == 0 {
				adapter.pending = unsafe { nil }
				continue
			}
			encoded.request = packet
			encoded.request_own = voidptr(packet) == voidptr(encoded.active) && packet.offset == encoded.offset
			state.request_start = packet.offset
			state.request_count = count
			if !isnil(state.position_cursor) && m.prepare_custom_attached_write(mut vm)! { return }
			m.push(state.resource.write)
			m.push(packet.bytes)
			m.push(integer(packet.offset))
			m.push(integer(count))
			m.apply(mut vm, 3, false)!
			return
		}
		if encoded.packet.tag == .bytevector {
			length := encoded.packet.bytevector_pointer().bytes.len
			if encoded.offset < length {
				if positioned_custom_attached(state.resource) && m.align_custom_attached_output(mut vm)! {
					return
				}
				packet := &CustomEncodedPacket{ bytes: encoded.packet, offset: encoded.offset }
				adapter.pending = packet
				encoded.active = packet
				continue
			}
			encoded.packet = unspecified()
			encoded.active = unsafe { nil }
			state.offset += encoded.characters
		}
		if encoded.drain_only {
			state.encoded = unsafe { nil }
			m.ip = 1
			return
		}
		if encoded.failed { return encoded.encoding_error }
		if state.operation in [.close_any, .close_output, .close_input] {
			if !state.lease.close_attempted && claim_custom_combined_close(state.lease) {
				mut lease := state.lease
				lease.close_attempted = true
				encoded.closing_callback = true
				m.push(state.resource.close)
				m.apply(mut vm, 0, false)!
			} else {
				m.finish_custom_port_operation(unspecified())
			}
			return
		}
		if state.operation == .flush_output || state.offset == state.end {
			m.finish_custom_port_operation(unspecified())
			return
		}
		state.encode_custom_packet()!
	}
}

fn (mut m Machine) collect_custom_encoded_output(result Value) ! {
	state := custom_port_operation(m.env.slots[0])
	if state.encoded.closing_callback {
		m.finish_custom_port_operation(unspecified())
		return
	}
	count := custom_port_single_result(result)!.as_integer()!
	if count < 0 || count > state.request_count {
		return failure('custom writer returned an invalid count')
	}
	if !isnil(state.position_cursor) { acknowledge_custom_attached_io(state, int(count), true)! }
	mut current := m.detach_custom_port_state()
	if !isnil(current.position_cursor) { finish_custom_attached_write(current) }
	mut encoded := current.encoded
	mut adapter := encoded.adapter
	if !isnil(adapter.pending) && voidptr(adapter.pending) == voidptr(encoded.request)
		&& adapter.pending.offset == current.request_start {
		adapter.pending.offset += int(count)
		if adapter.pending.offset == adapter.pending.bytes.bytevector_pointer().bytes.len {
			adapter.pending = unsafe { nil }
		}
	}
	if encoded.request_own { encoded.offset += int(count) }
	encoded.request = unsafe { nil }
}
