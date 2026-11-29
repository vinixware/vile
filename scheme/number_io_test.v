module scheme

import math
import strconv

fn io_number_text(source string) string {
	mut vm := new()
	return write(vm.eval(source) or { panic('${source}: ${err}') }) or { panic(err) }
}

fn test_numerical_strings_support_all_radices_prefix_orders_and_unspecified_digits() {
	for source, expected in {
		'(string->number "3+4i")':                                                            '3+4i'
		'(string->number "100")':                                                             '100'
		'(string->number "100" 16)':                                                          '256'
		'(string->number "#o177" 16)':                                                        '127'
		'(string->number "#e#xA/14" 2)':                                                      '1/2'
		'(string->number "#x#eA/14" 2)':                                                      '1/2'
		'(string->number "#E#XA/14" 2)':                                                      '1/2'
		'(number->string 255 16)':                                                            '"ff"'
		'(number->string -255 16)':                                                           '"-ff"'
		'(number->string 5/8 2)':                                                             '"101/1000"'
		'(string->number "#e1.00000000000000000000000000000000000000")':                      '1'
		'(string->number "#e100000000000000000000000000000/200000000000000000000000000000")': '1/2'
		'(string->number "2/9223372036854775808")':                                           '1/4611686018427387904'
		'(string->number "15##")':                                                            '1500.0'
		'(string->number "#e15##")':                                                          '1500'
		'(string->number "1#.##")':                                                           '10.0'
		'1#':                                                                                 '10.0'
	} {
		assert io_number_text(source) == expected, source
	}
}

fn test_numerical_strings_reject_invalid_spellings_types_and_radices_and_recover() {
	mut vm := new()
	parser := vm.lookup('string->number') or { panic(err) }
	for text in ['', ' ', ' 1', '1 ', '1\n', '1;comment', '1 2', '1x', '1_0', '1/0', '#i0/0', '#e#e1',
		'#x#d1', '#i#e1', '#z10', '#', '#x', '+', '-', '.', '1e', '1e+', '1#2', '1.2#3', '#.2',
		'inf', '#e+inf.0', '#b+nan.0', '+inf.0junk', 'nan', '1e1000000'] {
		result := vm.call(parser, [string_value(text)]) or { panic('${text}: ${err}') }
		assert result.tag == .boolean && !result.is_true(), text
	}
	for source in ['(number->string)', '(number->string #t)', '(number->string 1 3)',
		'(number->string 1 10.0)', '(number->string 1 16 2)', '(string->number)', '(string->number 1)',
		'(string->number "1" 0)', '(string->number "1" 2.0)'] {
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err is EvalError, source
		}
		assert vm.eval('(string->number "42")') or { panic(err) }.as_integer() or { panic(err) } == 42
	}
	formatter := vm.lookup('number->string') or { panic(err) }
	for value in [math.nan(), math.inf(1), math.inf(-1)] {
		text := vm.call(formatter, [real(value)]) or { panic(err) }
		roundtrip := vm.call(parser, [text]) or { panic(err) }
		assert roundtrip.tag == .real
		assert if math.is_nan(value) {
			math.is_nan(roundtrip.floating())
		} else {
			roundtrip.floating() == value
		}
		if _ := vm.call(formatter, [real(value), integer(2)]) {
			assert false
		} else {
			assert err is EvalError
		}
	}
}

fn test_exact_numerical_string_roundtrips_preserve_boundaries_and_normalized_fractions() {
	mut vm := new()
	formatter := vm.lookup('number->string') or { panic(err) }
	parser := vm.lookup('string->number') or { panic(err) }
	for radix in [2, 8, 10, 16] {
		for value in [integer(exact_min), integer(exact_max), integer(0), integer(1), integer(-1),
			rational(exact_min, 3) or { panic(err) },
			rational(exact_max, exact_max - 1) or { panic(err) }] {
			text := vm.call(formatter, [value, integer(radix)]) or { panic(err) }
			for prefix in ['#b', '#o', '#d', '#x', '#B', '#O', '#D', '#X'] {
				assert !text.text().starts_with(prefix), 'no radix prefix in output: ${text.text()}'
			}
			parsed := vm.call(parser, [text, integer(radix)]) or { panic(err) }
			assert eqv(value, parsed), '${radix}: ${text.text()}'
		}
	}
}

fn test_real_numerical_string_roundtrips_preserve_ieee_bits_in_every_radix() {
	mut state := u64(0x123456789abcdef)
	mut patterns := [u64(0), u64(1) << 63, u64(1), u64(0x000fffffffffffff), u64(0x0010000000000000),
		u64(0x3ff0000000000000), u64(0x3fb999999999999a), u64(0x7fefffffffffffff)]
	for _ in 0 .. 512 {
		state ^= state << 13
		state ^= state >> 7
		state ^= state << 17
		if state & u64(0x7ff0000000000000) != u64(0x7ff0000000000000) { patterns << state }
	}
	mut vm := new()
	formatter := vm.lookup('number->string') or { panic(err) }
	parser := vm.lookup('string->number') or { panic(err) }
	for bits in patterns {
		for radix in [2, 8, 10, 16] {
			text := vm.call(formatter, [real(math.f64_from_bits(bits)), integer(radix)]) or { panic(err) }
			if radix == 10 {
				assert text.text().contains('.')
			}
			parsed := vm.call(parser, [text, integer(radix)]) or { panic(err) }
			assert parsed.tag == .real, '${radix}: ${text.text()}'
			assert math.f64_bits(parsed.floating()) == bits, '${radix}: ${text.text()}, ${bits:016x}'
		}
	}
}

fn test_number_conversion_strings_are_fresh_mutable_owned_buffers() {
	mut vm := new()
	for value in ['0', '42', '-9223372036854775808', '1/2', '0.0', '-0.0', '1.0', '0.1', '1.0e100'] {
		for radix in [2, 8, 10, 16] {
			result := vm.eval('(let ((a (number->string ${value} ${radix})) (b (number->string ${value} ${radix})))
				(let ((original (string-copy b))) (string-set! a 0 #\\z) (equal? b original)))') or { panic(err) }
			assert result.is_true(), '${value}, radix ${radix}'
		}
	}
	assert math.f64_bits(vm.eval('(string->number "#i-0/9223372036854775807")') or { panic(err) }.floating()) == u64(1) << 63
	assert vm.eval('(string->number "#i0/9223372036854775807")') or { panic(err) }.floating() == 0
	assert vm.eval('(string->number "-1e-999999999999999999999999999999999")') or { panic(err) }.floating() == 0
}

fn test_exact_literal_boundaries_report_range_errors_instead_of_clamping() {
	mut vm := new()
	for source in ['9223372036854775808', '-9223372036854775809', '#x8000000000000000',
		'#x-8000000000000001', '#b1' + '0'.repeat(63), '#o1000000000000000000000',
		'1/9223372036854775808', '#e9223372036854775808.0', '#e-9223372036854775809.0'] {
		value := vm.eval(source) or { panic(err) }
		assert is_big_exact(value), source
		parser := vm.lookup('string->number') or { panic(err) }
		result := vm.call(parser, [string_value(source)]) or { panic(err) }
		assert eqv(result, value), source
	}
	assert vm.eval('-9223372036854775808') or { panic(err) }.as_integer() or { panic(err) } == exact_min
	assert vm.eval('9223372036854775807') or { panic(err) }.as_integer() or { panic(err) } == exact_max
	assert vm.eval('#e-9223372036854775808.0') or { panic(err) }.as_integer() or { panic(err) } == exact_min
	assert vm.eval('#i9223372036854775808') or { panic(err) }.floating() == 9223372036854775808.0
	assert io_number_text('2/9223372036854775808') == '1/4611686018427387904'
	assert io_number_text('9223372036854775808/9223372036854775808') == '1'
}

fn test_numeric_parsing_matches_independent_fraction_rounding_fixtures() {
	fixture := $embed_file('testdata/numeric_io.tsv').to_string()
	mut vm := new()
	parser := vm.lookup('string->number') or { panic(err) }
	formatter := vm.lookup('number->string') or { panic(err) }
	mut count := 0
	for line in fixture.split_into_lines() {
		if line.len == 0 || line[0] == `#` { continue }
		fields := line.split('\t')
		radix := strconv.atoi(fields[0]) or { panic(err) }
		expected := strconv.parse_uint(fields[2], 16, 64) or { panic(err) }
		value := vm.call(parser, [string_value(fields[1]), integer(radix)]) or { panic(err) }
		assert value.tag == .real, line
		assert math.f64_bits(value.floating()) == expected, line
		decimal := vm.call(formatter, [value]) or { panic(err) }
		minimum := strconv.atoi(fields[3]) or { panic(err) }
		assert decimal_digit_count(decimal.text()) == minimum, '${line}: ${decimal.text()}'
		if count < 80 {
			prefix := match radix {
				2 { '#b' }
				8 { '#o' }
				16 { '#x' }
				else { '' }
			}
			literal := vm.eval(prefix + fields[1]) or { panic('${line}: ${err}') }
			assert literal.tag == .real, line
			assert math.f64_bits(literal.floating()) == expected, line
		}
		count++
	}
	assert count > 1500
}

fn decimal_digit_count(text string) int {
	mut count := 0
	mut last_nonzero := 0
	for byte in text {
		if byte in [`e`, `E`] { break }
		if byte < `0` || byte > `9` { continue }
		if count > 0 || byte != `0` { count++ }
		if byte != `0` { last_nonzero = count }
	}
	return if last_nonzero == 0 { 1 } else { last_nonzero }
}

fn test_inexact_rational_reading_reuses_independent_exact_rounding_cases() {
	fixture := $embed_file('testdata/mixed_numbers.tsv').to_string()
	mut vm := new()
	parser := vm.lookup('string->number') or { panic(err) }
	for line in fixture.split_into_lines() {
		if line.len == 0 || line[0] == `#` { continue }
		fields := line.split('\t')
		text := '#i${fields[0]}/${fields[1]}'
		expected := strconv.parse_uint(fields[4], 16, 64) or { panic(err) }
		value := vm.call(parser, [string_value(text)]) or { panic(err) }
		assert value.tag == .real, line
		assert math.f64_bits(value.floating()) == expected, line
	}
}
