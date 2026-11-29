module scheme

import math

fn test_nonfinite_string_notations_roundtrip_with_prefixes_and_case_without_changing_the_reader() {
	mut vm := new()
	parser := vm.lookup('string->number') or { panic(err) }
	formatter := vm.lookup('number->string') or { panic(err) }
	for spelling in ['+inf.0', '-inf.0', '+nan.0', '-nan.0', '+INF.0', '#i+inf.0', '#d-iNF.0',
		'#d#i+nan.0', '#I#D-NAN.0'] {
		value := vm.call(parser, [string_value(spelling)]) or { panic(err) }
		assert value.tag == .real, spelling
		notation := vm.call(formatter, [value]) or { panic(err) }
		assert notation.text() == nonfinite_notation(value.floating()), spelling
		assert write(value) or { panic(err) } == notation.text(), spelling
		roundtrip := vm.call(parser, [notation]) or { panic(err) }
		assert roundtrip.tag == .real
		assert math.f64_bits(roundtrip.floating()) == math.f64_bits(value.floating()), spelling
	}
	assert vm.call(parser, [string_value('#d+inf.0'), integer(2)]) or { panic(err) }.tag == .real
	for spelling in ['inf', 'inf.0', 'nan.0', 'nan', '+inf', '++inf.0', ' +inf.0', '+inf.0 ', '#e+inf.0',
		'#e-nan.0', '#b+inf.0', '#x+nan.0', '#d#d+inf.0', '#i#i-nan.0', '#i#e+inf.0', '#x#d+inf.0',
		'#q+inf.0', '+inf.0junk', '1/+inf.0'] {
		value := vm.call(parser, [string_value(spelling)]) or { panic(err) }
		assert value.tag == .boolean && !value.is_true(), spelling
	}
	for radix in [2, 8, 16] {
		value := vm.call(parser, [string_value('+inf.0'), integer(radix)]) or { panic(err) }
		assert value.tag == .boolean && !value.is_true()
	}
}

fn test_nonfinite_numeric_predicates_and_ieee_operations_have_defined_results() {
	mut vm := new()
	vm.eval('(define inf (string->number "+inf.0")) (define nan (string->number "+nan.0"))') or { panic(err) }
	for source in ['(infinite? inf)', '(nan? nan)', '(not (finite? inf))', '(not (finite? nan))',
		'(finite? 9223372036854775807)', '(finite? 1/3)', '(not (nan? inf))', '(not (infinite? nan))',
		'(not (= nan nan))', '(not (< 0 nan))', '(not (> nan 0))', '(not (<= nan nan))',
		'(not (>= nan nan))', '(not (zero? nan))', '(not (positive? nan))', '(not (negative? nan))',
		'(nan? (sqrt nan))', '(nan? (max 1 nan))', '(nan? (min nan 1))', '(nan? (* 0.0 inf))',
		'(infinite? (exp 1000))', '(infinite? (log 0.0))'] {
		assert vm.eval(source) or { panic('${source}: ${err}') }.is_true(), source
	}
	assert write(vm.eval('(log 0.0)') or { panic(err) }) or { panic(err) } == '-inf.0'
	for source in ['(exact inf)', '(exact nan)', '(floor/ inf 1)', '(truncate/ 1 nan)',
		'(= nan "wrong")', '(max nan #t)', '(log -0.0)', '(number->string inf 16)'] {
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err is EvalError, '${source}: ${err}'
		}
		assert vm.eval('42') or { panic(err) }.whole() == 42
	}
}

fn test_multiple_numeric_results_own_their_storage_and_logarithms_keep_near_one_precision() {
	mut vm := new()
	value := vm.eval('(exact-integer-sqrt 5)') or { panic(err) }
	mut returned := value.as_values()
	returned[0] = integer(99)
	assert value.as_values()[0].whole() == 2
	assert vm.eval('(call-with-values (lambda () (floor/ -5 2)) (lambda (q r) (+ (* q 2) r)))') or { panic(err) }.whole() == -5
	near := vm.eval('(log 10000000000000001/10000000000000000)') or { panic(err) }
	assert near.floating() > 0
	assert math.abs(near.floating() / 1e-16 - 1) < 1e-14
	assert math.abs((vm.eval('(log 10000000000000001/10000000000000000 10000000000000001/10000000000000000)') or { panic(err) }).floating() - 1) < 1e-14
}

fn test_nonfinite_number_to_string_returns_independent_mutable_storage() {
	mut vm := new()
	assert write(vm.eval('(define inf (string->number "+inf.0"))
	 (define first (number->string inf)) (define second (number->string inf))
	 (string-set! first 0 #\\x) (list first second (number->string inf))') or { panic(err) }) or { panic(err) } == '("xinf.0" "+inf.0" "+inf.0")'
}

fn test_nonfinite_port_output_and_dynamic_calls_from_vile_syntax_share_numeric_values() {
	mut vm := new()
	value := vm.eval('(define inf (string->number "+inf.0")) (define nan (string->number "+nan.0"))
	 (define p (open-output-string)) (write inf p) (display nan p) (get-output-string p)') or { panic(err) }
	assert value.text() == '+inf.0+nan.0'
	assert vm.eval_alt('infinite?(string->number("+inf.0"))') or { panic(err) }.is_true()
	// Slash remains an infix operator in the alternate frontend. Callable
	// values remain shared; a host or datum eval can supply a local alias.
	result := vm.eval_alt('floor-pair:=eval(string->symbol("floor/"),interaction-environment())\ncall-with-values(fn(){floor-pair(-5,2)},list)') or { panic(err) }
	assert write(result) or { panic(err) } == '(-3 1)'
}
