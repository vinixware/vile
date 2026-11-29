module lexer

import arena

fn test_keyword_prefix_tokens_preserve_locations_and_name_scanning() {
	mut scanner := new_scanner('\n #:|Mixed Name| #:ΣTRASSE #:#;12 name') or { panic(err) }
	first := scanner.next() or { panic(err) }
	if first.kind != .keyword_prefix || first.start != 2 || first.end != 4 || first.line != 2 || first.column != 2 || first.text('') != '#:' {
		panic('keyword prefix token: ${first}')
	}
	for expected in [TokenKind.identifier, .keyword_prefix, .identifier, .keyword_prefix,
		.datum_comment, .number, .identifier, .eof] {
		token := scanner.next() or { panic(err) }
		if token.kind != expected { panic('expected ${expected}, got ${token}') }
	}
}

fn test_keyword_prefix_scanning_allocates_no_token_or_name_buffers() {
	source := '#:name '.repeat(4096)
	mut region := arena.new()
	region.push()
	mut scanner := new_scanner(source) or { panic(err) }
	before := region.used()
	for _ in 0 .. 4096 {
		prefix := scanner.next() or { panic(err) }
		name := scanner.next() or { panic(err) }
		if prefix.kind != .keyword_prefix || name.kind != .identifier {
			panic('keyword token pair')
		}
	}
	if scanner.next() or { panic(err) }.kind != .eof { panic('keyword scan tail') }
	if region.used() != before { panic('keyword scanner allocated buffers') }
	region.pop()
	region.free()
}
