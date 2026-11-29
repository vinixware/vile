module scheme

import math
import math.big

// This private constructor owns its two-element array. The public values()
// constructor copies a caller-owned argument array and is unnecessary here.
fn numeric_values(first Value, second Value) Value {
	return payload_value(.multiple, &Vector{ items: [first, second] })
}

fn exact_integer_root(value Value) !Value {
	if !is_exact_integer(value) || exact_sign(value) < 0 {
		return failure('exact-integer-sqrt requires a nonnegative exact integer')
	}
	if value.tag == .big_integer { return big_integer_root(value) }
	k := u64(value.whole())
	s := integer_sqrt(k)
	return numeric_values(integer(i64(s)), integer(i64(k - s * s)))
}

fn number_is_nan(value Value) bool {
	if value.tag == .inexact_complex {
		z := value.inexact_complex_pointer().value
		return math.is_nan(z.re) || math.is_nan(z.im)
	}
	return value.tag == .real && math.is_nan(value.floating())
}

fn negative_number(value Value) bool {
	return if value.tag == .real {
		math.f64_bits(value.floating()) >> 63 != 0
	} else {
		exact_sign(value) < 0
	}
}

fn bounded_integer_input(value Value) ?i64 {
	if value.tag == .big_integer { return none }
	if value.tag == .integer { return value.whole() }
	x := value.floating()
	if x >= f64(exact_min) && x < 9223372036854775808.0 { return i64(x) }
	return none
}

fn signed_division_integer(value u64, negative bool) !Value {
	if negative {
		return integer(if value == u64(1) << 63 { exact_min } else { -i64(value) })
	}
	if value > u64(exact_max) { return owned_big_integer(big.integer_from_u64(value)) }
	return integer(i64(value))
}

fn division_integer(value u64, negative bool, inexact bool) !Value {
	if inexact { return real(if negative { -f64(value) } else { f64(value) }) }
	return signed_division_integer(value, negative)
}

// Callers validate the divisor before entering this arithmetic-only helper.
fn small_integer_division(p Primitive, numerator i64, denominator i64, inexact bool, negative_x bool, negative_y bool) !Value {
	x, divisor := magnitude(numerator), magnitude(denominator)
	mut q, mut r := x / divisor, x % divisor
	qnegative := negative_x != negative_y
	mut rnegative := negative_x
	if p in [.floor_quotient, .floor_divide, .modulo] && r != 0 && qnegative {
		q++
		r = divisor - r
		rnegative = negative_y
	}
	if p in [.quotient, .floor_quotient] { return division_integer(q, qnegative, inexact) }
	if p in [.remainder, .modulo] { return division_integer(r, rnegative, inexact) }
	return numeric_values(division_integer(q, qnegative, inexact)!, division_integer(r, rnegative, inexact)!)
}

fn extended_integer_division(p Primitive, a Value, b Value) !Value {
	if a.tag == .integer && b.tag == .integer {
		x, y := a.whole(), b.whole()
		if y == 0 { return failure('division by zero') }
		// No floating conversions or temporary bignums for exact integer calls.
		return small_integer_division(p, x, y, false, x < 0, y < 0)
	}
	if is_big_exact(a) || is_big_exact(b) { return big_integer_division(p, a, b) }
	return inexact_integer_division(p, a, b)
}

fn inexact_integer_division(p Primitive, a Value, b Value) !Value {
	// Validate both inputs before zero shortcuts or integer casts.
	_ := integer_real(a)!
	y := integer_real(b)!
	if y == 0 { return failure('division by zero') }
	if xsmall := bounded_integer_input(a) {
		if ysmall := bounded_integer_input(b) {
			return small_integer_division(p, xsmall, ysmall, true, negative_number(a), negative_number(b))
		}
	}
	return large_integer_division(p, a, b, p in [.floor_quotient, .floor_divide, .modulo])
}

fn integer_value_big(value Value) big.Integer {
	if value.tag == .big_integer { return value.big_integer_pointer().value }
	if value.tag == .integer { return big.integer_from_i64(value.whole()) }
	if value.floating() == 0 { return big.integer_from_int(0) }
	bits := math.f64_bits(value.floating())
	exponent := int((bits >> 52) & 0x7ff) - 1023 - 52
	mantissa := (bits & u64(0x000fffffffffffff)) | (u64(1) << 52)
	result := if exponent >= 0 {
		big.integer_from_u64(mantissa).left_shift(u32(exponent))
	} else {
		big.integer_from_u64(mantissa >> -exponent)
	}
	return if bits >> 63 != 0 { big_neg_view(result) } else { result }
}

fn inexact_integer_result(value big.Integer, negative_zero bool) !Value {
	if value.signum == 0 { return real(signed_zero(negative_zero)) }
	return real(big_fraction_real(value, big.integer_from_int(1))!)
}

fn large_integer_division(p Primitive, a Value, b Value, floor bool) !Value {
	// Only integral floats beyond signed-64-bit range reach this cold path.
	// Temporary bignums preserve mixed exact/inexact low bits and correctly
	// round quotients/remainders; they do not extend the exact runtime tower.
	x, y := integer_value_big(a), integer_value_big(b)
	mut q, mut r := x.div_mod_checked(y)!
	if floor && r.signum != 0 && r.signum != y.signum {
		q = q - big.integer_from_int(1)
		r = r + y
	}
	if p in [.quotient, .floor_quotient] {
		return inexact_integer_result(q, negative_number(a) != negative_number(b))
	}
	if p in [.remainder, .modulo] { return inexact_integer_result(r, negative_number(a)) }
	return numeric_values(inexact_integer_result(q, negative_number(a) != negative_number(b))!, inexact_integer_result(r, negative_number(a))!)
}

fn logarithm_value(value Value) !f64 {
	if value.tag == .big_rational {
		r := value.big_rational_pointer()
		if r.numerator.signum <= 0 {
			return failure('log result is outside the supported real numbers')
		}
		difference := r.numerator - r.denominator
		complement := if difference.signum < 0 {
			r.denominator + difference
		} else {
			r.denominator - difference
		}
		if complement.signum >= 0 && difference.abs_cmp(complement) <= 0 {
			return math.log1p(big_fraction_real(difference, r.denominator)!)
		}
	}
	if value.tag == .rational {
		n, d := value.as_rational()!
		if n <= 0 { return failure('log result is outside the supported real numbers') }
		difference := n - d
		if magnitude(difference) <= u64(d) / 2 { return math.log1p(rational_real(difference, d)) }
		return math.log(rational_real(n, d))
	}
	x := value.as_real()!
	if x == 0 {
		if value.tag == .real && math.f64_bits(x) >> 63 == 0 { return math.inf(-1) }
		return failure('log result is outside the supported real numbers')
	}
	if x < 0 { return failure('log result is outside the supported real numbers') }
	return math.log(x)
}

fn logarithm(args []Value) !Value {
	if args.len == 1 { return real(logarithm_value(args[0])!) }
	if numeric_compare(args[1], integer(0))! <= 0 || numeric_compare(args[1], integer(1))! == 0 {
		return failure('log base must be positive and different from one')
	}
	return real(logarithm_value(args[0])! / logarithm_value(args[1])!)
}

fn nonfinite_spelling(text string) bool {
	if text.len < 6 { return false }
	start := text.len - 6
	if text[start] !in [`+`, `-`] || text[start + 4] != `.` || text[start + 5] != `0` {
		return false
	}
	return ((text[start + 1] | 0x20) == `i` && (text[start + 2] | 0x20) == `n` && (text[start + 3] | 0x20) == `f`)
		|| ((text[start + 1] | 0x20) == `n` && (text[start + 2] | 0x20) == `a` && (text[start + 3] | 0x20) == `n`)
}

fn read_nonfinite(text string, default_radix int) !Value {
	body := text.len - 6
	mut radix := default_radix
	mut exact := false
	mut prefixes := u8(0)
	mut offset := 0
	for offset < body {
		if offset + 1 >= body || text[offset] != `#` {
			return failure('invalid nonfinite numeric notation')
		}
		prefix := text[offset + 1] | 0x20
		if prefix in [`b`, `o`, `d`, `x`] {
			if prefixes & 1 != 0 { return failure('duplicate radix prefix') }
			prefixes |= 1
			radix = match prefix {
				`b` { 2 }
				`o` { 8 }
				`d` { 10 }
				else { 16 }
			}
		} else if prefix in [`e`, `i`] {
			if prefixes & 2 != 0 { return failure('duplicate exactness prefix') }
			prefixes |= 2
			exact = prefix == `e`
		} else {
			return failure('invalid nonfinite numeric prefix')
		}
		offset += 2
	}
	if radix != 10 || exact {
		return failure('nonfinite notation requires inexact decimal numbers')
	}
	negative := text[body] == `-`
	if (text[body + 1] | 0x20) == `i` { return real(math.inf(if negative { -1 } else { 1 })) }
	return real(math.f64_from_bits(u64(0x7ff8000000000000) | if negative {
		u64(1) << 63
	} else {
		u64(0)
	}))
}

fn nonfinite_notation(value f64) string {
	if math.is_nan(value) {
		return if math.f64_bits(value) >> 63 != 0 { '-nan.0' } else { '+nan.0' }
	}
	return if value < 0 { '-inf.0' } else { '+inf.0' }
}
