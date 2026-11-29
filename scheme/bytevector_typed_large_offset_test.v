module scheme

$if linux {
	#include <sys/mman.h>
}

// Reserve virtual address space while touching only a few pages. No 2GiB heap
// or resident byte buffer is created. A synthetic unmanaged borrowed array is
// test-only; production Bytevectors retain their ordinary owned fixed storage.
fn test_bytevector_stores_and_copies_preserve_offsets_beyond_c_int_range() {
	$if linux && amd64 {
		length := int(2147483648) + 8192
		raw := unsafe { C.mmap(nil, uint(length), i32(3), i32(0x22), i32(-1), 0) }
		assert raw != voidptr(-1)
		defer { unsafe { C.munmap(raw, uint(length)) } }
		mut bytes := []u8{}
		unsafe {
			bytes.data = raw
			bytes.len = length
			bytes.cap = length
			bytes.flags.clear(.managed)
		}
		value := owned_bytevector(bytes)
		mut vm := new()
		order := text_value(.symbol, 'big')
		huge := vm.eval('(+ (expt 2 80) 258)') or { panic(err.msg()) }
		for at in [i64(2147483647), 2147483648, 2147483664] {
			_ := bytevector_call(.bytevector_set, [value, integer(at), integer(42)], 'bytevector-u8-set!') or { panic(err.msg()) }
			assert unsafe { (&u8(raw))[at] } == 42
			assert bytevector_call(.bytevector_ref, [value, integer(at)], 'bytevector-u8-ref') or { panic(err.msg()) }.whole() == 42
			_ := bv_bytevector_u32_set(mut vm, [value, integer(at), integer(16909060), order]) or { panic(err.msg()) }
			assert unsafe { (&u8(raw))[at] } == 1
			assert unsafe { (&u8(raw))[at + 3] } == 4
			assert bv_bytevector_u32_ref(mut vm, [value, integer(at), order]) or { panic(err.msg()) }.whole() == 16909060
			_ := bv_bytevector_ieee_double_set(mut vm, [value, integer(at), real(1.0), order]) or { panic(err.msg()) }
			assert unsafe { (&u8(raw))[at] } == 0x3f
			assert unsafe { (&u8(raw))[at + 1] } == 0xf0
			assert bv_bytevector_ieee_double_ref(mut vm, [value, integer(at), order]) or { panic(err.msg()) }.floating() == 1.0
			_ := bv_bytevector_uint_set(mut vm, [value, integer(at), huge, order, integer(11)]) or { panic(err.msg()) }
			assert unsafe { (&u8(raw))[at] } == 1
			assert unsafe { (&u8(raw))[at + 9] } == 1
			assert unsafe { (&u8(raw))[at + 10] } == 2
			assert numeric_equal(bv_bytevector_uint_ref(mut vm, [value, integer(at), order,
				integer(11)]) or { panic(err.msg()) }, huge)
			if at % 4 == 0 {
				_ := bv_bytevector_u32_native_set(mut vm, [value, integer(at), integer(16909060)]) or { panic(err.msg()) }
				assert bv_bytevector_u32_native_ref(mut vm, [value, integer(at)]) or { panic(err.msg()) }.whole() == 16909060
			}
			if at % 8 == 0 {
				_ := bv_bytevector_ieee_double_native_set(mut vm, [value, integer(at), real(-13.25)]) or { panic(err.msg()) }
				assert bv_bytevector_ieee_double_native_ref(mut vm, [value, integer(at)]) or { panic(err.msg()) }.floating() == -13.25
			}
			source := bytevector([u8(9), 8, 7, 6])
			_ := bytevector_call(.bytevector_copy_into, [value, integer(at), source], 'bytevector-copy!') or { panic(err.msg()) }
			copy := bytevector_call(.bytevector_copy, [value, integer(at), integer(at + 4)], 'bytevector-copy') or { panic(err.msg()) }
			assert copy.bytevector_items() or { panic(err.msg()) } == [u8(9), 8, 7, 6]
			assert source.bytevector_items() or { panic(err.msg()) } == [u8(9), 8, 7, 6]
		}
		// An exact window end equal to max_i32 must not become an end-of-array
		// sentinel when the host array is larger. The result must own only nine bytes.
		edge := i64(2147483647) - 9
		_ := bv_bytevector_uint_set(mut vm, [value, integer(edge), huge, order, integer(11)]) or { panic(err.msg()) }
		small_big := vm.eval('(expt 2 64)') or { panic(err.msg()) }
		_ := bv_bytevector_uint_set(mut vm, [value, integer(edge), small_big, order, integer(9)]) or { panic(err.msg()) }
		assert numeric_equal(bv_bytevector_uint_ref(mut vm, [value, integer(edge), order, integer(9)]) or { panic(err.msg()) }, small_big)
	}
}
