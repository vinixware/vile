module lexer

fn test_identifier_blocks_match_the_full_alphabet_at_every_alignment() {
	for alignment in 0 .. 32 {
		for length in [0, 1, 15, 16, 17, 31, 32, 63, 64, 65, 79, 80, 81, 95, 96, 97, 127, 128,
			129, 1024] {
			mut bytes := []u8{len: alignment + length + 1, init: `@`}
			bytes[alignment + length] = ` `
			source := unsafe { (&char(bytes.data)).vstring_literal_with_len(bytes.len) }
			assert identifier_end(source, alignment) == alignment + length
			if length == 0 { continue }
			for byte in 0 .. 256 {
				index := alignment + byte % length
				bytes[index] = u8(byte)
				expected := if is_subsequent(u8(byte)) { alignment + length } else { index }
				assert identifier_end(source, alignment) == expected
				bytes[index] = `@`
			}
			for lane in 0 .. length {
				index := alignment + lane
				bytes[index] = `;`
				assert identifier_end(source, alignment) == index
				bytes[index] = `@`
			}
		}
	}
}
