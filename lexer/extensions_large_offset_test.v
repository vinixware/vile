module lexer

$if linux {
	#include <sys/mman.h>
}

fn test_token_spelling_copies_exact_fullwidth_windows_at_max_i32() {
	$if linux && amd64 {
		length := int(2147483648) + 8192
		raw := unsafe { C.mmap(nil, uint(length), i32(3), i32(0x22), i32(-1), 0) }
		assert raw != voidptr(-1)
		mut mapped := true
		defer { if mapped { unsafe { C.munmap(raw, uint(length)) } } }
		source := unsafe { (&char(raw)).vstring_literal_with_len(length) }
		mut retained := []string{}
		for end in [int(2147483646), 2147483647, 2147483648, 2147483680] {
			for item in [
				TokenSpan{ kind: .identifier, start: end - 3, end: end },
				TokenSpan{ kind: .boolean, start: end - 5, end: end },
				TokenSpan{ kind: .label_definition, start: end - 5, end: end },
			] {
				spelling := match item.kind {
					.identifier { 'AbC' }
					.boolean { '#TRUE' }
					else { '#123=' }
				}
				unsafe {
					vmemcpy((&u8(raw)) + item.start, spelling.str, spelling.len)
					(&u8(raw))[end] = `!`
				}
				copied := item.text(source)
				assert copied == spelling
				assert copied.str != unsafe { (&u8(raw)) + item.start }
				retained << copied
				if item.kind == .identifier {
					unsafe { (&u8(raw))[end] = ` ` }
					mut cursor := Scanner{ source: source, pos: item.start, column: item.start + 1 }
					token := cursor.next() or { panic(err.msg()) }
					assert token.start == item.start && token.end == end && token.column == item.start + 1
				}
			}
			unsafe { (&u8(raw))[end - 1] = `[` }
			assert AltToken{ span: TokenSpan{ kind: .lparen, start: end - 1, end: end }, bracket: true }.text(source) == '['
		}
		// The fused escaped-string bridge must retain full-width absolute offsets
		// while its native kernel borrows only the remaining bounded byte window.
		for start in [int(2147483631), 2147483646, 2147483647, 2147483648] {
			content := r'a\\\"'.repeat(19)
			spelling := '"' + content + '" kept'
			unsafe { vmemcpy((&u8(raw)) + start, spelling.str, spelling.len) }
			assert string_legacy_run_end(source, start + 1) == start + content.len + 1
			mut scanner := Scanner{ source: source, pos: start, column: start + 1 }
			token := scanner.next() or { panic(err.msg()) }
			assert token.start == start && token.end == start + content.len + 2
			assert token.column == start + 1 && scanner.token_flags() == 0
		}
		unsafe { C.munmap(raw, uint(length)) }
		mapped = false
		for i, text in retained {
			assert text == ['AbC', '#TRUE', '#123='][i % 3]
		}
	}
}
