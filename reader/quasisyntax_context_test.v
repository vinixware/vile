module reader

fn test_vile_syntax_long_forms_share_abbreviation_literal_and_operand_contexts() {
	for source, expected in {
		'syntax([1,2])':                                               '(syntax #(1 2))'
		'quasisyntax([1,unsyntax([2]),unsyntax-splicing(list(3,4))])': '(quasisyntax #(1 (unsyntax (vector 2)) (unsyntax-splicing (list 3 4))))'
		'syntax((a,b))':                                               '(syntax (a b))'
	} {
		doc := read_alt(source) or { panic('${source}: ${err.msg()}') }
		assert doc.forms.len == 1
		assert doc.arena.write(doc.forms[0]) or { panic(err) } == expected, source
	}
}
