module reader

fn test_bounded_byte_searches_ignore_outside_bytes_and_match_every_byte() {
	for alignment in 0 .. 32 {
		for length in [0, 1, 2, 7, 15, 16, 17, 31, 32, 33, 63, 64, 65, 127, 128, 129] {
			start := alignment + 2
			end := start + length
			mut bytes := []u8{len: end + 2, init: `a`}
			bytes[start - 2] = `A`
			bytes[start - 1] = `\\`
			bytes[end] = `A`
			bytes[end + 1] = `\\`
			// Borrow this mutable test fixture synchronously. The production
			// helpers neither mutate it nor retain a view across calls.
			source := unsafe { (&char(bytes.data)).vstring_literal_with_len(bytes.len) }
			assert first_upper(source, start, end) == end
			assert next_backslash(source, start, end) == end
			if length == 0 { continue }
			for byte in 0 .. 256 {
				index := start + byte % length
				bytes[index] = u8(byte)
				expected_upper := if byte >= int(`A`) && byte <= int(`Z`) { index } else { end }
				assert first_upper(source, start, end) == expected_upper
				assert next_backslash(source, start, end) == if byte == int(`\\`) {
					index
				} else {
					end
				}
				bytes[index] = `a`
			}
			// Every possible first-match lane, including unaligned block edges.
			for index := start; index < end; index++ {
				bytes[index] = `Z`
				bytes[end - 1] = `Z`
				assert first_upper(source, start, end) == index
				bytes[index] = `\\`
				bytes[end - 1] = `\\`
				assert next_backslash(source, start, end) == index
				bytes[index] = `a`
				bytes[end - 1] = `a`
			}
		}
	}
}

fn test_folded_owned_names_use_relative_offsets_inside_new_storage() {
	for length in [0, 16, 256, 100000] {
		for spelling in ['HELLO', 'abcZ', 'AbCdEf'] {
			source := ';' + 'x'.repeat(length) + '\n                 ' + spelling
			doc := read_all(source) or { panic(err) }
			name := doc.arena.symbol_name(doc.forms[0]) or { panic(err) }
			assert name == spelling.to_lower_ascii()
			assert unsafe { name.str[name.len] } == 0
			unsafe { name.free() }
			assert doc.arena.source_text() == source
			assert doc.arena.write(doc.forms[0]) or { panic(err) } == spelling.to_lower_ascii()
		}
	}
}
