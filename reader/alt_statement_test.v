module reader

fn statement_lowering(source string) string {
	doc := read_alt(source) or { panic(err.msg()) }
	assert doc.forms.len == 1
	return doc.arena.write(doc.forms[0]) or { panic(err.msg()) }
}

fn test_alt_standalone_names_lower_to_conditional_call_statements() {
	for source in ['a', '(a)', '((a))'] {
		assert statement_lowering(source) == '(vile:statement a)'
	}
	assert statement_lowering('{a,b()}') == '(begin (vile:statement a) (b))'
	assert statement_lowering('fn(){a}') == '(lambda () (begin (vile:statement a)))'
}

fn test_alt_statement_calls_do_not_wrap_operands_arguments_or_binding_targets() {
	for source, expected in {
		'a()':        '(a)'
		'b:=a':       '(define b a)'
		'b=a':        '(set! b a)'
		'map(a,xs)':  '(map a xs)'
		'[a,b]':      '(vector a b)'
		'a+b':        '(+ a b)'
		'fn(a){a()}': '(lambda (a) (begin (a)))'
	} {
		assert statement_lowering(source) == expected, source
	}
}

fn test_alt_quoted_statements_and_labels_remain_data() {
	assert statement_lowering("'{a}") == '(quote (begin a))'
	assert statement_lowering("'[a]") == '(quote #(a))'
	assert statement_lowering("'a") == '(quote a)'
	// Forward references inside one literal block still resolve after parsing.
	doc := read_alt("'{#1#, #1=a}") or { panic(err.msg()) }
	assert doc.forms.len == 1
}

fn test_alt_computed_operator_keeps_final_name_as_a_value() {
	assert statement_lowering('x if flag {tick\nadd} else {sub} y') == '((if flag (let () (begin (vile:statement tick) add)) (let () (begin sub))) x y)'
	assert statement_lowering('if flag {a} else {b}') == '(if flag (let () (begin (vile:statement a))) (let () (begin (vile:statement b))))'
}

fn test_alt_implicit_call_statement_retains_name_source_position() {
	doc := read_alt('\n  a') or { panic(err.msg()) }
	root := doc.arena.node(doc.forms[0]) or { panic(err.msg()) }
	assert root.line == 2 && root.column == 3
	assert doc.arena.raw_text(doc.forms[0]) or { panic(err.msg()) } == 'a'
	marker := doc.arena.node(root.car) or { panic(err.msg()) }
	assert marker.abbreviation == .alt_statement
	assert marker.line == 2 && marker.column == 3
}
