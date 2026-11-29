module main

import reader

fn test_public_reader_arena_api() {
	doc := reader.read_all("'(a . b) #(1 2)") or { panic(err) }
	assert doc.forms.len == 2
	root := doc.arena.node(doc.forms[0]) or { panic(err) }
	assert root.kind == .pair
	assert doc.arena.symbol_name(root.car) or { panic(err) } == 'quote'
	vector := doc.arena.node(doc.forms[1]) or { panic(err) }
	assert vector.kind == .vector && vector.count == 2
	value := doc.arena.vector_at(doc.forms[1], 1) or { panic(err) }
	assert doc.arena.raw_text(value) or { panic(err) } == '2'
	assert doc.arena.write(doc.forms[0]) or { panic(err) } == '(quote (a . b))'
}

fn test_public_reader_error_api() {
	if _ := reader.read_all('\n (a .)') {
		assert false
	} else {
		assert err is reader.ReadError
		if err is reader.ReadError {
			assert err.line == 2
			assert err.column == 6
			assert !err.incomplete
		}
	}
}
