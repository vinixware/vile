module scheme

import arena
import strings

fn test_runtime_symbol_writing_preserves_exact_names_and_has_readable_spelling() {
	mut vm := new()
	for name, expected in {
		'hello-world!?': 'hello-world!?'
		'@foo':          '@foo'
		'+':             '+'
		'-':             '-'
		'...':           '...'
		'':              '||'
		'123':           '|123|'
		'.':             '|.|'
		'+i':            '|+i|'
		'#true':         '|#true|'
		'a b':           '|a b|'
		'a|b':           r'|a\|b|'
		'a\\b':          r'|a\x5c;b|'
		'a"b':           '|a"b|'
		'a\nb':          r'|a\nb|'
		'a\u0085b':      r'|a\x85;b|'
		'\x00source/x':  r'|\x0;source/x|'
		'MiXeD':         '#!no-fold-case MiXeD'
		'Straße':        '#!no-fold-case |Straße|'
		'Σ':             '#!no-fold-case |Σ|'
		'ς':             '#!no-fold-case |ς|'
		'İ':             '#!no-fold-case |İ|'
		'Ꭰ':             '|Ꭰ|'
		'ꭰ':             '#!no-fold-case |ꭰ|'
		'λ😀':           '|λ😀|'
	} {
		value := text_value(.symbol, name.clone())
		assert write(value) or { panic(err) } == expected, name
		assert write_simple(value) or { panic(err) } == expected, name
		assert write_shared(value) or { panic(err) } == expected, name
		input := vm.open_input_string(expected) or { panic(err) }
		parsed := vm.read(input) or { panic('${name}: ${err}') }
		assert parsed.symbol_name() or { panic(err) } == name, expected
		assert display(value) or { panic(err) } == name
	}
}

fn test_runtime_strings_escape_line_endings_without_normalizing_the_value() {
	mut vm := new()
	for text, expected in {
		'ordinary λ😀':       '"ordinary λ😀"'
		'a"b\\c':             r'"a\"b\\c"'
		'\x00\a\b\t\n\v\f\r': r'"\x0;\a\b\t\n\xb;\xc;\r"'
		'a\r\nb\r\u0085c':    r'"a\r\nb\r\x85;c"'
		'\u0085\u2028\u2029': r'"\x85;\x2028;\x2029;"'
	} {
		value := string_value(text)
		assert write(value) or { panic(err) } == expected
		assert write_simple(value) or { panic(err) } == expected
		assert write_shared(value) or { panic(err) } == expected
		input := vm.open_input_string(expected) or { panic(err) }
		parsed := vm.read(input) or { panic(err) }
		assert parsed.as_string() or { panic(err) } == text
		assert display(value) or { panic(err) } == text
	}
	// All ASCII controls, not only the named ones, retain their exact values.
	for byte in 0 .. 128 {
		if byte >= 32 && byte != 127 { continue }
		text := [u8(byte)].bytestr()
		value := string_value(text)
		spelling := write(value) or { panic(err) }
		input := vm.open_input_string(spelling) or { panic(err) }
		assert vm.read(input) or { panic(err) }.as_string() or { panic(err) } == text
	}
}

fn test_runtime_character_writing_uses_scalar_escapes_for_control_endings() {
	mut vm := new()
	for cp in [rune(0), 7, 9, 10, 13, 32, 40, 92, 120, 127, 0x85, 0x2028, 0x2029, 0x1f600] {
		value := character(cp) or { panic(err) }
		spelling := write(value) or { panic(err) }
		input := vm.open_input_string(spelling) or { panic(err) }
		assert vm.read(input) or { panic(err) }.as_character() or { panic(err) } == cp
		assert display(value) or { panic(err) } == cp.str()
	}
	assert write(character(` `) or { panic(err) }) or { panic(err) } == r'#\space'
	assert write(character(`\n`) or { panic(err) }) or { panic(err) } == r'#\newline'
}

fn test_case_directive_is_emitted_once_through_shared_and_cyclic_output() {
	mut vm := new()
	shared := list([text_value(.symbol, 'lower'), text_value(.symbol, 'MiXeD'),
		text_value(.symbol, 'Straße')])
	value := vector([shared, shared, text_value(.symbol, 'UPPER')])
	for mode in 0 .. 3 {
		text := if mode == 0 {
			write(value) or { panic(err) }
		} else if mode == 1 {
			write_simple(value) or { panic(err) }
		} else {
			write_shared(value) or { panic(err) }
		}
		assert text.count('#!no-fold-case ') == 1, text
		assert text.contains('(lower #!no-fold-case MiXeD |Straße|)'), text
		input := vm.open_input_string(text) or { panic(err) }
		parsed := vm.read(input) or { panic(err) }
		assert equal(value, parsed), text
		if mode == 2 {
			assert parsed.vector_pointer().items[0].pointer() == parsed.vector_pointer().items[1].pointer()
		}
	}
	mut pair := &Pair{ car: text_value(.symbol, 'MiXeD'), cdr: nil_value() }
	cycle := payload_value(.pair, pair)
	pair.cdr = cycle
	text := write(cycle) or { panic(err) }
	assert text == '#0=(#!no-fold-case MiXeD . #0#)'
	input := vm.open_input_string(text) or { panic(err) }
	parsed := vm.read(input) or { panic(err) }
	assert parsed.pair_pointer().cdr.pointer() == parsed.pointer()
	assert parsed.pair_pointer().car.text() == 'MiXeD'
	assert display(cycle) or { panic(err) } == '#0=(MiXeD . #0#)'
}

fn test_prepared_scalar_writing_allocates_only_the_final_output_buffer() {
	mut region := arena.new()
	region.push()
	mut out := strings.new_buffer(512000)
	before := region.used()
	for _ in 0 .. 1000 {
		mut scalar := ScalarPrintState{}
		print_symbol(mut out, 'ordinary-name', mut scalar, false)
		print_symbol(mut out, 'MiXeD', mut scalar, false)
		print_symbol(mut out, '\x00Straße\\|\u2028', mut scalar, false)
		print_symbol(mut out, '', mut scalar, false)
		print_quoted_text(mut out, 'a\r\u0085λ😀\\"\x00', false)
		print_character(mut out, rune(0x1f600), false)
		assert scalar.preserve_case
	}
	assert out.len() > 80000
	assert region.used() == before
	region.pop()
	region.free()
}
