module scheme

// Both cold operation records start with this immutable tag. The operation's
// resource can be transferred after an escape, so cloning dispatches by record
// identity rather than the resource's current adapter/facade type.
enum CustomCursorKind {
	binary
	text
	attached
}

struct CustomTextCheckpoint {
	valid       bool
	origin      Value
	skip        int
	publication u64
}

@[heap]
struct CustomTextProbePositions {
mut:
	points [4]CustomTextCheckpoint
}

@[heap]
struct CustomTextCursor {
mut:
	live        CustomTextCheckpoint
	prefix      [4]CustomTextCheckpoint
	prefix_len  int
	publication u64
	incomplete  bool
}

// Explicit snapshots own their bytes and this fixed coordinate map. The live
// reader may trim/mutate its copy without modifying a reusable token.
struct CustomTextSnapshot {
	prefix     [4]CustomTextCheckpoint
	prefix_len int
	tail       CustomTextCheckpoint
}

enum CustomTextPhase {
	idle
	need_origin
	origin
	need_read
	read
	public_get
	public_set
	align_set
	need_align_read
	align_read
	write
	ready
}

@[heap]
struct CustomTextOperation {
	kind CustomCursorKind = .text
mut:
	phase      CustomTextPhase
	epoch      u64
	done       bool
	checkpoint CustomTextCheckpoint
	remaining  int
	probe      &CustomTextProbePositions = unsafe { nil }
}

fn positioned_custom_text(resource &CustomPortResource) bool {
	return !isnil(resource.duplex) && !resource.duplex.input.binary
		&& isnil(resource.input_adapter) && isnil(resource.output_adapter)
		&& (resource.get_position.is_callable() || resource.set_position.is_callable())
}

fn (state &CustomPortOperation) text_operation() &CustomTextOperation {
	return unsafe { &CustomTextOperation(state.position_cursor) }
}

fn (mut state CustomPortOperation) text_operation_state() &CustomTextOperation {
	if isnil(state.position_cursor) { state.position_cursor = &CustomTextOperation{} }
	return state.text_operation()
}

fn (mut resource CustomPortResource) text_cursor_state() &CustomTextCursor {
	if isnil(resource.text_cursor) { resource.text_cursor = &CustomTextCursor{} }
	return resource.text_cursor
}

fn defer_custom_text_close(lease &CustomPortLease) bool {
	return lease.closing && !lease.both && lease.port.tag == .input_port
		&& positioned_custom_text(lease.resource) && !lease.resource.duplex.input.closed
		&& !lease.resource.duplex.output.closed
}

fn custom_text_identity(value Value) Value {
	resource := custom_port_resource(value)
	if !isnil(resource) && !isnil(resource.duplex) {
		return payload_value(.input_output_port, resource.duplex)
	}
	return value
}

fn clear_custom_text_coordinates(resource &CustomPortResource) {
	if isnil(resource.text_cursor) { return }
	mut cursor := resource.text_cursor
	cursor.live = CustomTextCheckpoint{}
	cursor.prefix = [4]CustomTextCheckpoint{}
	cursor.prefix_len = 0
}

fn trim_custom_text_coordinates(resource &CustomPortResource, bytes []u8, prefix bool) {
	if isnil(resource.text_cursor) || bytes.len == 0 { return }
	mut cursor := resource.text_cursor
	if prefix {
		assert bytes.len <= cursor.prefix_len
		remaining := cursor.prefix_len - bytes.len
		for i in 0 .. remaining { cursor.prefix[i] = cursor.prefix[i + bytes.len] }
		for i in remaining .. 4 { cursor.prefix[i] = CustomTextCheckpoint{} }
		cursor.prefix_len = remaining
	} else if cursor.live.valid {
		cursor.live = CustomTextCheckpoint{ ...cursor.live, skip: cursor.live.skip + unicode_length(unsafe { tos(bytes.data, bytes.len) }) }
	}
}

fn custom_text_checkpoint(value Value) !CustomTextCheckpoint {
	refresh_custom_text_view(value)!
	resource := custom_input_resource(value)
	if isnil(resource.text_cursor) { return CustomTextCheckpoint{} }
	cursor := resource.text_cursor
	port := value.input_pointer()
	if resource.replay_active {
		if port.position < cursor.prefix_len { return cursor.prefix[port.position] }
		return CustomTextCheckpoint{}
	}
	if !cursor.live.valid { return CustomTextCheckpoint{} }
	consumed := if port.position == 0 {
		0
	} else {
		unicode_length(unsafe { tos(port.buffer.data, port.position) })
	}
	return CustomTextCheckpoint{ ...cursor.live, skip: cursor.live.skip + consumed }
}

fn snapshot_custom_text_coordinates(value Value) !&CustomTextSnapshot {
	resource := custom_input_resource(value)
	if isnil(resource.text_cursor) { return unsafe { nil } }
	cursor := resource.text_cursor
	if !resource.replay_active {
		return &CustomTextSnapshot{ tail: custom_text_checkpoint(value)! }
	}
	port := value.input_pointer()
	mut prefix := [4]CustomTextCheckpoint{}
	length := cursor.prefix_len - port.position
	for i in 0 .. length { prefix[i] = cursor.prefix[i + port.position] }
	return &CustomTextSnapshot{ prefix: prefix, prefix_len: length, tail: cursor.live }
}

fn first_custom_text_snapshot(token &CustomTextPosition) CustomTextCheckpoint {
	if isnil(token.coordinates) { return CustomTextCheckpoint{} }
	return if token.coordinates.prefix_len > 0 {
		token.coordinates.prefix[0]
	} else {
		token.coordinates.tail
	}
}

fn (state &CustomPortOperation) text_probe_positions() &CustomTextProbePositions {
	if isnil(state.position_cursor) || !positioned_custom_text(state.resource) {
		return unsafe { nil }
	}
	return state.text_operation().probe
}

fn (mut state CustomPortOperation) remember_custom_text_probe(index int) ! {
	if positioned_custom_attached(state.resource) {
		state.remember_custom_attached_probe(index)!
		return
	}
	if !positioned_custom_text(state.resource) { return }
	checkpoint := custom_text_checkpoint(state.target)!
	mut operation := state.text_operation_state()
	if isnil(operation.probe) { operation.probe = &CustomTextProbePositions{} }
	operation.probe.points[index] = checkpoint
}

fn (state &CustomPortOperation) clear_text_probe() {
	if positioned_custom_attached(state.resource) {
		probe := state.attached_probe_positions()
		if !isnil(probe) {
			mut current := unsafe { &CustomAttachedProbePositions(probe) }
			current.points = [4]CustomRawPoint{}
		}
		return
	}
	probe := state.text_probe_positions()
	if !isnil(probe) {
		mut current := unsafe { &CustomTextProbePositions(probe) }
		current.points = [4]CustomTextCheckpoint{}
	}
}

fn prepend_custom_text_coordinates(resource &CustomPortResource, positions &CustomTextProbePositions, length int, remaining int) {
	if isnil(resource.text_cursor) { return }
	assert length + remaining <= 4
	mut cursor := resource.text_cursor
	mut prefix := [4]CustomTextCheckpoint{}
	if !isnil(positions) {
		for i in 0 .. length { prefix[i] = positions.points[i] }
	}
	for i in 0 .. remaining { prefix[length + i] = cursor.prefix[i] }
	cursor.prefix = prefix
	cursor.prefix_len = length + remaining
}

fn restore_custom_text_coordinates(resource &CustomPortResource, token &CustomTextPosition) {
	if !positioned_custom_text(resource) { return }
	mut current := unsafe { &CustomPortResource(resource) }
	mut cursor := current.text_cursor_state()
	clear_custom_text_coordinates(resource)
	cursor.incomplete = false
	if isnil(token.coordinates) { return }
	cursor.live = token.coordinates.tail
	cursor.prefix = token.coordinates.prefix
	cursor.prefix_len = token.coordinates.prefix_len
	if cursor.prefix_len > 0 {
		mut port := &resource.duplex.input
		current.replay_active = true
		current.replay_tail = unsafe { port.buffer[cursor.prefix_len..] }
		port.buffer = unsafe { port.buffer[..cursor.prefix_len] }
	}
}

fn clear_positioned_text_input(resource &CustomPortResource) {
	mut current := unsafe { &CustomPortResource(resource) }
	mut port := &current.duplex.input
	if !port.closed {
		port.buffer = []u8{}
		port.position = 0
		port.mark = -1
		port.ended = false
		port.location = unsafe { nil }
	}
	current.text_view = unspecified()
	current.replay_active = false
	current.replay_tail = []u8{}
	current.view_start = 0
	current.view_count = 0
	clear_custom_text_coordinates(resource)
}

fn (mut state CustomPortOperation) prepare_positioned_text_buffer(limit int) {
	mut resource := state.resource
	if resource.read_buffer.tag != .string || (state.source.tag == .string && resource.read_buffer.pointer() == state.source.pointer()) {
		resource.read_buffer = owned_string('\x00'.repeat(resource.duplex.input.read_size), resource.duplex.input.read_size)
	}
	state.pending = resource.read_buffer
	state.request_start = 0
	state.request_count = int_min(limit, state.pending.string_pointer().length)
}

// Called only for a real refill. Cached reads and zero-length operations do not
// query origins or allocate request metadata.
fn (mut m Machine) request_positioned_text_input(mut vm VM) ! {
	mut state := custom_port_operation(m.env.slots[0])
	mut resource := state.resource
	mut cursor := resource.text_cursor_state()
	if cursor.incomplete {
		return failure('textual duplex position needs recovery with set-port-position!')
	}
	mut operation := state.text_operation_state()
	operation.checkpoint = CustomTextCheckpoint{}
	operation.phase = if resource.get_position.is_callable() && resource.set_position.is_callable() {
		.need_origin
	} else {
		.need_read
	}
	m.step_custom_text_duplex(mut vm)!
}

fn begin_positioned_text_write(state &CustomPortOperation) {
	if !positioned_custom_text(state.resource) { return }
	mut current := unsafe { &CustomPortOperation(state) }
	mut operation := current.text_operation_state()
	operation.phase = .write
	operation.epoch = state.resource.io_epoch
	operation.done = false
}

fn zero_custom_text_read(operation PortIoOperation, count int) bool {
	return count == 0 && operation in [.read_text, .get_text, .text_into]
}

fn (mut m Machine) step_custom_text_duplex(mut vm VM) !bool {
	mut state := custom_port_operation(m.env.slots[0])
	if !positioned_custom_text(state.resource) { return false }
	mut resource := state.resource
	writing := state.target.tag == .output_port && custom_output_only(state.operation)
		&& state.operation !in [.close_output, .flush_output] && state.offset < state.end
	half_close := defer_custom_text_close(state.lease)
	position := state.operation in [.get_position, .set_position]
	if isnil(state.position_cursor) && !writing && !half_close && !position {
		if !isnil(resource.text_cursor) && resource.text_cursor.incomplete
			&& state.operation !in [.close_any, .close_input, .close_output] && !zero_custom_text_read(state.operation, state.end) {
			return failure('textual duplex position needs recovery with set-port-position!')
		}
		return false
	}
	mut operation := state.text_operation_state()
	if operation.phase == .idle {
		if !isnil(resource.text_cursor) && resource.text_cursor.incomplete
			&& state.operation !in [.get_position, .set_position, .close_any, .close_input,
				.close_output] {
			return failure('textual duplex position needs recovery with set-port-position!')
		}
		if state.operation == .get_position {
			operation.phase = .public_get
			operation.epoch = resource.io_epoch
			operation.done = false
			m.push(resource.get_position)
			m.apply(mut vm, 0, false)!
			return true
		}
		if state.operation == .set_position {
			token := checked_custom_text_position(state.target, state.position)!
			if resource.duplex.input.closed && token.unread.len > 0 {
				operation.checkpoint = first_custom_text_snapshot(token)
				if !operation.checkpoint.valid {
					return failure('textual position has no recoverable input origin')
				}
				operation.phase = .align_set
			} else {
				operation.phase = .public_set
				operation.epoch = resource.io_epoch
				operation.done = false
				m.push(resource.set_position)
				m.push(token.raw)
				m.apply(mut vm, 1, false)!
				return true
			}
		} else if writing || half_close {
			input := payload_value(.input_port, &resource.duplex.input)
			if !resource.duplex.input.closed { refresh_custom_text_view(input)! }
			unread := !resource.duplex.input.closed && resource.duplex.input.position < resource.duplex.input.buffer.len
			if unread {
				if !resource.set_position.is_callable() {
					return failure('cannot rewind unread custom duplex input without a position setter')
				}
				operation.checkpoint = custom_text_checkpoint(input)!
				if !operation.checkpoint.valid {
					return failure('custom textual duplex input has no recoverable origin')
				}
				operation.phase = .align_set
			} else {
				operation.phase = .ready
			}
		} else {
			return false
		}
	}
	match operation.phase {
		.need_origin {
			operation.phase = .origin
			operation.epoch = resource.io_epoch
			operation.done = false
			m.push(resource.get_position)
			m.apply(mut vm, 0, false)!
			return true
		}
		.need_read {
			// A replayed origin getter starts a fresh physical request, even
			// when its first shot left a different batch cached in the port.
			input := payload_value(.input_port, &resource.duplex.input)
			commit_custom_text_cursor(input)
			mut port := &resource.duplex.input
			port.buffer = []u8{}
			port.position = 0
			resource.text_view = unspecified()
			resource.replay_active = false
			resource.replay_tail = []u8{}
			clear_custom_text_coordinates(resource)
			state.prepare_positioned_text_buffer(max_int)
			mut cursor := resource.text_cursor_state()
			cursor.publication++
			operation.checkpoint = CustomTextCheckpoint{ ...operation.checkpoint, publication: cursor.publication }
			operation.phase = .read
			operation.epoch = resource.io_epoch
			operation.done = false
			m.push(resource.read)
			m.push(state.pending)
			m.push(integer(0))
			m.push(integer(state.request_count))
			m.apply(mut vm, 3, false)!
			return true
		}
		.align_set {
			operation.epoch = resource.io_epoch
			operation.done = false
			m.push(resource.set_position)
			m.push(operation.checkpoint.origin)
			m.apply(mut vm, 1, false)!
			return true
		}
		.need_align_read {
			state.prepare_positioned_text_buffer(operation.remaining)
			operation.phase = .align_read
			operation.epoch = resource.io_epoch
			operation.done = false
			mut cursor := resource.text_cursor_state()
			cursor.incomplete = true
			m.push(resource.read)
			m.push(state.pending)
			m.push(integer(0))
			m.push(integer(state.request_count))
			m.apply(mut vm, 3, false)!
			return true
		}
		.ready {
			if state.operation == .set_position {
				m.finish_custom_port_operation(unspecified())
				return true
			}
			if half_close { state.lease.begin_close() }
			return false
		}
		else { return false }
	}
}

fn (mut m Machine) collect_custom_text_duplex(result Value) !bool {
	state := custom_port_operation(m.env.slots[0])
	if !positioned_custom_text(state.resource) || isnil(state.position_cursor) { return false }
	operation := state.text_operation()
	if operation.phase in [.idle, .ready] { return false }
	mut resource := state.resource
	if operation.epoch != resource.io_epoch {
		return failure('custom duplex position changed while callback was suspended')
	}
	match operation.phase {
		.origin {
			raw := custom_port_single_result(result)!
			replayed := operation.done
			mut shared := state.text_operation()
			shared.done = true
			mut current := m.detach_custom_port_state()
			mut next := current.text_operation_state()
			if replayed {
				// Its old token described the old read request. A NEW physical
				// read from this shot needs a NEW authoritative origin getter.
				next.checkpoint = CustomTextCheckpoint{}
				next.phase = .need_origin
			} else {
				next.checkpoint = CustomTextCheckpoint{ valid: true, origin: raw }
				next.phase = .need_read
			}
			return true
		}
		.read { return false } // Normal validated publication uses its paired origin.
		.public_get {
			raw := custom_port_single_result(result)!
			m.finish_custom_port_operation(custom_text_position(state.target, raw)!)
			return true
		}
		.public_set {
			mut shared := state.text_operation()
			if !shared.done {
				if !resource.duplex.input.closed {
					m.restore_custom_text_position()!
				} else {
					clear_positioned_text_input(resource)
					mut cursor := resource.text_cursor_state()
					cursor.incomplete = false
				}
			}
			shared.done = true
			m.finish_custom_port_operation(unspecified())
			return true
		}
		.align_set {
			mut shared := state.text_operation()
			if !shared.done {
				clear_positioned_text_input(resource)
				mut cursor := resource.text_cursor_state()
				cursor.incomplete = true
			}
			shared.done = true
			mut current := m.detach_custom_port_state()
			mut next := current.text_operation_state()
			next.remaining = next.checkpoint.skip
			if next.remaining == 0 {
				mut cursor := resource.text_cursor_state()
				cursor.incomplete = false
				next.phase = .ready
			} else {
				next.phase = .need_align_read
			}
			return true
		}
		.align_read {
			count := custom_port_single_result(result)!.as_integer()!
			if count < 0 || count > state.request_count {
				return failure('custom textual reader returned an invalid count')
			}
			if count == 0 { return failure('source ended before textual position') }
			mut shared := state.text_operation()
			shared.done = true
			mut current := m.detach_custom_port_state()
			mut next := current.text_operation_state()
			next.remaining -= int(count)
			current.pending = unspecified()
			if next.remaining == 0 {
				mut cursor := resource.text_cursor_state()
				cursor.incomplete = false
				next.phase = .ready
			} else {
				next.phase = .need_align_read
			}
			return true
		}
		.write {
			count := custom_port_single_result(result)!.as_integer()!
			if count < 0 || count > state.end - state.offset {
				return failure('custom textual writer returned an invalid count')
			}
			mut shared := state.text_operation()
			if !shared.done && count > 0 {
				clear_positioned_text_input(resource)
				resource.cursor_epoch++
			}
			shared.done = true
			mut current := m.detach_custom_port_state()
			mut next := current.text_operation_state()
			next.phase = .ready
			current.offset += int(count)
			return true
		}
		else { return failure('invalid custom textual position phase') }
	}
}

fn publish_custom_text_origin(state &CustomPortOperation) {
	if !positioned_custom_text(state.resource) { return }
	mut resource := state.resource
	mut cursor := resource.text_cursor_state()
	clear_custom_text_coordinates(resource)
	mut operation := state.text_operation()
	cursor.live = operation.checkpoint
	operation.checkpoint = CustomTextCheckpoint{}
	operation.phase = .idle
}
