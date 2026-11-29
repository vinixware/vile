module scheme

@[heap]
struct TranscodedOutput {
	codec CodecKind
	eol   EolStyle
	mode  ErrorHandlingMode
mut:
	little         bool
	raw            OutputPort
	pending        []u8
	pending_offset int
}

// Healthy writes borrow one stack chunk. Only an I/O failure needs owned retry
// bytes; the next flush/write sends that suffix before accepting new text.
fn (mut sink TranscodedOutput) send_chunk(bytes []u8) ! {
	mut offset := 0
	for offset < bytes.len {
		count := sink.raw.sink.write(unsafe { bytes[offset..] }) or {
			sink.save_pending(bytes, offset)
			return err
		}
		if count <= 0 || count > bytes.len - offset {
			sink.save_pending(bytes, offset)
			return failure('writer returned an invalid byte count')
		}
		offset += count
	}
}

fn (mut sink TranscodedOutput) save_pending(bytes []u8, start int) {
	length := bytes.len - start
	sink.pending.ensure_cap(length)
	unsafe {
		sink.pending.len = length
		sink.pending.flags.set(.noslices)
		vmemcpy(sink.pending.data, &u8(bytes.data) + start, length)
	}
	sink.pending_offset = 0
}

fn (mut sink TranscodedOutput) flush_pending() ! {
	for sink.pending_offset < sink.pending.len {
		count := sink.raw.sink.write(unsafe { sink.pending[sink.pending_offset..] })!
		if count <= 0 || count > sink.pending.len - sink.pending_offset {
			return failure('writer returned an invalid byte count')
		}
		sink.pending_offset += count
	}
	unsafe { sink.pending.len = 0 }
	sink.pending_offset = 0
}

fn (mut sink TranscodedOutput) write(bytes []u8) !int {
	sink.flush_pending()!
	if bytes.len == 0 { return 0 }
	text := unsafe { tos(&u8(bytes.data), bytes.len) }
	mut cursor := TranscoderEncoder{ text: text, codec: sink.codec, eol: sink.eol, mode: sink.mode }
	mut buffer := [4096]u8{}
	mut encoded := unsafe { (&buffer[0]).vbytes(buffer.len) }
	mut used := 0
	for {
		if used > buffer.len - 4 {
			sink.send_chunk(unsafe { (&buffer[0]).vbytes(used) })!
			used = 0
		}
		step := cursor.next() or {
			if used > 0 { sink.send_chunk(unsafe { (&buffer[0]).vbytes(used) })! }
			sink.flush_line_prefix(text, cursor.offset)!
			return err
		}
		if step.kind == .finished { break }
		match sink.codec {
			.latin1 {
				buffer[used] = u8(step.scalar)
				used++
			}
			.utf8 {
				used += unsafe { utf32_decode_to_buffer(u32(step.scalar), mut &buffer[used]) }
			}
			.utf16 { used += bytevector_put_utf16(mut encoded, used, sink.little, step.scalar) }
		}
	}
	if used > 0 { sink.send_chunk(unsafe { (&buffer[0]).vbytes(used) })! }
	return bytes.len
}

fn (mut sink TranscodedOutput) flush_line_prefix(text string, end int) ! {
	if sink.raw.buffer_mode == .line && text_view(text, 0, end).index_u8(`\n`) >= 0 {
		sink.flush()!
	}
}

fn (mut sink TranscodedOutput) flush() ! {
	sink.flush_pending()!
	if mut sink.raw.sink is OutputFlusher {
		mut target := sink.raw.sink
		target.flush()!
	}
}

fn (mut sink TranscodedOutput) close_original() ! {
	if sink.raw.closed { return }
	sink.raw.closed = true
	defer {
		// Owned file close still releases its descriptor after a flush failure.
		if sink.raw.owns_file { sink.raw.stream.close() or {} }
		sink.raw.sink = &closed_port
		sink.pending = []u8{}
	}
	sink.flush()!
}
