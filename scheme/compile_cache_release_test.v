module scheme

import reader

fn test_finished_compile_caches_leave_payloads_alive_and_remain_reusable() {
	mut code := &Code{ doc: reader.read_all('kept #(1 "text") (2 3)')! }
	name := code.name(code.doc.forms[0])!
	value := code.datum(code.doc.forms[1])!
	nodes := code.nodes(code.doc.forms[2])!
	_ := compile_program(code, [])
	assert code.names.len == 0 && code.literals.len == 0 && code.lists.len == 0
	gc_collect()
	assert name == 'kept'
	assert value.vector_pointer().items[1].text() == 'text'
	assert code.node(nodes[0])!.kind == .number
	assert code.name(code.doc.forms[0])! == name
	assert write(code.datum(code.doc.forms[1])!)! == '#(1 "text")'
	assert code.nodes(code.doc.forms[2])!.len == 2
}

fn test_finished_compile_cache_release_preserves_persistent_shared_literals() {
	mut code := &Code{ doc: reader.read_all('#1=(42 . #1#)')! }
	code.enable_datum_graphs()
	value := code.datum(code.doc.forms[0])!
	_ := compile_program(code, [])
	gc_collect()
	assert value.read_only && eqv(value, value.pair_pointer().cdr)
	assert eqv(value, code.datum(code.doc.forms[0])!)
}
