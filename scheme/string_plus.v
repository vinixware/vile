module scheme

// + and string-append share one owned output buffer. Validate and size before
// allocating, then copy each input directly into the final string.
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
	if bytes == 0 { return owned_string('', 0) }
	// The size check above leaves one byte for the trailing NUL. The new
	// allocation belongs to the result and cannot overlap any input.
	unsafe {
		result := malloc_noscan(bytes + 1)
		mut offset := 0
		for arg in args {
			text := arg.text()
			vmemcpy(result + offset, text.str, text.len)
			offset += text.len
		}
		result[bytes] = 0
		return owned_string(result.vstring_with_len(bytes), characters)
	}
}
