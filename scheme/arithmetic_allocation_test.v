module scheme

import arena
import math

fn test_arithmetic_scalar_dispatch_and_carry_kernels_allocate_no_temporaries() {
	mut region := arena.new()
	defer { region.free() }
	region.push()
	defer { region.pop() }
	fx := [integer(20), integer(22)]
	fl := [real(13.0), real(-2.0)]
	one := [integer(-123)]
	bit := [integer(-123), integer(7)]
	fround := [real(-0.5)]
	before := region.used()
	mut checksum := i64(0)
	for _ in 0 .. 1001 {
		checksum += fixnum_call(.add, fx) or { panic(err) }.whole()
		checksum += bitwise_call(.band, bit) or { panic(err) }.whole()
		checksum += bitwise_call(.bit_count, one) or { panic(err) }.whole()
		checksum += i64(flonum_call(.div0, fl) or { panic(err) }.floating())
		zero := flonum_call(.round, fround) or { panic(err) }
		assert math.f64_bits(zero.floating()) == u64(1) << 63
		low, high := fixnum_carry(.multiply_carry, exact_min, exact_min, -1)
		checksum ^= low ^ high
	}
	assert checksum != 0
	assert region.used() == before
}

fn test_arithmetic_big_queries_borrow_headers_and_preserve_immutable_operands() {
	mut vm := new()
	negative := vm.eval('(- (expt 2 512))') or { panic(err) }
	before_value := negative.big_integer_pointer().value
	mut region := arena.new()
	defer { region.free() }
	region.push()
	defer { region.pop() }
	args := [negative]
	identity := [integer(-1), negative]
	zero := [integer(0), negative]
	before := region.used()
	for _ in 0 .. 50 {
		assert bitwise_call(.bit_count, args) or { panic(err) }.whole() == -513
		assert eqv(bitwise_call(.band, args) or { panic(err) }, negative)
		assert eqv(bitwise_call(.band, identity) or { panic(err) }, negative)
		assert bitwise_call(.band, zero) or { panic(err) }.whole() == 0
		assert bitwise_call(.length, args) or { panic(err) }.whole() == 512
		assert bitwise_call(.first_bit_set, args) or { panic(err) }.whole() == 512
	}
	assert region.used() == before
	assert negative.big_integer_pointer().value == before_value
}
