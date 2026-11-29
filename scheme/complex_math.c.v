module scheme

import math.complex

$if !tinyc && (!freestanding || !(linux || (macos && amd64))) {
	#flag -I @VMODROOT/scheme
	#include "complex_math.h"

	struct C.VileComplexParts {
		re f64
		im f64
	}

	fn C.vile_complex_math(int, f64, f64, f64, f64) C.VileComplexParts
}

// Only scalar arguments/results cross the ABI. Both standard C complex values
// and the public V Complex result are stack values, with no shared output buffer.
fn complex_libm(operation int, z complex.Complex, power complex.Complex) complex.Complex {
	$if tinyc || (freestanding && (linux || (macos && amd64))) {
		return match operation {
			0 { z.exp() }
			1 { z.ln() }
			2 { z.sin() }
			3 { z.cos() }
			4 { z.tan() }
			5 { z.asin() }
			6 { z.atan() }
			7 { z.sqrt() }
			else { z.cpow(power) }
		}
	} $else {
		parts := C.vile_complex_math(operation, z.re, z.im, power.re, power.im)
		return complex.complex(parts.re, parts.im)
	}
}
