module reader

import lexer

$if linux {
	#include <sys/mman.h>
}

fn test_reader_exact_owned_ranges_and_decoders_keep_fullwidth_offsets() {
	$if linux && amd64 {
		length := int(2147483648) + 8192
		raw := unsafe { C.mmap(nil, uint(length), i32(3), i32(0x22), i32(-1), 0) }
		assert raw != voidptr(-1)
		mut mapped := true
		defer { if mapped { unsafe { C.munmap(raw, uint(length)) } } }
		source := unsafe { (&char(raw)).vstring_literal_with_len(length) }
		mut a := DatumArena{ source: source, nodes: new_cell_pool(8) }
		a.initialize_sentinel()
		mut retained := []string{}
		for end in [int(2147483646), 2147483647, 2147483648, 2147483680] {
			unsafe {
				vmemcpy((&u8(raw)) + end - 3, c'AbC', 3)
				(&u8(raw))[end] = `!`
			}
			id := a.add(Cell{ kind: .symbol, start: end - 3, end: end }) or { panic(err.msg()) }
			assert a.raw_text(id) or { panic(err.msg()) } == 'AbC'
			assert a.node(id) or { panic(err.msg()) }.column == end - 2
			assert a.symbol_name(id) or { panic(err.msg()) } == 'abc'
			a.put_reserved(int(id), Cell{ kind: .symbol, flags: 1, start: end - 3, end: end })
			retained << a.symbol_name(id) or { panic(err.msg()) }
			a.put_reserved(int(id), Cell{ kind: .number, start: end - 3, end: end })
			retained << a.write(id) or { panic(err.msg()) }
			for item in [['"xy"', 'xy'], [r'"x\"y"', 'x"y'], [r'"\x41;"', 'A']] {
				spelling, decoded := item[0], item[1]
				// Put the closing quote exactly at `end`, so its payload's
				// half-open end can equal max_i32 inside a larger source.
				start := end - spelling.len + 1
				unsafe { vmemcpy((&u8(raw)) + start, spelling.str, spelling.len) }
				a.put_reserved(int(id), Cell{
					kind:  .string_literal
					flags: if decoded == 'A' {
						u8(8)
					} else {
						u8(0)
					}
					start: start
					end:   end + 1
				})
				retained << a.string_value(id) or { panic(err.msg()) }
				assert retained.last() == decoded
			}
			label := '#000123='
			unsafe { vmemcpy((&u8(raw)) + end - label.len, label.str, label.len) }
			assert label_key(source, lexer.TokenSpan{ kind: .label_definition, start: end - label.len, end: end }) == '123'
		}
		unsafe { C.munmap(raw, uint(length)) }
		mapped = false
		for i, text in retained {
			assert text == ['AbC', 'AbC', 'xy', 'x"y', 'A'][i % 5]
		}
	}
}
