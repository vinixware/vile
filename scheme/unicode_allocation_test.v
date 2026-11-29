module scheme

import arena

fn test_prepared_unicode_cursor_scalar_comparison_and_hashing_allocate_no_operation_storage() {
	mut vm := new()
	// Warm neither data maps nor caches: the backend data is static.
	mut region := arena.new()
	region.push()
	// Construct arguments outside the measured body, since constructors own strings.
	left, right := string_value('StraßeΣςİﬃᎠ'), string_value('STRASSEσσi̇ffiꭰ')
	args_left, args_right := [left], [right]
	ascii := string_value('already lower')
	before := region.used()
	for _ in 0 .. 1000 {
		assert compare_text(left.text(), right.text(), true) == 0
		assert compare_text('ABC', 'abc', true) == 0
		assert unicode_simple_fold(`ς`) == `σ`
		assert unicode_simple_case(`ß`, 0) == `ß`
		assert unicode_alphabetic(rune(0x345))
		assert unicode_case_property(`ª`, false)
		assert unicode_decimal(`٤`) == 4
		assert hashtable_string_ci_hash(mut vm, args_left) or { panic(err) }.whole() == hashtable_string_ci_hash(mut vm, args_right) or { panic(err) }.whole()
		assert unicode_transform_value(ascii, .lower) or { panic(err) }.pointer() == ascii.pointer()
	}
	assert region.used() == before
	region.pop()
	region.free()
	$if gcboehm ? {
		// The helper creates its prepared strings before taking the heap counter.
		l, r := string_value('StraßeΣςİﬃᎠ'), string_value('STRASSEσσi̇ffiꭰ')
		la, ra := [l], [r]
		gc_collect()
		heap_before := gc_heap_usage().total_bytes
		for _ in 0 .. 1000 {
			assert compare_text(l.text(), r.text(), true) == 0
			assert unicode_simple_case(`ß`, 0) == `ß`
			assert unicode_simple_fold(`ς`) == `σ`
			assert hashtable_string_ci_hash(mut vm, la) or { panic(err) }.whole() == hashtable_string_ci_hash(mut vm, ra) or { panic(err) }.whole()
		}
		assert gc_heap_usage().total_bytes == heap_before
	}
}
