module scheme

import arena
import encoding.utf8
import strings

enum UnicodeTransform {
	upper
	lower
	title
	fold
	nfd
	nfkd
	nfc
	nfkc
}

// An allocation helper transfers an Arena handle and its one buffer by value.
// Only the buffer allocation runs while pushed; the lexical caller always frees
// the handle after copying results into the restored outer allocator.
fn unicode_temp_bytes(count int) (arena.Arena, []u8) {
	return unicode_temp_buffer[u8](count)
}

fn unicode_temp_words(count int) (arena.Arena, []i32) {
	return unicode_temp_buffer[i32](count)
}

fn unicode_temp_buffer[T](count int) (arena.Arena, []T) {
	mut storage := arena.new(chunk_size: 4096)
	mut published := false
	storage.push()
	defer {
		storage.pop()
		if !published { storage.free() }
	}
	values := []T{len: count}
	published = true
	return storage, values
}

fn unicode_transform_args(args []Value, name string, operation UnicodeTransform) !Value {
	check_arity(name, args.len, 1, 1)!
	_ := string_data(args[0])!
	return unicode_transform_value(args[0], operation)
}

fn unicode_sanitized_length(text string) !int {
	mut offset, mut length := 0, 0
	for offset < text.len {
		ch, width := utf8.decode_rune_at(text, offset)
		bytes := ch.length_in_bytes()
		if length > max_int - 1 - bytes { return failure('Unicode string exceeds supported range') }
		length += bytes
		offset += width
	}
	return length
}

fn unicode_sanitize(text string, output &u8) {
	mut offset, mut written := 0, 0
	for offset < text.len {
		ch, width := utf8.decode_rune_at(text, offset)
		written += int(C.vile_unicode17_encode(i32(ch), unsafe { output + written }))
		offset += width
	}
	unsafe { output[written] = 0 }
}

fn unicode_finish_transform(value Value, bytes &u8, length int, characters int) Value {
	original := value.text()
	if length == original.len && C.vile_unicode17_equal(bytes, original.str, length) != 0 {
		return value
	}
	mut output := strings.new_buffer(length)
	unsafe { output.write_ptr(bytes, length) }
	return owned_string(output.take_string(), characters)
}

fn unicode_transform_value(value Value, operation UnicodeTransform) !Value {
	original := value.text()
	if original.len == 0 { return value }
	if utf8.validate_str(original) { return unicode_transform_input(value, original, operation) }
	length := unicode_sanitized_length(original)!
	mut storage, mut temporary := unicode_temp_bytes(length + 1)
	defer { storage.free() }
	unicode_sanitize(original, unsafe { &u8(temporary.data) })
	input := unsafe { (&temporary[0]).vstring_with_len(length) }
	return unicode_transform_input(value, input, operation)
}

fn unicode_transform_input(value Value, input string, operation UnicodeTransform) !Value {
	if operation in [.upper, .lower, .title] {
		mode := int(operation)
		needed := C.vile_unicode17_case(mode, input.str, input.len, unsafe { nil }, 0)
		if needed < 0 || needed >= max_int {
			return failure('Unicode string exceeds supported range')
		}
		if needed < 512 {
			mut small := [512]u8{}
			written := C.vile_unicode17_case(mode, input.str, input.len, &small[0], needed + 1)
			if written != needed { return failure('Unicode case mapping failed') }
			original := value.text()
			if written == original.len && C.vile_unicode17_equal(&small[0], original.str, written) != 0 {
				return value
			}
			characters := C.vile_unicode17_length(&small[0], written)
			mut output := strings.new_buffer(int(written))
			for i in 0 .. int(written) { output.write_u8(small[i]) }
			return owned_string(output.take_string(), int(characters))
		}
		mut storage, mut temporary := unicode_temp_bytes(int(needed) + 1)
		defer { storage.free() }
		written := C.vile_unicode17_case(mode, input.str, input.len, unsafe { &u8(temporary.data) }, needed + 1)
		if written != needed { return failure('Unicode case mapping failed') }
		return unicode_finish_transform(value, unsafe { &u8(temporary.data) }, int(written), int(C.vile_unicode17_length(unsafe { &u8(temporary.data) }, written)))
	}
	mode := match operation {
		.fold { 4 }
		.nfd { 0 }
		.nfc { 1 }
		.nfkd { 2 }
		else { 3 }
	}
	needed := C.vile_unicode17_normalize(mode, input.str, input.len, unsafe { nil }, 0, unsafe { nil })
	if needed < 0 || needed >= max_int / int(sizeof(i32)) {
		return failure('Unicode string exceeds supported range')
	}
	mut characters := i64(0)
	if needed < 128 {
		mut small := [128]i32{}
		written := C.vile_unicode17_normalize(mode, input.str, input.len, &small[0], needed + 1, &characters)
		if written < 0 || written >= max_int { return failure('Unicode normalization failed') }
		original := value.text()
		if written == original.len && C.vile_unicode17_equal(unsafe { &u8(&small[0]) }, original.str, written) != 0 {
			return value
		}
		mut output := strings.new_buffer(int(written))
		for i in 0 .. int(written) { output.write_u8(unsafe { (&u8(&small[0]))[i] }) }
		return owned_string(output.take_string(), int(characters))
	}
	mut storage, mut temporary := unicode_temp_words(int(needed) + 1)
	defer { storage.free() }
	written := C.vile_unicode17_normalize(mode, input.str, input.len, unsafe { &i32(temporary.data) }, needed + 1, &characters)
	if written < 0 || written >= max_int { return failure('Unicode normalization failed') }
	return unicode_finish_transform(value, unsafe { &u8(temporary.data) }, int(written), int(characters))
}
