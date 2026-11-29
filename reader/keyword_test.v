module reader

import lexer

fn keyword_reader_check(ok bool, message string) {
	if !ok { panic(message) }
}

fn test_keyword_reader_names_comments_directives_unicode_and_escapes() {
	for row in [
		['#:name', 'name'],
		['#:NAME', 'name'],
		['#:ΣTRASSE', 'σtrasse'],
		['#:Straße', 'strasse'],
		['#:||', ''],
		['#:|123|', '123'],
		['#:|Hello World|', 'hello world'],
		[r'#:a\x20;b', 'a b'],
		[r'#:|a\|b\x5c;c|', 'a|b\\c'],
		[r'#:|a\x0;b|', 'a\x00b'],
		['#: name', 'name'],
		['#:; ignored\nname', 'name'],
		['#:#| nested #| block |# comment |# name', 'name'],
		['#:#;12 name', 'name'],
		['#:#;#;a b name', 'name'],
		['#:#;#1=(x . #1#) name', 'name'],
		['#!no-fold-case #:Mixed', 'Mixed'],
		['#:#!no-fold-case Mixed', 'Mixed'],
		['#:#!no-fold-case |Mixed Name|', 'Mixed Name'],
	] {
		doc := read_all(row[0]) or { panic('${row[0]}: ${err}') }
		keyword_reader_check(doc.forms.len == 1, 'one datum: ${row[0]}')
		id := doc.forms[0]
		node := doc.arena.node(id) or { panic(err) }
		keyword_reader_check(node.kind == .keyword, 'keyword kind: ${row[0]}')
		actual := doc.arena.keyword_name(id) or { panic(err) }
		keyword_reader_check(actual == row[1], 'name ${row[0]}: ${actual}')
		printed := doc.arena.write(id) or { panic(err) }
		roundtrip := read_all(printed) or { panic('${printed}: ${err}') }
		keyword_reader_check(roundtrip.arena.keyword_name(roundtrip.forms[0]) or { panic(err) } == row[1], 'roundtrip ${printed}')
	}
}

fn test_keyword_reader_rejects_non_symbols_including_labels_and_validates_discard() {
	for source in ['#:123', '#:1.5', '#:#t', '#:()', '#:#()', '#:"name"', "#:'name", '#:#1=name',
		'(#1=name #:#1#)', '#:#;#1=name #1#', '#:#:name', '#:)', '#;#:123 kept', '#;#:#1=name kept',
		'#;#: kept'] {
		// Last case is valid: the comment consumes keyword #:kept, leaving no datum.
		if source == '#;#: kept' {
			doc := read_all(source) or { panic(err) }
			keyword_reader_check(doc.forms.len == 0, 'comment must consume the keyword')
			continue
		}
		if _ := read_all(source) { panic('accepted ${source}') }
	}
	for source in ['#:', '#: ', '#:#;ignored', '#;#:'] {
		if _ := read_all(source) {
			panic('accepted unfinished ${source}')
		} else {
			keyword_reader_check(err is ReadError, 'reader error for ${source}')
			if err is ReadError { keyword_reader_check(err.incomplete, 'incomplete ${source}') }
		}
	}
}

fn test_keyword_reader_labels_share_keyword_datums_and_comments_emit_no_cells() {
	doc := read_all('(#1=#:name #1# #:other)') or { panic(err) }
	mut parts := []NodeId{}
	mut cursor := doc.forms[0]
	for {
		n := doc.arena.node(cursor) or { panic(err) }
		if n.kind == .empty_list { break }
		keyword_reader_check(n.kind == .pair, 'proper keyword list')
		parts << n.car
		cursor = n.cdr
	}
	keyword_reader_check(parts.len == 3, 'list length')
	for i in 0 .. 2 {
		keyword_reader_check(doc.arena.node(parts[i]) or { panic(err) }.kind == .keyword, 'label kind')
		keyword_reader_check(doc.arena.keyword_name(parts[i]) or { panic(err) } == 'name', 'label name')
	}
	printed := doc.arena.write(doc.forms[0]) or { panic(err) }
	roundtrip := read_all(printed) or { panic(err) }
	keyword_reader_check(roundtrip.arena.write(roundtrip.forms[0]) or { panic(err) } == printed, 'shared keyword print')
	ignored := read_all('#;#:ignored kept') or { panic(err) }
	keyword_reader_check(ignored.arena.len() == 2 && ignored.forms.len == 1, 'discard allocated keyword cells')
	keyword_reader_check(ignored.arena.symbol_name(ignored.forms[0]) or { panic(err) } == 'kept', 'following datum')
	if _ := ignored.arena.keyword_name(ignored.forms[0]) {
		panic('keyword accessor accepted a symbol')
	}
}

fn test_keyword_reader_locations_and_alt_atomic_context() {
	doc := read_all('\n #: #|ignored|#\n name next') or { panic(err) }
	node := doc.arena.node(doc.forms[0]) or { panic(err) }
	keyword_reader_check(node.line == 2 && node.column == 2 && node.start == 2 && node.end == 22, 'keyword source span: ${node}')
	keyword_reader_check(doc.forms.len == 2, 'following source datum remains separate')
	for source in ['#:name', '#: name', '#:#;12 name', '#:||', '#:|space name|', '#:ΣTRASSE',
		'#:#!no-fold-case Mixed'] {
		alt := read_alt(source) or { panic('${source}: ${err}') }
		plain := read_all(source) or { panic(err) }
		keyword_reader_check(alt.forms.len == 1, 'one alt datum')
		keyword_reader_check(alt.arena.keyword_name(alt.forms[0]) or { panic(err) } == plain.arena.keyword_name(plain.forms[0]) or { panic(err) }, 'frontend name parity ${source}')
	}
	for source in ['#:123', '#:#1=name', '#:#t', '#:'] {
		if _ := read_alt(source) { panic('alt accepted ${source}') }
	}
}

fn test_keyword_capacity_estimates_avoid_growth_and_bound_long_scalar_storage() {
	keyword_reader_check(sizeof(Cell) == 32, 'keyword metadata must retain the compact Cell layout')
	for source in ['#:name '.repeat(2000), '(' + '#:name '.repeat(2000) + ')'] {
		mut scanner := lexer.new_scanner(source) or { panic(err) }
		first := scanner.next() or { panic(err) }
		capacity := initial_cell_capacity(source, first)
		doc := read_all(source) or { panic(err) }
		keyword_reader_check(doc.arena.nodes.cap == capacity, 'keyword stream resized its initial cell pool')
	}
	doc := read_all('#:' + 'a'.repeat(100000)) or { panic(err) }
	keyword_reader_check(doc.arena.len() == 3, 'one keyword needs only its atom, name metadata, and sentinel')
	keyword_reader_check(doc.arena.storage_bytes() <= 4096, 'large keyword source caused proportional speculative storage')
}
