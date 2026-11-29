module scheme

import math

fn big_text(mut vm VM, source string) string {
	return write(vm.eval(source) or { panic('${source}: ${err}') }) or { panic(err) }
}

fn test_exact_decimal_scale_is_checked_without_saturation_or_integer_overflow() {
	mut vm := new()
	positive := vm.eval('#e1e9999') or { panic(err) }
	text := write(positive) or { panic(err) }
	assert text.len == 10000
	assert text[0] == `1`
	for byte in text[1..] {
		assert byte == `0`
	}
	negative := vm.eval('#e1e-9999') or { panic(err) }
	n, d := negative.as_big_rational() or { panic(err) }
	assert n.str() == '1'
	assert d.str() == text
	assert big_text(mut vm, '#e0e999999999999999999999999999999999999999') == '0'
	for source in ['#e1e4294967296', '#e1e-4294967296', '#e1e9223372036854775807',
		'#e1e-9223372036854775808', '#e1e9223372036854775808', '#e1e99999999999999999999999999999999999'] {
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err is EvalError
		}
		assert big_text(mut vm, '(+ 20 22)') == '42'
	}
	assert vm.eval('#i1e-99999999999999999999999') or { panic(err) }.floating() == 0
	if _ := positive.as_real() {
		assert false
	} else {
		assert err.msg().contains('range')
	}
	assert negative.as_real() or { panic(err) } == 0
}

fn test_big_exact_values_compare_and_share_numerically_without_changing_inputs() {
	mut vm := new()
	assert big_text(mut vm, '(define n 123456789012345678901234567890)
	 (define r 123456789012345678901234567890/987654321098765432109876543211)
	 (list (eqv? n (+ n 0)) (eqv? n (- (- n))) (equal? r (* r 1))
	       (= n 123456789012345678901234567890) (< n (+ n 1))
	       (> n 9223372036854775807) (< (- n) -9223372036854775808)
	       (= (/ n n) 1) (eqv? 9223372036854775808 9223372036854775808.0))') == '(#t #t #t #t #t #t #t #t #f)'
	for _ in 0 .. 3 {
		gc_collect()
		assert big_text(mut vm, 'n') == '123456789012345678901234567890'
		assert big_text(mut vm, '(- (* n -1))') == '123456789012345678901234567890'
	}
	assert big_text(mut vm, '(list (exact-integer? n) (integer? n) (rational? r) (real? r) (number? r) (finite? n) (infinite? r) (nan? n))') == '(#t #t #t #t #t #t #f #f)'
}

fn test_big_powers_keep_exact_exponent_parity_and_f64_signed_zero() {
	mut vm := new()
	assert big_text(mut vm, '(list (expt -1.0 9223372036854775809) (expt -1.0 9223372036854775810) (expt 1.0 -9223372036854775809))') == '(-1.0 1.0 1.0)'
	zero := vm.eval('(expt -0.0 9223372036854775809)') or { panic(err) }
	assert math.f64_bits(zero.floating()) == u64(1) << 63
	for source in ['(expt 0 -9223372036854775809)', '(expt -0.0 -9223372036854775809)',
		'(expt 2 9223372036854775808)'] {
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err is EvalError
		}
	}
}
