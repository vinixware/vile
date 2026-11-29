module scheme

import math

fn test_compact_scalar_values_preserve_all_bits_and_literal_flags() {
	assert sizeof(Value) == 16
	assert sizeof(Pair) == 32
	for n in [min_int, min_int + 1, i64(-1), i64(0), i64(1), max_int - 1, max_int] {
		value := integer(n)
		assert value.as_integer() or { panic(err) } == n
		assert literal_value(value).as_integer() or { panic(err) } == n
		assert write(value) or { panic(err) } == n.str()
	}
	assert boolean(true).is_true()
	assert !boolean(false).is_true()
	assert unspecified().kind() == .unspecified
	assert nil_value().kind() == .nil
	for n in [0.0, -0.0, 1.5, -1.5, 1.0e-300, 1.0e300] {
		value := real(n)
		assert value.as_real() or { panic(err) } == n
		assert literal_value(value).as_real() or { panic(err) } == n
	}
	assert math.is_nan(real(math.nan()).as_real() or { panic(err) })
	assert math.is_inf(real(math.inf(1)).as_real() or { panic(err) }, 1)
	assert math.is_inf(real(math.inf(-1)).as_real() or { panic(err) }, -1)
	mut seed := u64(0x5235525356414c55)
	for _ in 0 .. 2000 {
		seed = seed * u64(6364136223846793005) + 1
		n := math.f64_from_bits(seed)
		copy := literal_value(real(n)).as_real() or { panic(err) }
		assert math.f64_bits(copy) == seed
	}
	for bits in [u64(0), u64(0x8000000000000000), u64(1), u64(0x7ff0000000000000),
		u64(0xfff0000000000000), u64(0x7ff8000000000042)] {
		copy := real(math.f64_from_bits(bits)).as_real() or { panic(err) }
		assert math.f64_bits(copy) == bits
	}
}

// The returned array is the only live root for these independently allocated
// graphs after this helper returns. It exercises pointer members nested in both
// Value arrays and compound objects, rather than just a pointer on the V stack.
@[noinline]
fn retained_value_graphs() []Value {
	mut retained := []Value{cap: 1000}
	for i in 0 .. 1000 {
		text := string_value('retained ${i}')
		pair := cons(integer(i), text)
		fraction := rational(i64(2 * i + 1), 2) or { panic(err) }
		retained << vector([pair, fraction])
	}
	return retained
}

fn test_compact_pointer_values_trace_nested_gc_roots_and_retain_identity() {
	graphs := retained_value_graphs()
	for _ in 0 .. 4 { gc_collect() }
	for i, value in graphs {
		items := value.vector_items() or { panic(err) }
		number, text := items[0].pair_parts() or { panic(err) }
		assert number.as_integer() or { panic(err) } == i
		assert text.as_string() or { panic(err) } == 'retained ${i}'
		n, d := items[1].as_rational() or { panic(err) }
		assert n == 2 * i + 1 && d == 2
		assert eqv(value, value)
		assert !eqv(value, vector(items))
	}
}
