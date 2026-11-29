module reader

fn test_syntax_abbreviations_expand_to_normal_forms_without_new_cell_types() {
	for source, expected in {
		"#'x":            '(syntax x)'
		'#`(a #,b #,@c)': '(quasisyntax (a (unsyntax b) (unsyntax-splicing c)))'
		"#'#'x":          '(syntax (syntax x))'
		"'#'x":           '(quote (syntax x))'
	} {
		doc := read_all(source) or { panic(err) }
		assert doc.forms.len == 1
		assert doc.arena.write(doc.forms[0]) or { panic(err) } == expected
	}
	short := read_all("#'x") or { panic(err) }
	ordinary := read_all("'x") or { panic(err) }
	assert short.arena.len() == ordinary.arena.len()
	assert sizeof(Cell) == 32
}

fn test_syntax_abbreviations_preserve_locations_fold_directives_and_commented_datum_isolation() {
	doc := read_all("#!no-fold-case\n  #'MiXeD #;#`(discard #,x #,@y) #'KePt") or { panic(err) }
	assert doc.forms.len == 2
	assert doc.arena.write(doc.forms[0]) or { panic(err) } == '#!no-fold-case (syntax MiXeD)'
	assert doc.arena.write(doc.forms[1]) or { panic(err) } == '#!no-fold-case (syntax KePt)'
	first := doc.arena.node(doc.forms[0]) or { panic(err) }
	prefix := doc.arena.node(first.car) or { panic(err) }
	assert prefix.line == 2 && prefix.column == 3
	assert doc.arena.symbol_name(first.car) or { panic(err) } == 'syntax'
	assert !doc.final_fold_case()
}

fn test_syntax_abbreviations_keep_shared_and_cyclic_graph_data() {
	doc := read_all("#1=#'(#1#)") or { panic(err) }
	assert doc.arena.has_labels()
	text := doc.arena.write(doc.forms[0]) or { panic(err) }
	reread := read_all(text) or { panic(err) }
	assert reread.arena.has_labels()
	assert reread.arena.write(reread.forms[0]) or { panic(err) } == text
}

fn test_syntax_abbreviations_report_incomplete_data_and_lower_in_vile_mode() {
	for source in ["#'", '#`', '#,', '#,@', "#;#'", "#'("] {
		if _ := read_all(source) {
			assert false, source
		} else {
			assert err is ReadError
			assert err.incomplete, '${source}: ${err.msg()}'
		}
	}
	doc := read_alt("#'(a,b) #`(a,#,b,#,@c)") or { panic(err) }
	assert doc.forms.len == 2
	assert doc.arena.write(doc.forms[0]) or { panic(err) } == '(syntax (a b))'
	assert doc.arena.write(doc.forms[1]) or { panic(err) } == '(quasisyntax (a (unsyntax b) (unsyntax-splicing c)))'
}
