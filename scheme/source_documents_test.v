module scheme

import reader

fn test_virtual_source_ranges_share_reader_arenas_and_preserve_atomic_and_vector_data() {
	doc := reader.read_all('original') or { panic(err) }
	mut code := &Code{ doc: doc, source_path: '/virtual/main.scm' }
	extra := reader.read_all('\n(foo 1 #t "MiX" #(2 bar ()) ())') or { panic(err) }
	forms := code.add_source(extra, '/virtual/body.scm', doc.forms[0]) or { panic(err) }
	assert code.doc.arena.len() == doc.arena.len()
	assert forms[0] >= doc.arena.len()
	assert write(code.datum(forms[0]) or { panic(err) }) or { panic(err) } == '(foo 1 #t "MiX" #(2 bar ()) ())'
	assert code.name(code.node(forms[0]) or { panic(err) }.car) or { panic(err) } == 'foo'
	assert code.source_file(forms[0]) == '/virtual/body.scm'
	cause := code.source_failure(forms[0], failure('sample'))
	assert cause is EvalError
	if cause is EvalError {
		assert cause.line == 2 && cause.source_path == '/virtual/body.scm'
	}
	mut child := &Code{ doc: doc, source_path: code.source_path, sources: code.sources }
	mut importer := SourceImporter{ parent: code, code: child }
	assert importer.import_form(forms[0]) or { panic(err) } == forms[0]
	assert isnil(child.generated)
	assert write(child.datum(forms[0]) or { panic(err) }) or { panic(err) } == '(foo 1 #t "MiX" #(2 bar ()) ())'
}

fn test_empty_documents_and_nil_datums_have_disjoint_virtual_ranges() {
	mut code := &Code{}
	assert code.add_source(reader.read_all('') or { panic(err) }, '/virtual/empty.scm', reader.no_node) or { panic(err) }.len == 0
	nil_forms := code.add_source(reader.read_all('()') or { panic(err) }, '/virtual/nil.scm', reader.no_node) or { panic(err) }
	assert nil_forms[0] > reader.nil_node
	assert code.node(nil_forms[0]) or { panic(err) }.kind == .empty_list
	assert code.source_file(nil_forms[0]) == '/virtual/nil.scm'
	forms := code.add_source(reader.read_all('(a b)') or { panic(err) }, '/virtual/list.scm', reader.no_node) or { panic(err) }
	assert code.source_file(forms[0]) == '/virtual/list.scm'
	assert write(code.datum(forms[0]) or { panic(err) }) or { panic(err) } == '(a b)'
}

fn test_inclusion_cycles_follow_ancestry_while_repeated_sibling_inclusions_are_allowed() {
	root := reader.read_all('root') or { panic(err) }
	part := reader.read_all('part') or { panic(err) }
	mut code := &Code{ doc: root, source_path: '/virtual/root.scm' }
	first := code.add_source(part, '/virtual/first.scm', root.forms[0]) or { panic(err) }
	second := code.add_source(part, '/virtual/second.scm', first[0]) or { panic(err) }
	for path in ['/virtual/root.scm', '/virtual/first.scm', '/virtual/second.scm'] {
		if _ := code.add_source(part, path, second[0]) {
			assert false
		} else {
			assert err.msg().contains('cyclic source inclusion')
		}
	}
	assert code.add_source(part, '/virtual/first.scm', root.forms[0]) or { panic(err) }.len == 1
}
