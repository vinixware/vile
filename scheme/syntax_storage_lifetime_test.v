module scheme

import reader

fn test_finished_generated_storage_keeps_literal_and_frozen_syntax_payloads() {
	mut code := &Code{ doc: reader.read_all('origin') or { panic(err) } }
	origin := code.doc.forms[0]
	private := '\x00private-λ😀'.clone()
	public := 'public-λ😀'.clone()
	symbol := code.syntax_symbol(private, public, origin) or { panic(err) }
	text := code.syntax_atom(string_value('kept λ😀'), origin) or { panic(err) }
	data := code.syntax_vector([symbol, text, symbol], origin) or { panic(err) }
	code.generated.set_alias(private, IdentifierAlias{ binding: SyntaxBinding{ kind: .global, name: public, unbound: true } })
	code.generated.set_global_binding('other'.clone(), SyntaxBinding{ kind: .global, name: 'other'.clone(), unbound: true })
	mut freezer := Builder{ code: code, function: &Function{ code: code } }
	tree, roots := freezer.freeze_syntax([data]) or { panic(err) }
	frozen := wrapped_syntax(&SyntaxObjectData{ tree: tree }, int(roots[0])) or { panic(err) }
	quote := code.syntax_symbol('quote', 'quote', origin) or { panic(err) }
	form := code.syntax_list([quote, data], origin) or { panic(err) }
	// Another header can share the uncompiled arena (as library drivers do).
	// Finishing either reference must leave payloads alive and finish once.
	mut shared := &Code{ doc: code.doc, generated: code.generated }
	function := compile_program(code, [form])
	shared.freeze_syntax_locations()
	code.freeze_syntax_locations()
	gc_collect()
	mut vm := new()
	mut machine := Machine{ function: function }
	result := machine.run(mut vm) or { panic(err) }
	rendered := write(result) or { panic(err) }
	assert rendered == '#(|public-λ😀| "kept λ😀" |public-λ😀|)', rendered
	assert write(syntax_to_datum(frozen) or { panic(err) }) or { panic(err) } == '#(|public-λ😀| "kept λ😀" |public-λ😀|)'
}

fn test_generated_indices_survive_all_four_buffer_growth_paths() {
	mut code := &Code{}
	origin := reader.no_node
	first_symbol := code.syntax_symbol('kept-binding'.clone(), 'kept-public'.clone(), origin) or { panic(err) }
	first_text := code.syntax_atom(string_value('kept text'), origin) or { panic(err) }
	first_vector := code.syntax_vector([first_symbol, first_text], origin) or { panic(err) }
	for i in 0 .. 4096 {
		symbol := code.syntax_symbol('binding-${i}', 'public-${i}', origin) or { panic(err) }
		atom := code.syntax_atom(integer(i), origin) or { panic(err) }
		code.syntax_vector([symbol, atom], origin) or { panic(err) }
	}
	assert code.name(first_symbol) or { panic(err) } == 'kept-binding'
	assert code.vector_at(first_vector, 0) or { panic(err) } == first_symbol
	assert code.vector_at(first_vector, 1) or { panic(err) } == first_text
	assert write(code.datum(first_vector) or { panic(err) }) or { panic(err) } == '#(kept-public "kept text")'
	code.freeze_syntax_locations()
	code.freeze_syntax_locations()
}

fn test_finishing_syntax_label_storage_preserves_copied_name_payloads() {
	mut code := &Code{}
	mut storage := code.syntax_arena()
	storage.set_alias('retained-alias-λ😀'.clone(), IdentifierAlias{})
	storage.set_global_binding('retained-global-λ😀'.clone(), SyntaxBinding{})
	// Retained syntax metadata copies string headers, not the label array.
	alias := text_value(.symbol, storage.alias_labels[0])
	global := text_value(.symbol, storage.global_labels[0])
	code.freeze_syntax_locations()
	gc_collect()
	assert (alias.symbol_name() or { panic(err) }) == 'retained-alias-λ😀'
	assert (global.symbol_name() or { panic(err) }) == 'retained-global-λ😀'
	code.freeze_syntax_locations()
}
