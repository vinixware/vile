module scheme

import math
import strconv

fn numeric_reference_input(kind string, text string) Value {
	if kind == 'i' { return integer(strconv.parse_int(text, 10, 64) or { panic(err) }) }
	return real(math.f64_from_bits(strconv.parse_uint(text, 16, 64) or { panic(err) }))
}

fn assert_numeric_reference(value Value, expected string, context string) {
	assert expected != 'overflow', context
	if expected.starts_with('i:') {
		assert is_exact_integer(value), context
		assert write(value) or { panic(err) } == expected[2..], context
	} else {
		assert value.tag == .real, context
		assert math.f64_bits(value.floating()) == strconv.parse_uint(expected[2..], 16, 64) or { panic(err) }, context
	}
}

fn test_extended_integer_division_matches_independent_exact_integer_references() {
	mut vm := new_with_options(Options{ max_steps: 0 }) or { panic(err) }
	names := ['truncate-quotient', 'truncate-remainder', 'floor-quotient', 'floor-remainder',
		'truncate/', 'floor/']
	mut functions := []Value{len: names.len}
	for i, name in names { functions[i] = vm.lookup(name) or { panic(err) } }
	mut count := 0
	mut args := []Value{len: 2}
	for line in $embed_file('testdata/extended_division.tsv').to_string().split_into_lines() {
		if line == '' || line[0] == `#` { continue }
		fields := line.split('\t')
		args[0] = numeric_reference_input(fields[0], fields[1])
		args[1] = numeric_reference_input(fields[2], fields[3])
		for i, procedure in functions {
			qfield := if i == 4 { 4 } else { 6 }
			field := if i < 4 { 4 + i } else { qfield }
			context := '${names[i]} ${line}'
			result := vm.call(procedure, args) or {
				assert fields[field] == 'overflow', '${context}: ${err}'
				assert err.msg().contains('overflow'), context
				continue
			}
			if i < 4 {
				assert_numeric_reference(result, fields[field], context)
			} else {
				assert result.tag == .multiple, context
				values := result.as_values()
				assert values.len == 2, context
				assert_numeric_reference(values[0], fields[qfield], context)
				assert_numeric_reference(values[1], fields[qfield + 1], context)
			}
		}
		count++
	}
	assert count > 2000
}

fn test_exact_integer_square_roots_match_independent_integer_references() {
	mut vm := new()
	procedure := vm.lookup('exact-integer-sqrt') or { panic(err) }
	mut count := 0
	for line in $embed_file('testdata/extended_sqrt.tsv').to_string().split_into_lines() {
		if line == '' || line[0] == `#` { continue }
		fields := line.split('\t')
		result := vm.call(procedure, [integer(strconv.parse_int(fields[0], 10, 64) or { panic(err) })]) or { panic('${line}: ${err}') }
		values := result.as_values()
		assert values.len == 2
		assert_numeric_reference(values[0], 'i:' + fields[1], line)
		assert_numeric_reference(values[1], 'i:' + fields[2], line)
		count++
	}
	assert count > 600
}

fn test_new_numeric_names_values_and_standard_library_exports_share_existing_semantics() {
	mut vm := new()
	for source, expected in {
		'(list (exact 3.5) (inexact 7/2) (square -3) (square 2/3))':                                                                                                     '(7/2 3.5 9 4/9)'
		'(list (exact-integer? 3) (exact-integer? 3.0) (exact-integer? 1/2) (exact-integer? #f) (exact-integer? (quote a)))':                                            '(#t #f #f #f #f)'
		'(call-with-values (lambda () (exact-integer-sqrt 5)) list)':                                                                                                    '(2 1)'
		'(define-values (s r) (exact-integer-sqrt 9223372036854775807)) (list s r)':                                                                                     '(3037000499 5928526806)'
		'(call-with-values (lambda () (floor/ -5 2)) list)':                                                                                                             '(-3 1)'
		'(call-with-values (lambda () (truncate/ -5.0 -2)) list)':                                                                                                       '(2.0 -1.0)'
		'(list (= (truncate-remainder 9007199254740993 9007199254740992.0) 1.0) (= (floor-remainder -9007199254740993 9007199254740992.0) (inexact 9007199254740991)))': '(#t #t)'
		'(import (scheme base) (scheme inexact)) (list (square 7) (finite? 1/3) (infinite? 1) (nan? 0))':                                                                '(49 #t #f #f)'
	} {
		actual := write(vm.eval(source) or { panic('${source}: ${err}') }) or { panic(err) }
		assert actual == expected, '${source}: ${actual}'
	}
	assert math.abs((vm.eval('(log 8 2)') or { panic(err) }).floating() - 3.0) < 1e-14
	negative_base := inexact_complex(vm.eval('(log 8 -2)') or { panic(err) }) or { panic(err) }
	denominator := math.log(2) * math.log(2) + math.pi * math.pi
	assert math.abs(negative_base.re - math.log(8) * math.log(2) / denominator) < 1e-14
	assert math.abs(negative_base.im + math.log(8) * math.pi / denominator) < 1e-14
	assert vm.eval_alt('square(6)+floor-quotient(13,2)') or { panic(err) }.whole() == 42
}

fn test_new_numeric_procedures_reject_invalid_arguments_and_recover() {
	mut vm := new()
	for source in ['(exact)', '(inexact #f)', '(exact-integer? 1 2)', '(exact-integer-sqrt -1)',
		'(exact-integer-sqrt 4.0)', '(exact-integer-sqrt 3/2)', '(square #f)', '(floor/ 1 0)',
		'(truncate/ 1 0.0)', '(floor-quotient 3/2 1)', '(floor-remainder 1 1.5)', '(log 8 1)',
		'(finite? #t)', '(nan? (quote a))'] {
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err is EvalError, '${source}: ${err}'
		}
		assert vm.eval('42') or { panic(err) }.whole() == 42
	}
}
