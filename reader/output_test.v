module reader

fn test_printed_and_decoded_strings_can_be_freed_without_affecting_the_arena() {
	source := '(MiXeD #(A B)) MiXeD "a\\\"b\\\\c"'
	doc := read_all(source) or { panic(err) }
	for _ in 0 .. 100 {
		printed := doc.arena.write(doc.forms[0]) or { panic(err) }
		name := doc.arena.symbol_name(doc.forms[1]) or { panic(err) }
		decoded := doc.arena.string_value(doc.forms[2]) or { panic(err) }
		assert printed == '(mixed #(a b))'
		assert name == 'mixed'
		assert decoded == 'a"b\\c'
		unsafe {
			printed.free()
			name.free()
			decoded.free()
		}
		assert doc.arena.source_text() == source
	}
}
