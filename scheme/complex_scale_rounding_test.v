module scheme

import math
import math.complex

// Independent full-log references and exact binary-rational quotient both
// require the least subnormal here. Normalized products remain normal; the
// second rounding occurs only when the quotient's exponent is restored.
fn complex_scale_rounding_input() (f64, f64) {
	return math.f64_from_bits(0x419e8785e6432e44), math.f64_from_bits(0x001d205903b5161e)
}

fn test_complex_division_final_scaling_keeps_minimum_subnormal_without_tiny_products() {
	x, y := complex_scale_rounding_input()
	for xs in [1.0, -1.0] {
		for ys in [1.0, -1.0] {
			answer := scaled_complex_divide(complex.complex(ys * y, 0), complex.complex(xs * x, 1)) or { panic(err.msg()) }
			assert answer.im == -ys * math.f64_from_bits(1)
		}
	}
}

fn test_complex_division_final_scaling_regression_reaches_scheme_arithmetic() {
	mut vm := new()
	x, y := complex_scale_rounding_input()
	for ys in [1.0, -1.0] {
		answer := inexact_complex(vm.call(vm.lookup('/') or { panic(err.msg()) }, [
			real(ys * y),
			owned_inexact_complex(complex.complex(x, 1)),
		]) or { panic(err.msg()) }) or { panic(err.msg()) }
		assert answer.im == -ys * math.f64_from_bits(1)
	}
}

fn test_complex_atan_thin_axis_final_scaling_regression_preserves_tiny_imaginary_part() {
	mut vm := new()
	x, y := complex_scale_rounding_input()
	for xs in [1.0, -1.0] {
		for ys in [1.0, -1.0] {
			answer := inexact_complex(vm.call(vm.lookup('atan') or { panic(err.msg()) }, [owned_inexact_complex(complex.complex(xs * x, ys * y))]) or { panic(err.msg()) }) or { panic(err.msg()) }
			assert answer.im == ys * math.f64_from_bits(1)
		}
	}
}
