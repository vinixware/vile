module scheme

import arena
import math

fn test_prepared_scalar_bytevector_operations_allocate_no_operation_storage() {
	mut region := arena.new()
	defer { region.free() }
	region.push()
	defer { region.pop() }
	mut vm := new()
	b := bytevector([]u8{len: 32})
	big_order := text_value(.symbol, 'big')
	little_order := text_value(.symbol, 'little')
	store16 := [b, integer(1), integer(32767), big_order]
	read16 := [b, integer(1), big_order]
	store64 := [b, integer(8), integer(-9223372036854775807)]
	read64 := [b, integer(8)]
	generic_store := [b, integer(16), integer(-129), little_order, integer(9)]
	generic_read := [b, integer(16), little_order, integer(9)]
	float_store := [b, integer(0), real(-0.0), big_order]
	float_read := [b, integer(0), big_order]
	fill := [b, integer(-1)]
	equal := [b, b]
	before := region.used()
	for _ in 0 .. 1001 {
		_ := bv_bytevector_u16_set(mut vm, store16) or { panic(err.msg()) }
		assert bv_bytevector_u16_ref(mut vm, read16) or { panic(err.msg()) }.whole() == 32767
		_ := bv_bytevector_s64_native_set(mut vm, store64) or { panic(err.msg()) }
		assert bv_bytevector_s64_native_ref(mut vm, read64) or { panic(err.msg()) }.whole() == -9223372036854775807
		_ := bv_bytevector_sint_set(mut vm, generic_store) or { panic(err.msg()) }
		assert bv_bytevector_sint_ref(mut vm, generic_read) or { panic(err.msg()) }.whole() == -129
		_ := bv_bytevector_ieee_single_set(mut vm, float_store) or { panic(err.msg()) }
		result := bv_bytevector_ieee_single_ref(mut vm, float_read) or { panic(err.msg()) }
		assert math.f64_bits(result.floating()) == u64(1) << 63
		_ := bytevector_fill_args(mut vm, fill) or { panic(err.msg()) }
		assert bytevector_equal_args(mut vm, equal) or { panic(err.msg()) }.is_true()
	}
	assert region.used() == before
}

fn test_prepared_large_stores_borrow_magnitude_and_immediate_padded_reads_allocate_nothing() {
	mut vm := new()
	n := vm.eval('(- (+ (expt 2 2000) 123))') or { panic(err.msg()) }
	original := n.big_integer_pointer().value
	b := bytevector([]u8{len: 257})
	order := text_value(.symbol, 'little')
	store := [b, integer(0), n, order, integer(257)]
	mut region := arena.new()
	defer { region.free() }
	region.push()
	defer { region.pop() }
	before := region.used()
	for _ in 0 .. 128 { _ := bv_bytevector_sint_set(mut vm, store) or { panic(err.msg()) } }
	assert region.used() == before
	assert n.big_integer_pointer().value == original
	result := bytevector_integer_read(b.bytevector_pointer().bytes, 0, 257, true, true)
	assert numeric_equal(result, n)
}
