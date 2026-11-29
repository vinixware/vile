module scheme

struct Comparison {
	a Value
	b Value
}

struct ObjectPair {
	a voidptr = unsafe { nil }
	b voidptr = unsafe { nil }
}

// Exact pointer-pair keys, using an open-addressed set rather than allocating a
// string or a nested map per edge. Only mutable graph comparisons need it.
struct ComparedPairs {
mut:
	keys []ObjectPair
	used int
}

fn pair_hash(a voidptr, b voidptr) u64 {
	return (u64(a) >> 3) * u64(0x9e3779b185ebca87) ^ (u64(b) >> 3) * u64(0xc2b2ae3d27d4eb4f)
}

fn (mut seen ComparedPairs) insert(a voidptr, b voidptr) bool {
	if seen.keys.len == 0 { seen.keys = filled_storage(32, ObjectPair{}) }
	if seen.used * 2 >= seen.keys.len { seen.grow() }
	mask := seen.keys.len - 1
	mut index := int(pair_hash(a, b) & u64(mask))
	for seen.keys[index].a != unsafe { nil } {
		if seen.keys[index].a == a && seen.keys[index].b == b { return false }
		index = (index + 1) & mask
	}
	container_store_validated(mut seen.keys, index, ObjectPair{a, b})
	seen.used++
	return true
}

fn (mut seen ComparedPairs) grow() {
	mut old := unsafe { seen.keys }
	seen.keys = filled_storage(old.len * 2, ObjectPair{})
	seen.used = 0
	for key in old {
		if key.a != unsafe { nil } { seen.insert(key.a, key.b) }
	}
	unsafe { old.free() }
}

struct ComparePending {
	a Value
	b Value
	// A negative index reads a pair's cdrs after
	// its cars have compared equal. Other indices read vector elements.
	index int
}

struct ComparisonCursor {
mut:
	pending []ComparePending
	seen    ComparedPairs
}

fn equal(a Value, b Value) bool {
	if a.tag == .pair && b.tag == .pair {
		if eqv(a, b) { return true }
		left, right := a.pair_pointer(), b.pair_pointer()
		// Only pairs and vectors recurse in the ordinary comparison walk.
		// Leaf pairs cannot form a graph, so neither a visited table nor a
		// pending-cdr buffer is needed. Keep leaf semantics in the same walker.
		if left.car.tag !in [.pair, .vector] && right.car.tag !in [.pair, .vector]
			&& left.cdr.tag !in [.pair, .vector] && right.cdr.tag !in [.pair, .vector] {
			return equal_with_cursor(left.car, right.car)
				&& equal_with_cursor(left.cdr, right.cdr)
		}
	}
	return equal_with_cursor(a, b)
}

// Retain one nonrecursive implementation of ordinary equality. Extensible
// GOOPS comparisons continue through ComparisonCursor and its saved positions.
fn equal_with_cursor(a Value, b Value) bool {
	if eqv(a, b) { return true }
	mut c := ComparisonCursor{}
	defer { c.release() }
	return c.compare(a, b, false).equal
}

struct ComparisonResult {
	equal bool
	leaf  Comparison
}

// Suspend at each user comparison. Pending positions retain their containers,
// so a callback can mutate later elements and a replay reads their new values.
fn (mut c ComparisonCursor) compare(left Value, right Value, extensible bool) ComparisonResult {
	mut a := left
	mut b := right
	for {
		if !eqv(a, b) {
			if extensible && goops_primitive_object(a) && goops_primitive_object(b) {
				return ComparisonResult{ leaf: Comparison{a, b} }
			}
			if a.tag != b.tag { return ComparisonResult{} }
			match a.tag {
				.bytevector {
					if a.bytevector_pointer().bytes != b.bytevector_pointer().bytes { return ComparisonResult{} }
				}
				.string { if a.text() != b.text() { return ComparisonResult{} } }
				.pair, .vector {
					if (a.read_only && !a.datum_graph) || (b.read_only && !b.datum_graph)
						|| c.seen.insert(a.pointer(), b.pointer()) {
						if a.tag == .pair {
							c.pending << ComparePending{a, b, -1}
							a = a.pair_pointer().car
							b = b.pair_pointer().car
							continue
						}
						if a.vector_pointer().items.len != b.vector_pointer().items.len {
							return ComparisonResult{}
						}
						if a.vector_pointer().items.len > 0 { c.pending << ComparePending{a, b, 0} }
					}
				}
				else { return ComparisonResult{} }
			}
		}
		if c.pending.len == 0 { return ComparisonResult{ equal: true } }
		next := c.pending.pop()
		if next.index < 0 {
			a = next.a.pair_pointer().cdr
			b = next.b.pair_pointer().cdr
		} else {
			va := next.a.vector_pointer()
			vb := next.b.vector_pointer()
			a = va.items[next.index]
			b = vb.items[next.index]
			if next.index + 1 < va.items.len { c.pending << ComparePending{next.a, next.b, next.index + 1} }
		}
	}
}

fn (mut c ComparisonCursor) release() {
	unsafe {
		c.pending.free()
		c.seen.keys.free()
	}
}
