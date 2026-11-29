module scheme

// equal? restricted to non-list, non-vector, non-symbol pattern data. Avoid
// the general graph comparator's work stack for these atomic comparisons.
@[inline]
fn syntax_pattern_atom_equal(expected Value, actual Value) bool {
	if expected.tag != actual.tag { return false }
	return match expected.tag {
		.string { expected.text() == actual.text() }
		.bytevector { expected.bytevector_pointer().bytes == actual.bytevector_pointer().bytes }
		else { eqv(expected, actual) }
	}
}
