module reader

import strings

fn test_graph_writer_labels_only_reachable_shared_targets_and_terminates_cycles() {
	cases := [
		['#1=(a . #1#)', '#0=(a . #0#)'],
		['#1=#(#1#)', '#0=#(#0#)'],
		['(#1="same" #1#)', '(#0="same" #0#)'],
		['(#1=#u8(1 2) #1#)', '(#0=#u8(1 2) #0#)'],
		['(#1# #1=())', '(#0=() #0#)'],
		['(#1# #1=7)', '(#0=7 #0#)'],
	]
	for item in cases {
		d := read_all(item[0]) or { panic(err.msg()) }
		printed := d.arena.write(d.forms[0]) or { panic(err.msg()) }
		assert printed == item[1]
		again := read_all(printed) or { panic(err.msg()) }
		assert again.arena.write(again.forms[0]) or { panic(err.msg()) } == printed
	}
}

fn test_graph_writer_does_not_flatten_a_shared_proper_list_tail() {
	d := read_all('(#1=(a b) #1#)') or { panic(err.msg()) }
	assert d.arena.write(d.forms[0]) or { panic(err.msg()) } == '(#0=(a b) #0#)'
	tail := read_all('(#1=(a . #2=(b c)) #2#)') or { panic(err.msg()) }
	assert tail.arena.write(tail.forms[0]) or { panic(err.msg()) } == '((a . #0=(b c)) #0#)'
}

fn test_case_directive_and_symbol_escapes_preserve_mixed_graph_names_on_readback() {
	source := r'( #\SPACE #!no-fold-case Foo foo |B A R| |\x0;NAME| #!fold-case Straße)'
	d := read_all(source) or { panic(err.msg()) }
	printed := d.arena.write(d.forms[0]) or { panic(err.msg()) }
	assert printed.starts_with('#!no-fold-case ')
	again := read_all(printed) or { panic(err.msg()) }
	mut left, mut right := d.forms[0], again.forms[0]
	for {
		a := d.arena.node(left) or { panic(err.msg()) }
		b := again.arena.node(right) or { panic(err.msg()) }
		if a.kind == .empty_list {
			assert b.kind == .empty_list
			break
		}
		an := d.arena.node(a.car) or { panic(err.msg()) }
		bn := again.arena.node(b.car) or { panic(err.msg()) }
		assert an.kind == bn.kind
		if an.kind == .symbol {
			assert d.arena.symbol_name(a.car) or { panic(err.msg()) } == again.arena.symbol_name(b.car) or { panic(err.msg()) }
		} else {
			assert d.arena.character_value(a.car) or { panic(err.msg()) } == again.arena.character_value(b.car) or { panic(err.msg()) }
		}
		left = a.cdr
		right = b.cdr
	}
}

fn test_graph_writer_keeps_ordinary_ascii_output_exact_and_flat_tail_space_bounded() {
	d := read_all('(Alpha Beta 1 #TRUE)') or { panic(err.msg()) }
	assert d.arena.write(d.forms[0]) or { panic(err.msg()) } == '(alpha beta 1 #t)'
	long := read_all('#1=(' + 'a '.repeat(100000) + '. #1#)') or { panic(err.msg()) }
	printed := long.arena.write(long.forms[0]) or { panic(err.msg()) }
	assert printed.starts_with('#0=(a a ')
	assert printed.ends_with(' . #0#)')
	assert printed.len == 200010
}

fn test_graph_writer_rejects_deep_forward_graphs_with_a_live_error() {
	mut source := strings.new_builder(32768)
	defer { unsafe { source.free() } }
	source.write_u8(`(`)
	for i in 0 .. 1024 { source.write_string('#${i}=#(#${i + 1}#) ') }
	source.write_string('#1024=0)')
	d := read_all(source.str()) or { panic(err.msg()) }
	if _ := d.arena.write(d.forms[0]) {
		assert false
	} else {
		message := err.msg()
		overwrite := []u8{len: 100000, init: 0x5a}
		assert overwrite[100] == 0x5a
		assert message == 'datum printing nesting limit exceeded'
	}
}
