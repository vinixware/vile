module scheme

@[heap]
struct CustomAttachedProbePositions {
mut:
	points [4]CustomRawPoint
}

@[heap]
struct CustomAttachedPosition {
mut:
	physical     CustomRawPoint
	raw_origin   CustomRawPoint
	initial      &CustomRawAnchor = unsafe { nil }
	initial_size int
	cohorts      CustomRawCohorts
	history      TranscodedBoundaries[CustomRawPoint]
	decoded_base int
	track        CustomRawBoundaryDecoder
	prefix       [4]CustomRawPoint
	prefix_len   int
	transmitting bool
}

enum CustomAttachedPhase {
	idle
	read_get
	read_ready
	read
	align_needed
	align_get
	align_set
	write_get
	write_ready
	write
}

@[heap]
struct CustomAttachedOperation {
	kind CustomCursorKind = .attached
mut:
	phase      CustomAttachedPhase
	epoch      u64
	done       bool
	aligned    bool
	draining   bool
	force_read bool
	target     CustomRawPoint
	align      Value
	before     CustomRawPoint
	candidate  CustomRawPoint
	probe      &CustomAttachedProbePositions = unsafe { nil }
}

fn positioned_custom_attached(resource &CustomPortResource) bool {
	return !isnil(resource.duplex) && !isnil(resource.input_adapter) && !isnil(resource.output_adapter)
		&& (resource.get_position.is_callable() || resource.set_position.is_callable())
}

fn custom_attached_pending(resource &CustomPortResource) bool {
	return positioned_custom_attached(resource) && !isnil(resource.output_adapter.pending)
}

fn (state &CustomPortOperation) attached_operation() &CustomAttachedOperation {
	return unsafe { &CustomAttachedOperation(state.position_cursor) }
}

fn (mut state CustomPortOperation) attached_operation_state() &CustomAttachedOperation {
	if isnil(state.position_cursor) { state.position_cursor = &CustomAttachedOperation{} }
	return state.attached_operation()
}

fn initialize_custom_attached_position(mut source CustomTranscodedInput) ! {
	resource := source.resource
	if !positioned_custom_attached(resource) { return }
	mut position := &CustomAttachedPosition{ initial_size: source.raw.buffer.len }
	if is_exact_integer(resource.binary_position) {
		base := if source.raw.buffer.len == 0 {
			resource.binary_position
		} else {
			numeric_subtract(resource.binary_position, integer(source.raw.buffer.len))!
		}
		position.raw_origin = custom_raw_point(base, 0)!
	} else if resource.get_position.is_callable() {
		position.initial = &CustomRawAnchor{}
		position.raw_origin = custom_initial_raw_point(position.initial, 0)!
	} else {
		position.raw_origin = position.cohorts.next()
	}
	position.physical = CustomRawPoint{ ...position.raw_origin, offset: source.raw.buffer.len }
	start := CustomRawPoint{ ...position.raw_origin, offset: source.raw.position }
	position.history.reset(start)
	position.track.begin(start, 0)!
	source.position = position
}

fn defer_custom_attached_close(lease &CustomPortLease) bool {
	return lease.closing && !lease.both && lease.port.tag == .input_port
		&& positioned_custom_attached(lease.resource) && !lease.resource.duplex.input.closed
		&& !lease.resource.duplex.output.closed
}

fn custom_attached_visible(value Value) !CustomRawPoint {
	resource := custom_input_resource(value)
	if isnil(resource) { return failure('input port is closed') }
	mut position := resource.input_adapter.position
	if resource.duplex.input.closed { return position.physical }
	refresh_custom_text_view(value)!
	port := value.input_pointer()
	if resource.replay_active && port.position < position.prefix_len {
		return position.prefix[port.position]
	}
	return position.history.at(position.decoded_base + port.position)
}

fn trim_custom_attached_coordinates(resource &CustomPortResource, count int, prefix bool) {
	if !positioned_custom_attached(resource) { return }
	mut position := resource.input_adapter.position
	if prefix {
		remaining := position.prefix_len - count
		if remaining < 0 { panic('invalid attached replay prefix consumption') }
		for i in 0 .. remaining { position.prefix[i] = position.prefix[i + count] }
		for i in remaining .. 4 { position.prefix[i] = CustomRawPoint{} }
		position.prefix_len = remaining
	} else {
		position.decoded_base += count
		position.history.prune(position.decoded_base) or { panic(err.msg()) }
	}
}

fn observe_custom_attached_eof(value Value) {
	resource := custom_input_resource(value)
	if !positioned_custom_attached(resource) { return }
	mut position := resource.input_adapter.position
	position.history.commit(position.track.frontier())
}

fn (mut position CustomAttachedPosition) accept_getter(raw Value) ! {
	check_custom_binary_position(raw)!
	if !isnil(position.initial) {
		base := if position.initial_size == 0 {
			raw
		} else {
			numeric_subtract(raw, integer(position.initial_size))!
		}
		position.initial.resolve(base)!
		position.initial = unsafe { nil }
	}
	position.physical = custom_raw_point(raw, 0)!
}

fn (mut position CustomAttachedPosition) request_candidate(limit int) !CustomRawPoint {
	if !position.physical.valid { position.physical = position.cohorts.next() }
	point := position.physical
	if !isnil(point.initial) && point.initial.symbolic { return position.cohorts.next() }
	if point.offset > max_int - limit { return custom_raw_point(point.absolute()!, 0) }
	return point
}

// A successful seek or first positive write acknowledgment invalidates RX.
// Keep the codec session's established endian/header state across switches.
fn reset_custom_attached_input(resource &CustomPortResource, point CustomRawPoint) {
	mut source := resource.input_adapter
	mut position := source.position
	position.raw_origin = point
	position.history.reset(point)
	// Partial acknowledgments and subsequent writes only advance the empty
	// input boundary. The first switch already retired all input-owned state.
	if position.transmitting { return }
	position.transmitting = true
	old := source.cursor
	source.cursor = TranscoderDecoder{
		eol:     old.eol
		mode:    old.mode
		decoder: CodecDecoder{ codec: old.decoder.codec, started: true, little: old.decoder.little }
	}
	source.raw.buffer = []u8{}
	source.raw.position = 0
	source.raw.mark = -1
	source.raw.ended = false
	source.finished = false
	source.step_input = CodecInput{}
	position.decoded_base = 0
	position.track = CustomRawBoundaryDecoder{}
	position.prefix = [4]CustomRawPoint{}
	position.prefix_len = 0
	mut current := unsafe { &CustomPortResource(resource) }
	current.replay_active = false
	current.replay_tail = []u8{}
	current.text_view = unspecified()
	mut port := &current.duplex.input
	port.buffer = []u8{}
	port.position = 0
	port.mark = -1
	port.ended = false
	port.location = unsafe { nil }
}

fn (mut m Machine) request_custom_attached_get(mut vm VM, phase CustomAttachedPhase) ! {
	mut state := custom_port_operation(m.env.slots[0])
	mut operation := state.attached_operation_state()
	operation.phase = phase
	operation.epoch = state.resource.io_epoch
	operation.done = false
	m.push(state.resource.get_position)
	m.apply(mut vm, 0, false)!
}

fn (mut m Machine) align_custom_attached_output(mut vm VM) !bool {
	mut state := custom_port_operation(m.env.slots[0])
	claim_custom_attached_epoch(state)
	mut operation := state.attached_operation_state()
	if operation.aligned { return false }
	mut position := state.resource.input_adapter.position
	if !operation.target.valid {
		if state.resource.duplex.input.closed {
			operation.target = position.physical
		} else {
			input := payload_value(.input_port, &state.resource.duplex.input)
			operation.target = custom_attached_visible(input)!
		}
	}
	if !isnil(position.initial) || (!position.physical.valid && state.resource.get_position.is_callable()) {
		m.request_custom_attached_get(mut vm, .align_get)!
		return true
	}
	mut equal := operation.target.same(position.physical)
	if !equal && position.physical.valid {
		if target := operation.target.absolute() {
			if actual := position.physical.absolute() { equal = numeric_equal(target, actual) }
		}
	}
	if equal {
		operation.aligned = true
		operation.phase = .idle
		return false
	}
	if !state.resource.set_position.is_callable() {
		return failure('cannot reconcile custom duplex input without a position setter')
	}
	operation.align = operation.target.absolute() or {
		return failure('custom duplex position is unknown; cannot seek unread input')
	}
	operation.phase = .align_set
	operation.epoch = state.resource.io_epoch
	operation.done = false
	position.physical = CustomRawPoint{}
	m.push(state.resource.set_position)
	m.push(operation.align)
	m.apply(mut vm, 1, false)!
	return true
}

fn (mut m Machine) step_custom_attached_position(mut vm VM) !bool {
	mut state := custom_port_operation(m.env.slots[0])
	if !positioned_custom_attached(state.resource) { return false }
	if state.lease.closing && state.resource.close_attempted {
		m.finish_custom_port_operation(unspecified())
		return true
	}
	if zero_custom_text_read(state.operation, state.end) { return false }
	half_close := defer_custom_attached_close(state.lease)
	// Cached reads and output that produces no packet need no private cursor
	// record. Callback preparation/probe capture allocate it only when needed.
	if isnil(state.position_cursor) && !half_close && !custom_attached_pending(state.resource) {
		return false
	}
	mut operation := state.attached_operation_state()
	if operation.draining {
		if isnil(state.encoded) {
			operation.draining = false
			operation.phase = .idle
		} else {
			// The final acknowledgment can clear shared pending bytes while
			// this private encoder still needs its drain-only completion step.
			m.step_custom_encoded_output(mut vm)!
			return true
		}
	}
	reading := state.target.tag == .input_port && !state.lease.closing
	if (reading || half_close) && custom_attached_pending(state.resource) {
		operation.draining = true
		if isnil(state.encoded) {
			state.encoded = &CustomEncodedState{ adapter: state.resource.output_adapter, drain_only: true }
		}
		m.step_custom_encoded_output(mut vm)!
		return true
	}
	if operation.force_read {
		if operation.phase != .read_ready {
			m.request_custom_attached_get(mut vm, .read_get)!
		} else {
			m.force_custom_attached_read(mut vm)!
		}
		return true
	}
	if operation.phase == .align_needed || half_close {
		if m.align_custom_attached_output(mut vm)! { return true }
		if half_close { state.lease.begin_close() }
	}
	return false
}

fn (mut m Machine) collect_custom_attached_position(result Value) !bool {
	state := custom_port_operation(m.env.slots[0])
	if !positioned_custom_attached(state.resource) || isnil(state.position_cursor) { return false }
	operation := state.attached_operation()
	if operation.phase !in [.read_get, .align_get, .align_set, .write_get] { return false }
	if operation.epoch != state.resource.io_epoch {
		return failure('custom duplex position changed while callback was suspended')
	}
	mut position := state.resource.input_adapter.position
	replayed := operation.done
	if operation.phase == .align_set {
		if !replayed {
			position.physical = custom_raw_point(operation.align, 0)!
			reset_custom_attached_input(state.resource, position.physical)
		}
	} else {
		raw := custom_port_single_result(result)!
		check_custom_binary_position(raw)!
		if !replayed { position.accept_getter(raw)! }
	}
	mut shared := state.attached_operation()
	shared.done = true
	mut current := m.detach_custom_port_state()
	mut next := current.attached_operation_state()
	match operation.phase {
		.read_get {
			if replayed { next.force_read = true }
			next.phase = if replayed {
				CustomAttachedPhase.idle
			} else {
				CustomAttachedPhase.read_ready
			}
		}
		.align_get { next.phase = .align_needed }
		.align_set {
			next.aligned = true
			next.phase = .idle
		}
		.write_get {
			next.phase = if replayed {
				CustomAttachedPhase.idle
			} else {
				CustomAttachedPhase.write_ready
			}
		}
		else {}
	}
	return true
}

// Called only when an actual raw reader request is needed, after decoding all
// currently available bytes. Getter callbacks remain on the same Machine.
fn (mut m Machine) prepare_custom_attached_read(mut vm VM) !bool {
	mut state := custom_port_operation(m.env.slots[0])
	if !positioned_custom_attached(state.resource) { return false }
	mut operation := state.attached_operation_state()
	if state.resource.get_position.is_callable() && operation.phase != .read_ready {
		m.request_custom_attached_get(mut vm, .read_get)!
		return true
	}
	mut position := state.resource.input_adapter.position
	operation.candidate = position.request_candidate(state.request_count)!
	operation.before = position.physical
	operation.phase = .read
	operation.force_read = false
	operation.epoch = state.resource.io_epoch
	operation.done = false
	position.physical = CustomRawPoint{}
	return false
}

fn (mut m Machine) prepare_custom_attached_write(mut vm VM) !bool {
	mut state := custom_port_operation(m.env.slots[0])
	if !positioned_custom_attached(state.resource) { return false }
	claim_custom_attached_epoch(state)
	mut operation := state.attached_operation_state()
	mut position := state.resource.input_adapter.position
	if (!position.physical.valid || !isnil(position.initial)) && state.resource.get_position.is_callable()
		&& operation.phase != .write_ready {
		m.request_custom_attached_get(mut vm, .write_get)!
		return true
	}
	operation.candidate = position.request_candidate(state.request_count)!
	operation.before = position.physical
	operation.phase = .write
	operation.epoch = state.resource.io_epoch
	operation.done = false
	position.physical = CustomRawPoint{}
	return false
}

fn acknowledge_custom_attached_io(state &CustomPortOperation, count int, writing bool) ! {
	if !positioned_custom_attached(state.resource) { return }
	mut operation := state.attached_operation()
	if operation.epoch != state.resource.io_epoch {
		return failure('custom duplex position changed while callback was suspended')
	}
	if !operation.done {
		mut position := state.resource.input_adapter.position
		position.physical = if count == 0 {
			operation.before
		} else {
			CustomRawPoint{ ...operation.candidate, offset: operation.candidate.offset + count }
		}
		if writing && count > 0 { reset_custom_attached_input(state.resource, position.physical) }
	}
	operation.done = true
}

fn publish_custom_attached_read(state &CustomPortOperation, count int) {
	if !positioned_custom_attached(state.resource) { return }
	mut operation := state.attached_operation()
	mut position := state.resource.input_adapter.position
	position.raw_origin = if count == 0 { operation.before } else { operation.candidate }
	position.prefix = [4]CustomRawPoint{}
	position.prefix_len = 0
	operation.phase = .idle
}

fn finish_custom_attached_write(state &CustomPortOperation) {
	if positioned_custom_attached(state.resource) {
		mut operation := state.attached_operation()
		operation.phase = .idle
	}
}

// An ignored string has no encoded packet and must not invalidate input.
// Output claims its cursor epoch when real alignment or raw writing begins.
fn claim_custom_attached_epoch(state &CustomPortOperation) {
	mut resource := state.resource
	if voidptr(resource.io_lease) != voidptr(state.lease) {
		resource.io_lease = state.lease
		resource.io_epoch++
	}
}

fn (mut m Machine) force_custom_attached_read(mut vm VM) ! {
	state := custom_port_operation(m.env.slots[0])
	mut resource := state.resource
	mut source := resource.input_adapter
	mut position := source.position
	mut base := position.physical
	if source.cursor.pending_cr || source.cursor.has_queued {
		base = position.history.raw_end
	} else if source.cursor.decoder.count > 0 {
		base = position.track.trail.back(source.cursor.decoder.count)
	}
	source.raw.buffer = []u8{}
	source.raw.position = 0
	source.raw.ended = false
	source.finished = false
	position.raw_origin = position.physical
	position.history.reset(base)
	position.decoded_base = 0
	if source.cursor.decoder.count == 0 { position.track.begin(position.physical, 0)! }
	position.prefix = [4]CustomRawPoint{}
	position.prefix_len = 0
	resource.replay_active = false
	resource.replay_tail = []u8{}
	resource.text_view = unspecified()
	mut port := state.target.input_pointer()
	port.buffer = []u8{}
	port.position = 0
	port.ended = false
	m.request_custom_raw_input(mut vm)!
}
