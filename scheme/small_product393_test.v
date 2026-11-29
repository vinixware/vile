module scheme

import os
import strconv

fn test_small_product_matches_independent_signed_boundary_and_random_oracles() {
	fixture := os.read_file(os.join_path(os.dir(@FILE), 'testdata', 'small_product393.tsv'))!
	mut checked := 0
	for line in fixture.split_into_lines() {
		if line == '' || line[0] == `#` { continue }
		row := line.split('\t')
		assert row.len == 4, line
		a := strconv.parse_int(row[0], 10, 64)!
		b := strconv.parse_int(row[1], 10, 64)!
		if product := small_multiply(a, b) {
			assert row[3] == 'integer' && product.str() == row[2], line
		} else {
			assert row[3] == 'big_integer', line
		}
		boxed := numeric_multiply(integer(a), integer(b))!
		assert write(boxed)! == row[2], line
		assert boxed.tag == if row[3] == 'integer' { Kind.integer } else { Kind.big_integer }, line
		checked++
	}
	assert checked == 6869
}

fn test_small_product_boundary_promotion_keeps_both_frontends_and_live_operators() {
	mut vm := new_with_options(Options{max_steps: 0, max_frames: 0})!
	for source, expected in {
		'(* -9223372036854775808 1)': '-9223372036854775808'
		'(* -9223372036854775808 -1)': '9223372036854775808'
		'(* -9223372036854775808 0)': '0'
		'(* 3037000499 3037000499)': '9223372030926249001'
		'(* 3037000500 3037000500)': '9223372037000250000'
		'(* -9223372036854775808 -9223372036854775808)': '85070591730234615865843651857942052864'
	} { assert write(vm.eval(source)!)! == expected, source }
	assert write(vm.eval_alt('left := -9223372036854775808\nleft * -1')!)! == '9223372036854775808'
	vm.eval('(define product *)(define(f a b)(product a b))')!
	assert vm.eval('(f -9223372036854775808 1)')!.whole() == exact_min
	vm.eval('(set! product +)')!
	assert vm.eval('(f 6 7)')!.whole() == 13
}
