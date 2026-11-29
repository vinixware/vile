module scheme

import math
import math.complex
import strconv

// Static full-log/atan2 oracles, generated independently at1200/1400 Decimal
// digits. No V implementation or reciprocal approximation supplies expected data.
const atan64_review_table = '# label	x_bits	y_bits	expected_re_bits	expected_im_bits
decimal308_+1_+1	7fe1ccf385ebc8a0	7fe1ccf385ebc8a0	3ff921fb54442d18	0003986b3c0cf469
decimal308_+1_-1	7fe1ccf385ebc8a0	ffe1ccf385ebc8a0	3ff921fb54442d18	8003986b3c0cf469
decimal308_-1_+1	ffe1ccf385ebc8a0	7fe1ccf385ebc8a0	bff921fb54442d18	0003986b3c0cf469
decimal308_-1_-1	ffe1ccf385ebc8a0	ffe1ccf385ebc8a0	bff921fb54442d18	8003986b3c0cf469
dblmax_+1_+1	7fefffffffffffff	7fefffffffffffff	3ff921fb54442d18	0002000000000000
dblmax_+1_-1	7fefffffffffffff	ffefffffffffffff	3ff921fb54442d18	8002000000000000
dblmax_-1_+1	ffefffffffffffff	7fefffffffffffff	bff921fb54442d18	0002000000000000
dblmax_-1_-1	ffefffffffffffff	ffefffffffffffff	bff921fb54442d18	8002000000000000
threshold_below_+1_+1	41afffffffffffff	41afffffffffffff	3ff921fb53c42d18	3e20000000000000
threshold_below_+1_-1	41afffffffffffff	c1afffffffffffff	3ff921fb53c42d18	be20000000000000
threshold_below_-1_+1	c1afffffffffffff	41afffffffffffff	bff921fb53c42d18	3e20000000000000
threshold_below_-1_-1	c1afffffffffffff	c1afffffffffffff	bff921fb53c42d18	be20000000000000
threshold_at_+1_+1	41b0000000000000	41b0000000000000	3ff921fb53c42d18	3e20000000000000
threshold_at_+1_-1	41b0000000000000	c1b0000000000000	3ff921fb53c42d18	be20000000000000
threshold_at_-1_+1	c1b0000000000000	41b0000000000000	bff921fb53c42d18	3e20000000000000
threshold_at_-1_-1	c1b0000000000000	c1b0000000000000	bff921fb53c42d18	be20000000000000
threshold_above_+1_+1	41b0000000000001	41b0000000000001	3ff921fb53c42d18	3e1ffffffffffffe
threshold_above_+1_-1	41b0000000000001	c1b0000000000001	3ff921fb53c42d18	be1ffffffffffffe
threshold_above_-1_+1	c1b0000000000001	41b0000000000001	bff921fb53c42d18	3e1ffffffffffffe
threshold_above_-1_-1	c1b0000000000001	c1b0000000000001	bff921fb53c42d18	be1ffffffffffffe
pureimag_below_+1_zero+1	0000000000000000	41afffffffffffff	3ff921fb54442d18	3e30000000000001
pureimag_below_+1_zero-1	8000000000000000	41afffffffffffff	3ff921fb54442d18	3e30000000000001
pureimag_below_-1_zero+1	0000000000000000	c1afffffffffffff	bff921fb54442d18	be30000000000001
pureimag_below_-1_zero-1	8000000000000000	c1afffffffffffff	bff921fb54442d18	be30000000000001
pureimag_at_+1_zero+1	0000000000000000	41b0000000000000	3ff921fb54442d18	3e30000000000000
pureimag_at_+1_zero-1	8000000000000000	41b0000000000000	3ff921fb54442d18	3e30000000000000
pureimag_at_-1_zero+1	0000000000000000	c1b0000000000000	bff921fb54442d18	be30000000000000
pureimag_at_-1_zero-1	8000000000000000	c1b0000000000000	bff921fb54442d18	be30000000000000
pureimag_above_+1_zero+1	0000000000000000	41b0000000000001	3ff921fb54442d18	3e2ffffffffffffe
pureimag_above_+1_zero-1	8000000000000000	41b0000000000001	3ff921fb54442d18	3e2ffffffffffffe
pureimag_above_-1_zero+1	0000000000000000	c1b0000000000001	bff921fb54442d18	be2ffffffffffffe
pureimag_above_-1_zero-1	8000000000000000	c1b0000000000001	bff921fb54442d18	be2ffffffffffffe
pureimag_decimal308_+1_zero+1	0000000000000000	7fe1ccf385ebc8a0	3ff921fb54442d18	000730d67819e8d2
pureimag_decimal308_+1_zero-1	8000000000000000	7fe1ccf385ebc8a0	3ff921fb54442d18	000730d67819e8d2
pureimag_decimal308_-1_zero+1	0000000000000000	ffe1ccf385ebc8a0	bff921fb54442d18	800730d67819e8d2
pureimag_decimal308_-1_zero-1	8000000000000000	ffe1ccf385ebc8a0	bff921fb54442d18	800730d67819e8d2
pureimag_dblmax_+1_zero+1	0000000000000000	7fefffffffffffff	3ff921fb54442d18	0004000000000000
pureimag_dblmax_+1_zero-1	8000000000000000	7fefffffffffffff	3ff921fb54442d18	0004000000000000
pureimag_dblmax_-1_zero+1	0000000000000000	ffefffffffffffff	bff921fb54442d18	8004000000000000
pureimag_dblmax_-1_zero-1	8000000000000000	ffefffffffffffff	bff921fb54442d18	8004000000000000
unequal_0	7fe1ccf385ebc8a0	3ff0000000000000	3ff921fb54442d18	0000000000000000
unequal_1	7fe1ccf385ebc8a0	bff0000000000000	3ff921fb54442d18	8000000000000000
unequal_2	3ff0000000000000	7fe1ccf385ebc8a0	3ff921fb54442d18	000730d67819e8d2
unequal_3	3ff0000000000000	ffe1ccf385ebc8a0	3ff921fb54442d18	800730d67819e8d2
unequal_4	bff0000000000000	7fe1ccf385ebc8a0	bff921fb54442d18	000730d67819e8d2
unequal_5	bff0000000000000	ffe1ccf385ebc8a0	bff921fb54442d18	800730d67819e8d2
max_vs300_+1_+1	7fefffffffffffff	7e37e43c8800759c	3ff921fb54442d18	00000000005f90f2
max_vs300_+1_-1	7fefffffffffffff	fe37e43c8800759c	3ff921fb54442d18	80000000005f90f2
max_vs300_-1_+1	ffefffffffffffff	7e37e43c8800759c	bff921fb54442d18	00000000005f90f2
max_vs300_-1_-1	ffefffffffffffff	fe37e43c8800759c	bff921fb54442d18	80000000005f90f2
300_vsmax_+1_+1	7e37e43c8800759c	7fefffffffffffff	3ff921fb54442d18	0004000000000000
300_vsmax_+1_-1	7e37e43c8800759c	ffefffffffffffff	3ff921fb54442d18	8004000000000000
300_vsmax_-1_+1	fe37e43c8800759c	7fefffffffffffff	bff921fb54442d18	0004000000000000
300_vsmax_-1_-1	fe37e43c8800759c	ffefffffffffffff	bff921fb54442d18	8004000000000000
154_vs308_+1_+1	5fe7dddf6b095ff1	7fe1ccf385ebc8a0	3ff921fb54442d18	000730d67819e8d2
154_vs308_+1_-1	5fe7dddf6b095ff1	ffe1ccf385ebc8a0	3ff921fb54442d18	800730d67819e8d2
154_vs308_-1_+1	dfe7dddf6b095ff1	7fe1ccf385ebc8a0	bff921fb54442d18	000730d67819e8d2
154_vs308_-1_-1	dfe7dddf6b095ff1	ffe1ccf385ebc8a0	bff921fb54442d18	800730d67819e8d2
half_min_below_+1	41b0000000000000	003fffffffffffff	3ff921fb53442d18	0000000000000000
half_min_below_-1	41b0000000000000	803fffffffffffff	3ff921fb53442d18	8000000000000000
half_min_at_+1	41b0000000000000	0040000000000000	3ff921fb53442d18	0000000000000000
half_min_at_-1	41b0000000000000	8040000000000000	3ff921fb53442d18	8000000000000000
half_min_above_+1	41b0000000000000	0040000000000001	3ff921fb53442d18	0000000000000001
half_min_above_-1	41b0000000000000	8040000000000001	3ff921fb53442d18	8000000000000001
below_threshold_half_min_above_+1	41afffffffffffff	0040000000000001	3ff921fb53442d18	0000000000000001
below_threshold_half_min_above_-1	41afffffffffffff	8040000000000001	3ff921fb53442d18	8000000000000001
tiny_rounding_0	41b0000000000000	0050000000000000	3ff921fb53442d18	0000000000000001
tiny_rounding_1	41b0000000000000	0050000000000001	3ff921fb53442d18	0000000000000001
tiny_rounding_2	41b0000000000000	0058000000000000	3ff921fb53442d18	0000000000000001
tiny_rounding_3	41b0000000000000	0058000000000001	3ff921fb53442d18	0000000000000002
balanced_pow512	5ff0000000000000	5ff0000000000000	3ff921fb54442d18	1fe0000000000000
balanced_pow1023	7fe0000000000000	7fe0000000000000	3ff921fb54442d18	0004000000000000
truncation_midpoint_0	41b0000000000000	41a3a2b873405dee	3ff921fb538a333a	3e1c87833e9bfabf
truncation_midpoint_1	41b0000000000000	417f54f09db32fe9	3ff921fb5347f44a	3dfede90b3d0a7f8
normal_guard_0	3ff0000000000000	3ff0000000000000	3ff0468a8ace4df6	3fd9c041f7ed8d33
normal_guard_1	bff0000000000000	3ff0000000000000	bff0468a8ace4df6	3fd9c041f7ed8d33
normal_guard_2	0000000000000000	4000000000000000	3ff921fb54442d18	3fe193ea7aad030b
normal_guard_3	0000000000000000	c000000000000000	bff921fb54442d18	bfe193ea7aad030b
normal_guard_4	0000000000000000	3fe0000000000000	0000000000000000	3fe193ea7aad030b
normal_guard_5	8000000000000000	bfe0000000000000	8000000000000000	bfe193ea7aad030b
'

fn atan64_review_float(hex string) f64 {
	return math.f64_from_bits(strconv.parse_uint(hex, 16, 64) or { panic(err.msg()) })
}

fn atan64_review_distance(actual f64, expected f64) u64 {
	if actual == expected { return 0 }
	a := math.f64_bits(actual)
	b := math.f64_bits(expected)
	sign := u64(1) << 63
	if expected == 0 { return a & ~sign }
	if (a ^ b) & sign != 0 { return ~u64(0) }
	return if a > b { a - b } else { b - a }
}

fn atan64_review_component(actual f64, expected f64, context string) {
	assert !math.is_nan(actual) && !math.is_inf(actual, 0), context
	// A ULP floor alone would permit losing an entire minsubnormal component.
	if expected != 0 {
		assert actual != 0, '${context}: nonzero component vanished'
	}
	assert atan64_review_distance(actual, expected) <= 2, '${context}: ${actual} versus ${expected}'
}

fn test_atan64_review_static_log_oracles_extremes_quadrants_threshold_neighbors_and_r5_cuts() {
	mut vm := new()
	procedure := vm.lookup('atan') or { panic(err.msg()) }
	mut count := 0
	for row in atan64_review_table.split_into_lines() {
		if row == '' || row[0] == `#` { continue }
		f := row.split('\t')
		assert f.len == 5, row
		x, y := atan64_review_float(f[1]), atan64_review_float(f[2])
		value := vm.call(procedure, [owned_inexact_complex(complex.complex(x, y))]) or { panic('${f[0]}: ${err.msg()}') }
		answer := inexact_complex(value) or { panic(err.msg()) }
		atan64_review_component(answer.re, atan64_review_float(f[3]), '${f[0]} real')
		atan64_review_component(answer.im, atan64_review_float(f[4]), '${f[0]} imaginary')
		assert vm.active.len == 0
		count++
	}
	assert count == 80
}

fn test_atan64_review_half_minsubnormal_rounding_keeps_nonzero_imaginary_component() {
	mut vm := new()
	x := atan64_review_float('41b0000000000000')
	y := atan64_review_float('0040000000000001')
	for sign in [1.0, -1.0] {
		value := vm.call(vm.lookup('atan') or { panic(err.msg()) }, [owned_inexact_complex(complex.complex(x, sign * y))]) or { panic(err.msg()) }
		answer := inexact_complex(value) or { panic(err.msg()) }
		atan64_review_component(answer.im, sign * math.f64_from_bits(1), 'nextafter2^-1019 imaginary')
	}
}

fn test_atan64_review_decimal308_regression_reaches_both_frontends_and_singularities_stay_errors() {
	mut vm := new()
	for value in [
		vm.eval('(atan 1e308+1e308i)') or { panic(err.msg()) },
		vm.eval_alt('atan(make-rectangular(1e308, 1e308))') or { panic(err.msg()) },
	] {
		answer := inexact_complex(value) or { panic(err.msg()) }
		atan64_review_component(answer.re, atan64_review_float('3ff921fb54442d18'), '1e308 real')
		atan64_review_component(answer.im, atan64_review_float('0003986b3c0cf469'), '1e308 imaginary')
	}
	for y in [1.0, -1.0] {
		if _ := vm.call(vm.lookup('atan') or { panic(err.msg()) }, [owned_inexact_complex(complex.complex(0, y))]) {
			assert false
		} else {
			assert err.msg().contains('singular')
		}
		assert vm.active.len == 0
	}
}
