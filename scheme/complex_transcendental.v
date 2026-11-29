module scheme

import math
import math.complex

fn polar_number(radius Value, angle Value) !Value {
	if !is_real_number(radius) || !is_real_number(angle) {
		return failure('polar components must be real numbers')
	}
	r, a := radius.as_real()!, angle.as_real()!
	return owned_inexact_complex(complex.complex(r * math.cos(a), r * math.sin(a)))
}

fn complex_component_call(p Primitive, args []Value, name string) !Value {
	count := if p in [.make_rectangular, .make_polar] { 2 } else { 1 }
	check_arity(name, args.len, count, count)!
	for arg in args { if !is_number(arg) { return failure('expected a number') } }
	return match p {
		.make_rectangular { owned_complex(args[0], args[1])! }
		.make_polar { polar_number(args[0], args[1])! }
		.real_part {
			r, _ := complex_parts(args[0])
			r
		}
		.imag_part {
			_, i := complex_parts(args[0])
			i
		}
		.complex_magnitude { complex_magnitude(args[0])! }
		else { complex_angle(args[0])! }
	}
}

fn complex_number_call(p Primitive, args []Value, name string) !Value {
	match p {
		.inexactp { return boolean(args[0].tag == .inexact_complex) }
		.zero { return boolean(false) }
		.square { return numeric_multiply(args[0], args[0]) }
		.finite {
			return boolean(args[0].tag == .exact_complex || complex_finite(args[0].inexact_complex_pointer().value))
		}
		.infinite {
			if args[0].tag == .exact_complex { return boolean(false) }
			z := inexact_complex(args[0])!
			return boolean(math.is_inf(z.re, 0) || math.is_inf(z.im, 0))
		}
		.nan { return boolean(number_is_nan(args[0])) }
		.exact_to_inexact { return owned_inexact_complex(inexact_complex(args[0])!) }
		.inexact_to_exact { return complex_to_exact(args[0]) }
		.sqrt { return complex_square_root(args[0]) }
		.expt { return complex_power(args[0], args[1]) }
		.log { return complex_logarithm(args) }
		.exp, .sin, .cos, .tan, .asin, .acos, .atan {
			if args.len == 2 { return failure('two-argument atan requires real numbers') }
			return complex_transcendental(p, args[0])
		}
		else { return failure('${name} requires real numbers') }
	}
}

fn complex_square_root(value Value) !Value {
	if !is_nonreal(value) {
		positive := numeric_negate(value)!
		root := positive_root_for_complex(positive)!
		return owned_complex(if root.tag == .real { real(0) } else { integer(0) }, root)
	}
	if value.tag == .exact_complex {
		x, y := complex_parts(value)
		norm := numeric_add(numeric_multiply(x, x)!, numeric_multiply(y, y)!)!
		if m := exact_perfect_root(norm) {
			rr := numeric_divide(numeric_add(m, x)!, integer(2))!
			ii := numeric_divide(numeric_subtract(m, x)!, integer(2))!
			if r := exact_perfect_root(rr) {
				if i := exact_perfect_root(ii) {
					return owned_complex(r, if exact_sign(y) < 0 { numeric_negate(i)! } else { i })
				}
			}
		}
	}
	return owned_inexact_complex(principal_complex_root(inexact_complex(value)!))
}

// Negative scalar roots use the same exact detection as the existing positive
// path, without allocating a singleton argument array or changing that path.
fn positive_root_for_complex(value Value) !Value {
	if value.tag == .real { return real(math.sqrt(value.floating())) }
	if is_big_exact(value) { return big_square_root(value) }
	n, d := value.as_rational()!
	nr, dr := integer_sqrt(u64(n)), integer_sqrt(u64(d))
	if nr * nr == u64(n) && dr * dr == u64(d) { return rational(i64(nr), i64(dr)) }
	return real(math.sqrt(value.as_real()!))
}

fn principal_complex_root(z complex.Complex) complex.Complex {
	return complex_libm(7, complex.complex(z.re, if z.im == 0 { 0.0 } else { z.im }), complex.Complex{})
}

fn principal_complex_log(z complex.Complex) !complex.Complex {
	if z.re == 0 && z.im == 0 { return failure('log is undefined at zero') }
	answer := complex_libm(1, z, complex.Complex{})
	return complex.complex(answer.re, if z.im == 0 && z.re < 0 { math.pi } else { answer.im })
}

fn complex_logarithm(args []Value) !Value {
	z := principal_complex_log(inexact_complex(args[0])!)!
	if args.len == 1 { return owned_inexact_complex(z) }
	base := inexact_complex(args[1])!
	if base.re == 1 && base.im == 0 { return failure('log base must be different from one') }
	return owned_inexact_complex(scaled_complex_divide(z, principal_complex_log(base)!)!)
}

fn complex_power(base Value, exponent Value) !Value {
	if exponent.tag == .big_integer {
		if is_nonreal(base) {
			r, i := complex_parts(base)
			if numeric_equal(r, integer(0)) && (numeric_equal(i, integer(1)) || numeric_equal(i, integer(-1))) {
				n := big_abs_view(exponent.big_integer_pointer().value)
				mut residue := int(n.get_bit(0)) + 2 * int(n.get_bit(1))
				if exponent.big_integer_pointer().value.signum < 0 { residue = (4 - residue) % 4 }
				mut answer := if is_inexact_number(base) { real(1) } else { integer(1) }
				for _ in 0 .. residue { answer = numeric_multiply(answer, base)! }
				return answer
			}
		}
		return failure('exact power exceeds supported computation range')
	}
	if exponent.tag == .integer {
		e := exponent.whole()
		mut power := magnitude(e)
		mut factor := if e < 0 { numeric_divide(integer(1), base)! } else { base }
		mut result := if is_inexact_number(base) { real(1) } else { integer(1) }
		for power != 0 {
			if power & 1 != 0 { result = numeric_multiply(result, factor)! }
			power >>= 1
			if power != 0 { factor = numeric_multiply(factor, factor)! }
		}
		return result
	}
	z, w := inexact_complex(base)!, inexact_complex(exponent)!
	if z.re == 0 && z.im == 0 {
		if w.re == 0 && w.im == 0 {
			return if is_inexact_number(base) || is_inexact_number(exponent) {
				real(1)
			} else {
				integer(1)
			}
		}
		if w.re > 0 {
			return if is_inexact_number(base) || is_inexact_number(exponent) {
				real(0)
			} else {
				integer(0)
			}
		}
		return failure('zero base requires an exponent with positive real part')
	}
	answer := complex_libm(8, z, w)
	if complex_finite(z) && complex_finite(w) && (math.is_nan(answer.re) || math.is_nan(answer.im)) {
		return failure('complex power exceeds supported inexact range')
	}
	return owned_inexact_complex(answer)
}

fn complex_transcendental(p Primitive, value Value) !Value {
	z := inexact_complex(value)!
	if p == .atan && z.re == 0 && math.abs(z.im) == 1 {
		return failure('atan is singular at +i and -i')
	}
	if p == .atan && complex_finite(z) {
		scale := math.max(math.abs(z.re), math.abs(z.im))
		if scale >= 268435456.0 {
			// atan(z) = principal pi/2 - 1/z + O(1/z^3). Above 2^28
			// the omitted term is below one ulp; final results have the usual
			// few-ulp inexact contract, not a universal correct-rounding claim.
			// Reuse the scaled reciprocal's exact fallback for underflow ties:
			// normalizing a tiny component before division can lose a bit that
			// decides whether the final subnormal rounds to zero.
			inverse := scaled_complex_divide(complex.complex(1, 0), z)!
			side := if z.re == 0 { z.im } else { z.re }
			return owned_inexact_complex(complex.complex(math.copysign(math.pi / 2, side) - inverse.re, -inverse.im))
		}
	}
	operation := match p {
		.exp { 0 }
		.sin { 2 }
		.cos { 3 }
		.tan { 4 }
		.asin, .acos { 5 }
		else { 6 }
	}
	mut answer := complex_libm(operation, z, complex.Complex{})
	if p == .atan && answer.im == 0 && z.im != 0 && math.abs(z.im) <= 0.0000000037252902984619140625 && complex_finite(z) {
		// Some libm implementations discard a tiny imaginary argument. In this
		// range atan(x+iy)'s imaginary part is y/(1+x*x) + O(y^3). Evaluate
		// that quotient through the existing scaled/exact division path so a
		// representable subnormal survives; forming x*x can overflow and
		// normalizing y prematurely can round away the deciding bit.
		derivative := scaled_complex_divide(complex.complex(z.im, 0), complex.complex(z.re, 1))!
		answer.im = -derivative.im
	}
	// R5RS uses one value on each cut, without an imaginary signed-zero side.
	// Its inverse formulas give asin(x>1) a negative imaginary component.
	if p in [.asin, .acos] && z.im == 0 && z.re > 1 { answer.im = -math.abs(answer.im) }
	if p == .acos { answer = complex.complex(math.pi / 2 - answer.re, -answer.im) }
	if p == .atan && z.re == 0 && math.abs(z.im) > 1 {
		answer.re = math.copysign(math.pi / 2, z.im)
	}
	if complex_finite(z) && (math.is_nan(answer.re) || math.is_nan(answer.im)) {
		return failure('complex transcendental exceeds supported inexact range')
	}
	return owned_inexact_complex(answer)
}
