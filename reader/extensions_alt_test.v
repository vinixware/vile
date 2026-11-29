module reader

import arena
import lexer

fn extension_alt_written(source string) string {
	d := read_alt(source) or { panic(source + ': ' + err.msg()) }
	assert d.forms.len == 1, source
	return d.arena.write(d.forms[0]) or { panic(err.msg()) }
}

fn test_alt_bytevector_literals_remain_distinct_from_evaluated_vectors() {
	for source in ['#u8(0,127,255)', '#vu8(0 127 255)'] {
		d := read_alt(source) or { panic('${source}: ${err.msg()}') }
		assert d.arena.write(d.forms[0]) or { panic(err.msg()) } == '#u8(0 127 255)'
		assert d.arena.bytevector_length(d.forms[0]) or { panic(err.msg()) } == 3
	}
	assert extension_alt_written('#u8(2/2,#e1.0,1+0i)') == '#u8(2/2 #e1.0 1+0i)'
	assert extension_alt_written('#u8(#;1/2,2/2)') == '#u8(2/2)'
	assert extension_alt_written('1/2') == '(/ 1 2)'
	assert extension_alt_written('#u8(#;{f(1/2),g(2/3)} 4/2)') == '#u8(4/2)'
	assert extension_alt_written('#u8(#;#u8(1/1),2/2)') == '#u8(2/2)'
	assert extension_alt_written('list(#u8(2/2),1/2)') == '(list #u8(2/2) (/ 1 2))'
	assert extension_alt_written('#u8(+0, +127, +255)') == '#u8(+0 +127 +255)'
	assert extension_alt_written('[1,2+3]') == '(vector 1 (+ 2 3))'
	assert extension_alt_written('list(#u8(1,2),#vu8(3))') == '(list #u8(1 2) #u8(3))'
	for source in ['#u8(foo)', '#u8(1+2)', '#u8(1]', '#u8(#1=foo)', '#u8(#1#,#1=foo)'] {
		if _ := read_alt(source) {
			assert false, source
		} else {
			assert !err.msg().is_blank()
		}
	}
}

fn test_alt_graph_literals_keep_cyclic_and_shared_identity() {
	for item in [
		["'#1=(a . #1#)", '(quote #0=(a . #0#))'],
		['#1=#(#1#)', '#0=#(#0#)'],
		["'(#1=|A B|,#1#)", '(quote (#0=|a b| #0#))'],
		["'(#1#,#1=#u8(1,2))", '(quote (#0=#u8(1 2) #0#))'],
		['#u8(#1=1,#1#)', '#u8(#0=1 #0#)'],
	] {
		assert extension_alt_written(item[0]) == item[1], item[0]
	}
	for source in ['#1#', '#1=#1#', "'(#1=1,#01=2)", '#1=1\n#1#'] {
		if _ := read_alt(source) {
			assert false, source
		} else {
			assert err is ReadError
		}
	}
}

fn test_alt_datum_comments_follow_contextual_expressions_and_isolate_labels() {
	for item in [
		['#;1+2\n9', '9'],
		['list(1,#;2+3,4)', '(list 1 4)'],
		['{#;foo(1,2)\n7}', '(begin 7)'],
		['#;#;1\n2\n3', '3'],
		['#u8(1,#;2,3)', '#u8(1 3)'],
		["'(#1=7,#;#1=8,#1#)", '(quote (#0=7 #0#))'],
		['#;#!no-fold-case Foo\nBAR', '#!no-fold-case (vile:statement BAR)'],
	] {
		assert extension_alt_written(item[0]) == item[1], item[0]
	}
	for source in ['#;', '#;#;', '#;foo(', '#;#1#', '#1=#;#1=2\n#1#'] {
		if _ := read_alt(source) {
			assert false, source
		} else {
			assert !err.msg().is_blank()
		}
	}
}

fn test_alt_case_sensitive_keywords_unicode_lines_and_logical_or() {
	assert extension_alt_written('.foo') == '(vile:statement .foo)'
	assert extension_alt_written('..') == '(vile:statement ..)'
	assert extension_alt_written('a || b') == '(or a b)'
	assert extension_alt_written("'||") == '(quote ||)'
	assert extension_alt_written('Ｆoo(Σ)') == '(|ｆoo| |σ|)'
	assert extension_alt_written(r'\x66;n(x){x}') == '(lambda (x) (begin (vile:statement x)))'
	assert extension_alt_written('#!no-fold-case FN(x)') == '#!no-fold-case (FN x)'
	for ending in ['\n', '\r', '\r\n', '\xC2\x85', '\r\xC2\x85', '\xE2\x80\xA8'] {
		d := read_alt('1' + ending + '-2') or { panic(err.msg()) }
		assert d.forms.len == 2
		assert d.arena.node(d.forms[1]) or { panic(err.msg()) }.line == 2
		assert d.arena.write(d.forms[1]) or { panic(err.msg()) } == '-2'
	}
	for value in ['+inf.0', '-inf.0', '+nan.0', '-nan.0'] {
		assert extension_alt_written(value) == value
	}
}

fn test_alt_discarded_scratch_errors_and_retained_data_survive_allocator_release() {
	for source in ['#;foo(', '#;#1#', '#;"\\z"', '#;#u8(foo)'] {
		mut outer := arena.new(chunk_size: 4096)
		outer.push()
		mut message := ''
		if _ := read_alt(source) {
			assert false, source
		} else {
			assert err is ReadError || err is lexer.LexError
			message = err.msg()
		}
		// Replace freed scratch with another independent allocation before use.
		mut overwrite := []u8{len: 10000, init: 0x5a}
		overwrite[0] = 1
		assert !message.is_blank()
		assert message.contains('unterminated') || message.contains('undefined') || message.contains('escape') || message.contains('bytevector')
		outer.pop()
		outer.free()
	}
	d := read_alt('#;foo(' + '1,'.repeat(10000) + '2)\n#1=#(#1#,|A B|)') or { panic(err.msg()) }
	assert d.arena.len() < 10
	assert d.arena.write(d.forms[0]) or { panic(err.msg()) } == '#0=#(#0# |a b|)'
}

fn test_alt_character_names_end_at_unicode_whitespace() {
	for space in ['\xC2\xA0', '\xC2\x85', '\xE2\x80\xA8'] {
		d := read_alt(r'#\space' + space + '42') or { panic(err.msg()) }
		assert d.forms.len == 2
		assert d.arena.character_value(d.forms[0]) or { panic(err.msg()) } == ` `
	}
}
