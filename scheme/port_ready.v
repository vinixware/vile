module scheme

// ReadyReader is an optional host Reader capability. read_ready must never
// wait for input: return -1 when none is currently available, 0 at permanent
// EOF, or the positive byte count written to the borrowed destination. Buffer
// ownership, reentry, and error propagation follow the ordinary Reader contract.
pub interface ReadyReader {
mut:
	read_ready(mut bytes []u8) !int
}

// char_ready may read ahead without consuming a character. Host Readers that
// lack ReadyReader can answer from buffered data/known EOF, otherwise they return
// an unsupported-operation error. Standard input and owned files support this
// protocol on POSIX; the host must serialize access to the same input resource.
pub fn (mut vm VM) char_ready(value Value) !bool {
	vm.ready()!
	return vm.input_ready(value)
}

fn (mut vm VM) input_ready(value Value) !bool {
	mut port := vm.checked_text_input(value)!
	if !isnil(custom_input_resource(value)) {
		if custom_attached_pending(custom_input_resource(value)) {
			return failure('custom port has pending output; readiness needs a resumable operation')
		}
		refresh_custom_text_view(value)!
		if port.position < port.buffer.len || port.ended { return true }
		resource := custom_input_resource(value)
		if !isnil(resource.input_adapter) {
			commit_custom_text_cursor(value)
			if resource.input_adapter.decode_available(value)! { return true }
		}
		return failure('custom port does not support nonblocking readiness')
	}
	port.busy = true
	defer { port.busy = false }
	for {
		available := port.buffer.len - port.position
		if available > 0 {
			first := port.buffer[port.position]
			width := if first < 0x80 || first < 0xc2 || first > 0xf4 {
				1
			} else if first < 0xe0 {
				2
			} else if first < 0xf0 {
				3
			} else {
				4
			}
			if available >= width { return true }
		}
		// EOF and malformed/truncated input can be returned/reported without
		// waiting. A partial multibyte scalar alone cannot promise that yet.
		if port.ended { return true }
		if !port.fill_buffer(true)! { return false }
	}
}

fn port_char_ready(mut vm VM, args []Value) !Value {
	check_arity('char-ready?', args.len, 0, 1)!
	return boolean(vm.input_ready(if args.len == 0 { vm.current_input_value()! } else { args[0] })!)
}
