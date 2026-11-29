module scheme

import arena

fn test_small_numeric_paths_and_wide_fold_recovery_allocate_no_arena_storage() {
	mut region := arena.new(chunk_size: 1024 * 1024)
	defer { region.free() }
	region.push()
	defer { region.pop() }
	fraction := rational(1, 10) or { panic(err) }
	mut arguments := []Value{len: 10001, init: integer(exact_max)}
	for i in 5000 .. 10000 { arguments[i] = integer(-exact_max) }
	arguments[10000] = integer(42)
	products := [integer(exact_max), integer(exact_max), integer(0)]
	before := region.used()
	for _ in 0 .. 100 {
		assert binary_integer(.add, integer(20), integer(22)) or { panic(err) }.whole() == 42
		assert binary_integer(.subtract, integer(50), integer(8)) or { panic(err) }.whole() == 42
		assert binary_integer(.multiply, integer(6), integer(7)) or { panic(err) }.whole() == 42
		assert numeric_compare(fraction, real(0.1)) or { panic(err) } < 0
		assert rational_real(1, 10) == 0.1
	}
	assert integer_small_fold(.add, arguments) or { panic(err) }.whole() == 42
	assert integer_small_fold(.multiply, products) or { panic(err) }.whole() == 0
	assert region.used() == before
}

fn test_big_small_integer_comparison_and_immutable_identity_shortcuts_need_no_result_storage() {
	mut region := arena.new()
	defer { region.free() }
	region.push()
	defer { region.pop() }
	mut vm := new()
	value := vm.eval('123456789012345678901234567890') or { panic(err) }
	before := region.used()
	for _ in 0 .. 100 {
		assert numeric_compare(value, integer(exact_max)) or { panic(err) } > 0
		assert numeric_compare(integer(exact_min), value) or { panic(err) } < 0
		assert eqv(numeric_add(value, integer(0)) or { panic(err) }, value)
		assert eqv(numeric_multiply(value, integer(1)) or { panic(err) }, value)
		assert eqv(numeric_divide(value, integer(1)) or { panic(err) }, value)
	}
	assert region.used() == before
}
