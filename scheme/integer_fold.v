module scheme

import math.big

// A variadic exact sum can temporarily exceed i64 even when its final result
// fits. Two stack limbs suffice: args.len <= max_int and each magnitude <= 2^63,
// so every possible intermediate sum/subtraction fits signed 128 bits. Only the
// all-small fold's overflow path calls this. Canonical small final results need
// no heap storage; larger final results are boxed once after this accumulation.
@[noinline]
fn integer_sum_overflow(args []Value, subtract bool) !Value {
	mut low := u64(0)
	mut high := i64(0)
	for i, arg in args {
		if arg.tag != .integer { return failure('expected an exact small integer') }
		n := arg.whole()
		bits := u64(n)
		before := low
		if subtract && i > 0 {
			low -= bits
			borrow := if before < bits { i64(1) } else { i64(0) }
			high += (if n < 0 { i64(1) } else { i64(0) }) - borrow
		} else {
			low += bits
			carry := if low < before { i64(1) } else { i64(0) }
			high += (if n < 0 { i64(-1) } else { i64(0) }) + carry
		}
	}
	if high == 0 && low <= u64(exact_max) { return integer(i64(low)) }
	if high == -1 && low >= (u64(1) << 63) {
		// Complement first so the signed conversion and subtraction stay in range.
		return integer(-1 - i64(~low))
	}
	return owned_big_integer(big.integer_from_i64(high).left_shift(64) + big.integer_from_u64(low))
}

// After validating all operands, a later zero can settle an overflowing product
// without any big arithmetic. Otherwise promote only along this cold path.
@[noinline]
fn integer_product_overflow(args []Value) !Value {
	mut zero := false
	for arg in args {
		if arg.tag != .integer { return failure('expected an exact small integer') }
		zero = zero || arg.whole() == 0
	}
	if zero { return integer(0) }
	mut product := integer(1)
	for arg in args { product = numeric_multiply(product, arg)! }
	return product
}

fn integer_small_fold(p Primitive, args []Value) !Value {
	mut value := if p == .multiply { i64(1) } else { i64(0) }
	mut start := 0
	if p == .subtract {
		value = args[0].whole()
		start = 1
	}
	for i in start .. args.len {
		value = match p {
			.add {
				small_add(value, args[i].whole()) or { return integer_sum_overflow(args, false) }
			}
			.subtract {
				small_subtract(value, args[i].whole()) or { return integer_sum_overflow(args, true) }
			}
			else {
				small_multiply(value, args[i].whole()) or { return integer_product_overflow(args) }
			}
		}
	}
	return integer(value)
}
