module scheme

import math

fn complex_eval_text(mut vm VM, expression string) string {
	return write(vm.eval(expression) or { panic('${expression}: ${err}') }) or { panic(err) }
}

fn test_complex_exact_arithmetic_canonicalization_constructors_and_predicates() {
	mut vm := new()
	for expression, expected in {
		'(list 1+2i 1-2i +i -i +2i -2i 1+i 1-i)':                                                                                                 '(1+2i 1-2i 0+1i 0-1i 0+2i 0-2i 1+1i 1-1i)'
		'(list (+ 1+2i 3-4i) (- 1+2i 3-4i) (* 1+2i 3-4i) (/ 1+2i 3-4i))':                                                                         '(4-2i -2+6i 11+2i -1/5+2/5i)'
		'(list (+ 1+2i 1-2i) (- +i) (/ +i) (square 2+3i))':                                                                                       '(2 0-1i 0-1i -5+12i)'
		'(list 1+0i 1+0.0i #i1+0i #e1.25-2.5i #xA+Bi)':                                                                                           '(1 1.0 1.0 5/4-5/2i 10+11i)'
		'(list (make-rectangular 1/2 3/4) (real-part 2+3i) (imag-part 2+3i) (imag-part 2.0) (magnitude 3+4i))':                                   '(1/2+3/4i 2 3 0.0 5)'
		'(list (sqrt -1) (sqrt -4) (sqrt -9/16) (sqrt 3+4i) (sqrt -3-4i))':                                                                       '(0+1i 0+2i 0+3/4i 2+1i 1-2i)'
		'(list (expt +i 2) (expt 1+i 3) (expt 1+i -2) (expt +i 18446744073709551619))':                                                           '(-1 -2+2i 0-1/2i 0-1i)'
		'(list (number? +i) (complex? +i) (real? +i) (rational? +i) (integer? +i) (exact? +i) (inexact? #i+i) (real? 1+0.0i) (eqv? 1+0.0i 1.0))': '(#t #t #f #f #f #t #t #t #t)'
		'(list (= 1+2i #i1+2i) (eqv? 1+2i #i1+2i) (equal? 1/2+3/4i 2/4+6/8i) (zero? +i) (finite? +i) (infinite? +i) (nan? +i))':                  '(#t #f #t #f #t #f #f)'
		'(list (exact #i1/2+3/4i) (inexact 1/2+3/4i))':                                                                                           '(1/2+3/4i 0.5+0.75i)'
		'(list (make-polar 2 0) (string->number "#e1@2") #e2@0 #e0@2)':                                                                           '(2.0 #f 2 0)'
	} {
		assert complex_eval_text(mut vm, expression) == expected, expression
	}
}

fn test_complex_libm_extremes_and_selected_r5rs_cuts() {
	mut vm := new()
	for expression in ['(/ 1e308+1e308i 1e308+1e308i)', '(/ 1.7e308+1.7e308i 1.7e308+1.7e308i)',
		'(/ 1e-300+1e-300i 1e-300+1e-300i)',
		'(/ (make-rectangular (inexact (expt 2 -1074)) (inexact (expt 2 -1074))) (make-rectangular (inexact (expt 2 -1074)) (inexact (expt 2 -1074))))'] {
		assert vm.eval(expression) or { panic(err) }.as_real() or { panic(err) } == 1, expression
	}
	for expression, sign in {
		'(asin 2)':  -1
		'(acos 2)':  1
		'(asin -2)': 1
		'(acos -2)': -1
	} {
		z := inexact_complex(vm.eval(expression) or { panic(err) }) or { panic(err) }
		assert z.im * sign > 0, expression
	}
	assert vm.eval('(imag-part (log -1.0-0.0i))') or { panic(err) }.as_real() or { panic(err) } == math.pi
	assert vm.eval('(real-part (atan -2i))') or { panic(err) }.as_real() or { panic(err) } == -math.pi / 2
	assert vm.eval('(real-part (sqrt -2.0))') or { panic(err) }.as_real() or { panic(err) } == 0
	for expression in ['(asin 1e308+1e308i)', '(acos 1e308+1e308i)', '(atan 1e308+1e308i)',
		'(sqrt 1e308+1e308i)', '(log 1.7e308+1.7e308i)'] {
		z := inexact_complex(vm.eval(expression) or { panic(err) }) or { panic(err) }
		assert complex_finite(z), expression
	}
}

fn test_complex_domains_fail_with_typed_eval_errors() {
	mut vm := new()
	for expression in ['(make-rectangular +i 2)', '(make-polar 1 +i)', '(make-rectangular 1)',
		'(real-part)', '(angle 0)', '(angle 0.0)', '(expt 2+3i 1e308+1e308i)',
		'(< 1 (make-rectangular 1 (string->number "+nan.0")))', '(atan +i)', '(atan -i)', '(atan 1 +i)',
		'(< 1 +i)', '(positive? +i)', '(negative? +i)', '(abs +i)', '(max 1 +i)', '(min +i)',
		'(floor +i)', '(ceiling +i)', '(truncate +i)', '(round +i)', '(numerator +i)',
		'(denominator +i)', '(odd? +i)', '(even? +i)', '(quotient +i 2)', '(remainder 2 +i)',
		'(modulo +i 2)', '(gcd +i)', '(lcm +i)', '(rationalize +i 1)', '(exact-integer-sqrt +i)',
		'(/ +i 0)', '(log 0)', '(log +i 0)', '(log +i 1)', '(expt 0 -i)', '#e1@2'] {
		if _ := vm.eval(expression) {
			assert false, expression
		} else {
			assert err is EvalError, '${expression}: ${err.msg()}'
		}
	}
}
