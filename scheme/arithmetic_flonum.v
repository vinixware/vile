module scheme

import math
import math.bits

fn flonum_integral(value f64) bool {
	return !math.is_inf(value, 0) && !math.is_nan(value) && math.trunc(value) == value
}

// IEEE decomposition computes the reduced numerator/denominator directly,
// without allocating exact-number temporaries even for subnormal inputs.
fn flonum_fraction(value f64, denominator bool) f64 {
	if math.is_nan(value) { return value }
	if math.is_inf(value, 0) || value == 0 { return if denominator { 1.0 } else { value } }
	raw := math.f64_bits(value)
	encoded := int((raw >> 52) & 0x7ff)
	mut significand := raw & 0xfffffffffffff
	mut exponent := -1074
	if encoded != 0 {
		significand |= u64(1) << 52
		exponent = encoded - 1023 - 52
	}
	zeroes := bits.trailing_zeros_64(significand)
	significand >>= zeroes
	exponent += zeroes
	if denominator { return if exponent < 0 { math.ldexp(1.0, -exponent) } else { 1.0 } }
	absolute := if exponent > 0 { math.ldexp(f64(significand), exponent) } else { f64(significand) }
	return math.copysign(absolute, value)
}

// Exact conversion is a narrow fallback for quotients close enough to integer
// boundaries that rounded x/y cannot certify truncation, and for large quotients.
// The existing canonical exact engine owns all temporary arithmetic.
fn flonum_division_exact(x f64, y f64, centered bool) !(f64, f64) {
	a, b := to_exact(real(x))!, to_exact(real(y))!
	ratio := numeric_divide(a, b)!
	mut quotient := rounded_number(if y > 0 { .floor } else { .ceiling }, ratio)!
	mut remainder := numeric_subtract(a, numeric_multiply(quotient, b)!)!
	absolute_divisor := if y < 0 { numeric_negate(b)! } else { b }
	if centered && numeric_compare(numeric_multiply(remainder, integer(2))!, absolute_divisor)! >= 0 {
		quotient = numeric_add(quotient, integer(if y > 0 { 1 } else { -1 }))!
		remainder = numeric_subtract(remainder, absolute_divisor)!
	}
	q := quotient.as_real() or { return math.nan(), math.nan() }
	r := remainder.as_real() or { return math.nan(), math.nan() }
	// The corrected report permits unspecified flonums when no representable
	// results satisfy the defining equations. Choose NaNs deterministically.
	if numeric_compare(to_exact(real(q))!, quotient)! != 0 || numeric_compare(to_exact(real(r))!, remainder)! != 0 {
		return math.nan(), math.nan()
	}
	return q, if r == 0 { 0.0 } else { r }
}

fn flonum_division(x f64, y f64, centered bool) !(f64, f64) {
	if y == 0 || math.is_nan(x) || math.is_nan(y) || math.is_inf(x, 0) || math.is_inf(y, 0) {
		return math.nan(), math.nan()
	}
	// Every small integral binary64 operand and both results are exact here.
	// This common path calls no arbitrary-precision facility or allocator.
	if math.abs(x) <= 4503599627370496.0 && math.abs(y) <= 4503599627370496.0 && flonum_integral(x) && flonum_integral(y) {
		parts := fixnum_division(i64(x), i64(y), centered)!
		return f64(fixnum_division_quotient(parts)!), f64(parts.remainder)
	}
	ratio := x / y
	absolute := math.abs(ratio)
	fraction := absolute - math.trunc(absolute)
	if absolute >= 4503599627370496.0 || fraction <= 0.000000000001 || fraction >= 0.999999999999 {
		return flonum_division_exact(x, y, centered)
	}
	mut quotient := math.trunc(ratio)
	mut remainder := math.fmod(x, y)
	if remainder < 0 {
		original := remainder
		remainder += math.abs(y)
		virtual := remainder - original
		residual := (original - (remainder - virtual)) + (math.abs(y) - virtual)
		if residual != 0 { return flonum_division_exact(x, y, centered) }
		quotient -= math.copysign(1.0, y)
	}
	if remainder >= math.abs(y) { return flonum_division_exact(x, y, centered) }
	if centered && remainder >= math.abs(y) - remainder {
		remainder -= math.abs(y)
		quotient += math.copysign(1.0, y)
	}
	return if quotient == 0 { 0.0 } else { quotient }, if remainder == 0 { 0.0 } else { remainder }
}

fn flonum_call(op FlonumOperation, args []Value) !Value {
	name := flonum_native_descriptors[int(op)].name
	minimum, maximum := match op {
		.add, .multiply { 0, -1 }
		.eq, .lt, .le, .gt, .ge { 2, -1 }
		.max, .min, .subtract, .divide { 1, -1 }
		.log, .atan { 1, 2 }
		.div_and_mod, .div, .mod, .div0_and_mod0, .div0, .mod0, .expt { 2, 2 }
		else { 1, 1 }
	}
	check_arity(name, args.len, minimum, maximum)!
	if op == .flonump { return boolean(args[0].tag == .real) }
	if op == .real_to_flonum { return real(args[0].as_real()!) }
	if op == .fixnum_to_flonum {
		if args[0].tag != .integer { return failure('${name} requires a fixnum') }
		return real(f64(args[0].whole()))
	}
	for value in args { if value.tag != .real { return failure('${name} requires flonums') } }
	if op in [.eq, .lt, .le, .gt, .ge] {
		mut result := true
		for index in 1 .. args.len {
			a, b := args[index - 1].floating(), args[index].floating()
			result = result && match op {
				.eq { a == b }
				.lt { a < b }
				.le { a <= b }
				.gt { a > b }
				else { a >= b }
			}
		}
		return boolean(result)
	}
	if op in [.add, .multiply, .subtract, .divide] {
		mut result := if op == .multiply { 1.0 } else { 0.0 }
		mut start := 0
		if op in [.subtract, .divide] {
			result = args[0].floating()
			start = 1
			if args.len == 1 { return real(if op == .subtract { -result } else { 1.0 / result }) }
		} else if args.len > 0 {
			result = args[0].floating()
			start = 1
		}
		for index in start .. args.len {
			value := args[index].floating()
			result = match op {
				.add { result + value }
				.multiply { result * value }
				.subtract { result - value }
				else { result / value }
			}
		}
		return real(result)
	}
	x := args[0].floating()
	if op in [.max, .min] {
		mut result := x
		for value in args {
			n := value.floating()
			if math.is_nan(n) { return value }
			if math.is_nan(result) { continue }
			if n == 0 && result == 0 {
				negative := if op == .min {
					math.signbit(n) || math.signbit(result)
				} else {
					math.signbit(n) && math.signbit(result)
				}
				result = signed_zero(negative)
			} else if (op == .max && n > result) || (op == .min && n < result) {
				result = n
			}
		}
		return real(result)
	}
	if op in [.integerp, .zerop, .positivep, .negativep, .oddp, .evenp, .finitep, .infinitep, .nanp] {
		if op in [.oddp, .evenp] && !flonum_integral(x) {
			return failure('${name} requires integer-valued finite flonums')
		}
		return boolean(match op {
			.integerp { flonum_integral(x) }
			.zerop { x == 0 }
			.positivep { x > 0 }
			.negativep { x < 0 }
			.oddp { math.fmod(x, 2) != 0 }
			.evenp { math.fmod(x, 2) == 0 }
			.finitep { !math.is_inf(x, 0) && !math.is_nan(x) }
			.infinitep { math.is_inf(x, 0) }
			else { math.is_nan(x) }
		})
	}
	if op in [.div_and_mod, .div, .mod, .div0_and_mod0, .div0, .mod0] {
		q, r := flonum_division(x, args[1].floating(), op in [.div0_and_mod0, .div0, .mod0])!
		if op in [.div, .div0] { return real(q) }
		if op in [.mod, .mod0] { return real(r) }
		return numeric_values(real(q), real(r))
	}
	mut result := f64(0)
	match op {
		.abs { result = math.abs(x) }
		.numerator { result = flonum_fraction(x, false) }
		.denominator { result = flonum_fraction(x, true) }
		.floor { result = math.floor(x) }
		.ceiling { result = math.ceil(x) }
		.truncate { result = math.trunc(x) }
		.round { result = math.round_to_even(x) }
		.exp { result = math.exp(x) }
		.log {
			result = if args.len == 1 {
				math.log(x)
			} else {
				math.log(x) / math.log(args[1].floating())
			}
		}
		.sin { result = math.sin(x) }
		.cos { result = math.cos(x) }
		.tan { result = math.tan(x) }
		.asin { result = math.asin(x) }
		.acos { result = math.acos(x) }
		.atan {
			result = if args.len == 1 { math.atan(x) } else { math.atan2(x, args[1].floating()) }
		}
		.sqrt { result = math.sqrt(x) }
		.expt { result = math.pow(x, args[1].floating()) }
		else { result = x }
	}
	return real(result)
}
