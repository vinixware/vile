module scheme

import strings

// + and string-append share one owned output buffer. Validate and size before
// allocating; each input is copied once and take_string transfers the buffer.
fn append_strings(args []Value) !Value {
	mut bytes := 0
	mut characters := 0
	for arg in args {
		if arg.tag != .string { return failure('expected a string') }
		text := arg.text()
		if text.len > max_int - 1 - bytes {
			return failure('string length exceeds supported range')
		}
		bytes += text.len
		// Cached scalar counts never exceed their strings' byte lengths.
		characters += arg.string_pointer().length
	}
	mut out := strings.new_buffer(bytes)
	for arg in args { out.write_string(arg.text()) }
	return owned_string(out.take_string(), characters)
}
