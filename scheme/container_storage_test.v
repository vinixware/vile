module scheme

import arena

fn test_container_storage_defaults_fills_and_owned_copies_preserve_handles() {
	for length in [0, 1, 7, 64, 129] {
		defaults := value_storage(length)
		assert defaults.len == length
		for value in defaults {
			assert value.tag == .unspecified && !value.read_only && value.whole() == 0
		}
		shared := list([integer(42)])
		values := filled_storage(length, shared)
		assert values.len == length
		for value in values {
			assert eqv(value, shared)
		}
		copy := copy_values(values, 0, values.len)
		assert copy.len == length
		if length > 0 {
			assert copy.data != values.data
		}
		for value in copy {
			assert eqv(value, shared)
		}
	}
	mut vm := new()
	assert write(vm.eval('(define v (make-vector 4 (list 42)))
	 (define w (vector-copy v)) (vector-set! w 0 9)
	 (list (eq? (vector-ref v 1) (vector-ref w 1)) v w)') or { panic(err) }) or { panic(err) } == '(#t #((42) (42) (42) (42)) #(9 (42) (42) (42)))'
	gc_collect()
	assert write(vm.eval('(vector-ref w 3)') or { panic(err) }) or { panic(err) } == '(42)'
}

fn test_container_mutation_and_copy_dispatch_allocate_no_scalar_temporaries() {
	value := vector([integer(1), integer(2), integer(3), integer(4)])
	set_args := [value, integer(0), integer(42)]
	fill_args := [value, integer(9), integer(1), integer(3)]
	copy_args := [value, integer(1), value, integer(0), integer(3)]
	mut state := SortState{ output: value.vector_pointer().items }
	mut region := arena.new()
	defer { region.free() }
	region.push()
	defer { region.pop() }
	before := region.used()
	for _ in 0 .. 1001 {
		_ := data_call(.vector_set, set_args, 'vector-set!') or { panic(err) }
		_ := data_call(.vector_fill, fill_args, 'vector-fill!') or { panic(err) }
		_ := sequence_call(.vector_copy_into, copy_args, 'vector-copy!') or { panic(err) }
		state.written = 0
		state.append_sorted(integer(42))
	}
	assert region.used() == before
	assert value.vector_pointer().items[0].whole() == 42
}

fn test_vector_copy_into_preserves_overlapping_borrowed_header_aliases() {
	value := vector([integer(1), integer(2), integer(3), integer(4), integer(5)])
	alias := payload_value(.vector, &Vector{ items: value.vector_pointer().items })
	_ := sequence_call(.vector_copy_into, [value, integer(1), alias, integer(0), integer(4)], 'vector-copy!') or { panic(err) }
	assert value.vector_items() or { panic(err) }.map(it.whole()) == [i64(1), 1, 2, 3, 4]
	_ := sequence_call(.vector_copy_into, [alias, integer(0), value, integer(1), integer(5)], 'vector-copy!') or { panic(err) }
	assert value.vector_items() or { panic(err) }.map(it.whole()) == [i64(1), 2, 3, 4, 4]
}
