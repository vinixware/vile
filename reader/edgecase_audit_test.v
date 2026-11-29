module reader

fn edgecase_read(source string, alternate bool) !Document {
	return if alternate { read_alt(source) } else { read_all(source) }
}

fn test_datum_comments_after_dotted_tails_are_intertoken_space_in_both_readers() {
	// R7RS2.2 treats datum comments like whitespace, including the space
	// between the dotted-tail datum and its closing parenthesis.
	for row in [
		['(a . b #;c)', '(a . b)'],
		['(a . b #;c #;d)', '(a . b)'],
		['(a . b #;#;c d)', '(a . b)'],
		['(a #;discard . #;discard b #;discard)', '(a . b)'],
		['(a . (b . c #;inner) #;outer)', '(a b . c)'],
		['(a . () #;#u8(256))', '(a)'],
		['(a . b #;#1=(ignored . #1#))', '(a . b)'],
	] {
		for alternate in [false, true] {
			doc := edgecase_read(row[0], alternate) or { panic('${row[0]}: ${err.msg()}') }
			assert doc.forms.len == 1
			assert doc.arena.write(doc.forms[0]) or { panic(err.msg()) } == row[1]
			assert !doc.arena.has_labels()
		}
	}
}

fn test_dotted_tail_datum_comments_preserve_directives_and_isolate_label_namespaces() {
	for alternate in [false, true] {
		doc := edgecase_read('(HEAD . TAIL #;#!no-fold-case IGNORED) MiXeD', alternate) or { panic(err.msg()) }
		assert doc.forms.len == 2 && !doc.final_fold_case()
		assert doc.arena.write(doc.forms[0]) or { panic(err.msg()) } == '(head . tail)'
		assert doc.arena.symbol_name(edgecase_statement_operand(doc, doc.forms[1], alternate)) or { panic(err.msg()) } == 'MiXeD'
		cyclic := edgecase_read('#1=(a . #1# #;#1=(ignored . #1#))', alternate) or { panic(err.msg()) }
		root := cyclic.arena.canonical_id(cyclic.forms[0]) or { panic(err.msg()) }
		node := cyclic.arena.node(root) or { panic(err.msg()) }
		assert cyclic.arena.canonical_id(node.cdr) or { panic(err.msg()) } == root
		assert cyclic.arena.symbol_name(node.car) or { panic(err.msg()) } == 'a'
		for source in ['#1=(a . #1# #;#2=#1#)', '(a . b #;#1=ignored) #1#'] {
			if _ := edgecase_read(source, alternate) {
				assert false, source
			} else {
				assert err.msg().contains('undefined datum label'), err.msg()
			}
		}
	}
}

fn test_malformed_comments_after_dotted_tails_still_report_the_actual_error() {
	for alternate in [false, true] {
		for source in ['(a . b #;)', '(a . b #;#;c)', '(a . b #;c d)', '(a . b #;#1#)'] {
			if _ := edgecase_read(source, alternate) {
				assert false, source
			} else {
				assert err is ReadError, err.msg()
				if err is ReadError {
					assert !err.incomplete, source
					if source == '(a . b #;c d)' {
						assert err.offset == 11 && err.column == 12, err.msg()
					}
				}
			}
		}
		if _ := edgecase_read('(a . b #;c', alternate) {
			assert false
		} else {
			assert err is ReadError
			if err is ReadError {
				assert err.incomplete
			}
		}
	}
}

fn test_discarded_bytevector_alias_domains_are_resolved_in_their_own_label_scope() {
	for source in [
		'#;#u8(#1=#2# #2=1) kept',
		'#;(#1=1 #u8(#1#)) kept',
		'#;(#1=not-a-number #;#u8(#1=1 #1#)) kept',
	] {
		doc := read_all(source) or { panic('${source}: ${err.msg()}') }
		assert doc.forms.len == 1 && !doc.arena.has_labels()
		assert doc.arena.symbol_name(doc.forms[0]) or { panic(err.msg()) } == 'kept'
	}
	for source in [
		'#;(#1=not-a-number #u8(#1#)) kept',
		'#;#u8(#1=#2# #2=not-a-number) kept',
		'#;(#1=1 #;#u8(#1#)) kept',
	] {
		if _ := read_all(source) {
			assert false, source
		} else {
			assert err is ReadError, err.msg()
		}
	}
}

// The Vile reader now wraps standalone names; inspect the original identifier
// while also checking that the wrapper has exactly its one expected operand.
fn edgecase_statement_operand(doc &Document, id NodeId, alt bool) NodeId {
	if !alt { return id }
	root := doc.arena.node(id) or { panic(err.msg()) }
	assert root.kind == .pair
	head := doc.arena.node(root.car) or { panic(err.msg()) }
	assert head.abbreviation == .alt_statement
	tail := doc.arena.node(root.cdr) or { panic(err.msg()) }
	assert tail.kind == .pair && tail.cdr == nil_node
	return tail.car
}
