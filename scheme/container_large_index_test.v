module scheme

$if linux {
	#include <sys/mman.h>
}

// Test-only foreign backing. All stored Value handles are immediate; no GC
// payload is hidden in unscanned storage. Only a handful of pages are touched.
// Linux MAP_NORESERVE avoids commit-accounting the unused virtual pages.
fn sparse_container[T](length int) []T {
	$if linux && amd64 {
		bytes := length * int(sizeof(T))
		raw := unsafe { C.mmap(nil, uint(bytes), i32(3), i32(0x4022), i32(-1), 0) }
		assert raw != voidptr(-1)
		mut items := []T{}
		unsafe {
			items.data = raw
			items.len = length
			items.cap = length
			items.flags = ArrayFlags(0)
		}
		return items
	} $else {
		panic('sparse container tests require Linux/amd64')
	}
}

fn release_sparse_container[T](items []T) {
	$if linux && amd64 {
		assert unsafe { C.munmap(items.data, uint(items.len * int(sizeof(T)))) } == 0
	}
}

fn test_vector_high_indices_ranges_overlap_and_exact_end_are_full_width() {
	$if linux && amd64 {
		high := int(2147483648) + 17
		items := sparse_container[Value](high + 8192)
		defer { release_sparse_container(items) }
		value := payload_value(.vector, &Vector{ items: items })
		for at in [int(0), 2147483644, 2147483647, high] {
			_ := data_call(.vector_set, [value, integer(at), integer(42)], 'vector-set!') or { panic(err) }
			assert primitive_call(.vector_ref, [value, integer(at)], 'vector-ref') or { panic(err) }.whole() == 42
			_ := data_call(.vector_fill, [value, integer(9), integer(at), integer(at + 4)], 'vector-fill!') or { panic(err) }
			for i in 0 .. 4 {
				assert unsafe { (&Value(items.data))[at + i] }.whole() == 9
			}
			for i in 0 .. 4 {
				_ := data_call(.vector_set, [value, integer(at + i), integer(i + 1)], 'vector-set!') or { panic(err) }
			}
			_ := sequence_call(.vector_copy_into, [value, integer(at + 1), value, integer(at),
				integer(at + 4)], 'vector-copy!') or { panic(err) }
			assert copy_values(items, at, at + 5).map(it.whole()) == [i64(1), 1, 2, 3, 4]
			_ := sequence_call(.vector_copy_into, [value, integer(at), value, integer(at + 1),
				integer(at + 5)], 'vector-copy!') or { panic(err) }
			copy := sequence_call(.vector_copy, [value, integer(at), integer(at + 4)], 'vector-copy') or { panic(err) }
			assert copy.vector_items() or { panic(err) }.map(it.whole()) == [i64(1), 2, 3, 4]
		}
		// Explicit max_i32 end must remain an exact end, not array.slice's sentinel.
		assert copy_values(items, 2147483644, 2147483647).len == 3
		before := copy_values(items, high, high + 5)
		for args in [[value, integer(-1), integer(0)], [value, integer(items.len), integer(0)]] {
			if _ := data_call(.vector_set, args, 'vector-set!') {
				assert false
			}
		}
		if _ := data_call(.vector_fill, [value, integer(0), integer(high), integer(items.len + 1)], 'vector-fill!') {
			assert false
		}
		if _ := sequence_call(.vector_copy_into, [value, integer(items.len - 1), value, integer(high),
			integer(high + 4)], 'vector-copy!') {
			assert false
		}
		if _ := data_call(.vector_set, [literal_value(value), integer(high), integer(0)], 'vector-set!') {
			assert false
		}
		assert copy_values(items, high, high + 5) == before
		for i in 0 .. 3 {
			_ := data_call(.vector_set, [value, integer(high + i),
				character(rune(`a` + i)) or { panic(err) }], 'vector-set!') or { panic(err) }
		}
		text := sequence_call(.vector_to_string, [value, integer(high), integer(high + 3)], 'vector->string') or { panic(err) }
		assert text.text() == 'abc'
	}
}

fn test_substring_max_i32_boundary_and_existing_string_pointer_stores() {
	$if linux && amd64 {
		length := int(2147483648) + 8192
		bytes := sparse_container[u8](length)
		defer { release_sparse_container(bytes) }
		edge := int(2147483647)
		unsafe { vmemcpy(&u8(bytes.data) + edge - 3, c'abcXYZ', 6) }
		// Cached ASCII character count proves byte offset == character index;
		// this test never walks billions of Unicode scalar values.
		text := payload_value(.string, &StringData{ length: length, value: unsafe { tos(bytes.data, length) } })
		part := data_call(.substring, [text, integer(edge - 3), integer(edge)], 'substring') or { panic(err) }
		assert part.text() == 'abc'
		_ := data_call(.string_set, [text, integer(edge), character(`q`) or { panic(err) }], 'string-set!') or { panic(err) }
		_ := data_call(.string_fill, [text, character(`z`) or { panic(err) }, integer(edge + 1),
			integer(edge + 3)], 'string-fill!') or { panic(err) }
		assert text_view(text.text(), edge, edge + 3) == 'qzz'
		_ := sequence_call(.string_copy_into, [text, integer(edge), text, integer(edge - 3),
			integer(edge)], 'string-copy!') or { panic(err) }
		assert text_view(text.text(), edge - 3, edge + 3) == 'abcabc'
		converted := sequence_call(.string_to_vector, [text, integer(edge - 3), integer(edge)], 'string->vector') or { panic(err) }
		assert converted.vector_items() or { panic(err) }.map(it.whole()) == [
			i64(`a`),
			`b`,
			`c`,
		]
	}
}

fn test_indexed_map_and_sort_high_result_slots_use_full_width() {
	$if linux && amd64 {
		high := int(2147483648) + 5
		items := sparse_container[Value](high + 8)
		defer { release_sparse_container(items) }
		mut state := &IndexedIteration{ collect: true, length: high + 8, index: high + 1, values: items }
		mut machine := Machine{
			stack: [integer(42)]
			env:   &Environment{
				slots: [
					unspecified(),
					unspecified(),
					unspecified(),
					payload_value(.indexed_iteration, state),
				]
			}
		}
		machine.collect_indexed_iteration() or { panic(err) }
		assert unsafe { (&Value(items.data))[high] }.whole() == 42
		mut sort := &SortState{ output: items, written: high }
		sort.append_sorted(integer(99))
		assert unsafe { (&Value(items.data))[high] }.whole() == 99
		assert sort.written == high + 1
		chars := sparse_container[rune](high + 8)
		defer { release_sparse_container(chars) }
		state = &IndexedIteration{ strings: true, collect: true, length: high + 8, index: high + 1, chars: chars }
		machine.env.slots[3] = payload_value(.indexed_iteration, state)
		machine.push(character(`λ`) or { panic(err) })
		machine.collect_indexed_iteration() or { panic(err) }
		assert unsafe { (&rune(chars.data))[high] } == `λ`
	}
}

fn test_machine_sparse_stack_frame_and_bridge_cleanup_indices_are_full_width() {
	$if linux && amd64 {
		high := int(2147483648) + 7
		items := sparse_container[Value](high + 2)
		defer { release_sparse_container(items) }
		mut machine := Machine{ stack: items }
		mut target := unsafe { &Value(items.data) }
		unsafe {
			target[high] = integer(41)
			target[high + 1] = integer(42)
		}
		mut vm := VM{ owner: &Owner{} }
		machine.execute(mut vm, Instruction{ op: .swap }) or { panic(err) }
		assert unsafe { (&Value(items.data))[high] }.whole() == 42
		assert unsafe { (&Value(items.data))[high + 1] }.whole() == 41
		machine.truncate(high)
		assert machine.stack.len == high
		assert unsafe { (&Value(items.data))[high] }.tag == .unspecified
		assert unsafe { (&Value(items.data))[high + 1] }.tag == .unspecified
		frames := sparse_container[CallFrame](high + 1)
		defer { release_sparse_container(frames) }
		mut target_frames := unsafe { &CallFrame(frames.data) }
		unsafe { target_frames[high] = CallFrame{ ip: 42, base: 7 } }
		machine.stack = [integer(0)]
		machine.base = 0
		machine.frames = frames
		machine.finish_call(integer(99))
		assert machine.ip == 42 && machine.base == 7 && machine.frames.len == high
		assert unsafe { (&CallFrame(frames.data))[high] }.ip == 0
		bridges := sparse_container[BridgeSite](high + 1)
		defer { release_sparse_container(bridges) }
		mut target_bridges := unsafe { &BridgeSite(bridges.data) }
		unsafe { target_bridges[high] = BridgeSite{ depth: 2 } }
		machine.bridge_sites = bridges
		machine.release_bridge_sites(1)
		assert machine.bridge_sites.len == high
		assert unsafe { (&BridgeSite(bridges.data))[high] }.depth == 0
	}
}

fn test_global_slots_and_instruction_cache_positions_are_distinct_width_domains() {
	$if linux && amd64 {
		high := int(2147483648) + 19
		items := sparse_container[Value](high + 1)
		defer { release_sparse_container(items) }
		owner := &Owner{
			syntax_globals: {
				'wide': high
			}
		}
		mut vm := VM{ owner: owner, globals: items, bindings: &owner.syntax_globals }
		assert vm.bind_global('wide', integer(41)) == high
		assert vm.lookup('wide') or { panic(err) }.whole() == 41
		space := &Namespace{
			writable: true
			bindings: {
				'wide': high
			}
		}
		assert vm.bind_global_in(space, 'wide', integer(42)) or { panic(err) } == high
		instructions := sparse_container[Instruction](high + 1)
		defer { release_sparse_container(instructions) }
		mut function := &Function{ code: unsafe { nil }, instructions: instructions, global_slots: [high] }
		mut machine := Machine{ function: function, ip: high + 1, stack: [integer(43)] }
		machine.execute_extended(mut vm, Instruction{ op: .assign_resolved_global }) or { panic(err) }
		assert vm.lookup('wide') or { panic(err) }.whole() == 43
		machine.load_global_reference(mut vm, 0, Instruction{ op: .global_reference }) or { panic(err) }
		assert unsafe { (&Instruction(instructions.data))[high] }.op == .global
		machine.stack = [integer(44)]
		machine.assign_global_reference(mut vm, 0, Instruction{ op: .assign_global_reference }) or { panic(err) }
		assert vm.lookup('wide') or { panic(err) }.whole() == 44
		assert unsafe { (&Instruction(instructions.data))[high] }.op == .assign_resolved_global
		mut builder := Builder{ code: unsafe { nil }, function: function }
		builder.patch(high, 42)
		assert unsafe { (&Instruction(instructions.data))[high] }.a == 42
	}
}

fn test_hashtable_sparse_free_slot_clear_reuse_and_field_update_are_full_width() {
	$if linux && amd64 {
		high := int(2147483648) + 11
		entries := sparse_container[HashtableEntry](high + 1)
		defer { release_sparse_container(entries) }
		owner := &Owner{}
		mut table := &Hashtable{
			owner:   owner
			mutable: true
			entries: entries
			buckets: {
				u64(123): high
			}
			size:    1
		}
		mut target_entries := unsafe { &HashtableEntry(entries.data) }
		unsafe { target_entries[high] = HashtableEntry{ key: integer(1), value: integer(41), hash: 123, live: true } }
		table.store(123, integer(1), integer(42), high)
		assert unsafe { (&HashtableEntry(entries.data))[high] }.value.whole() == 42
		table.remove(123, high, -1)
		assert table.free == high && table.size == 0
		assert unsafe { (&HashtableEntry(entries.data))[high] }.key.tag == .unspecified
		table.store(123, integer(2), integer(43), -1)
		assert table.free == -1 && table.size == 1 && table.buckets[123] == high
		assert unsafe { (&HashtableEntry(entries.data))[high] }.key.whole() == 2
		assert unsafe { (&HashtableEntry(entries.data))[high] }.value.whole() == 43
	}
}

fn test_equal_object_pair_set_probes_high_slots_without_pointer_narrowing() {
	$if linux && amd64 {
		length := int(1) << 33
		keys := sparse_container[ObjectPair](length)
		defer { release_sparse_container(keys) }
		high := int(2147483648) + 23
		// Both identity tokens refer to this foreign mapping, never to GC
		// allocations. Hashing/comparing them never dereferences either token.
		a := u64(keys.data)
		mask := u64(length - 1)
		low := (((a >> 3) * u64(0x9e3779b185ebca87)) ^ u64(high)) * u64(839798700976720815) & mask
		mut b := (a & ~((u64(1) << 36) - 1)) | (low << 3)
		if b < a { b += u64(1) << 36 }
		assert b >= a && b < a + u64(length * int(sizeof(ObjectPair)))
		assert int(pair_hash(voidptr(a), voidptr(b)) & mask) == high
		mut seen := ComparedPairs{ keys: keys }
		assert seen.insert(voidptr(a), voidptr(b))
		assert !seen.insert(voidptr(a), voidptr(b))
		assert unsafe { (&ObjectPair(keys.data))[high] }.a == voidptr(a)
		assert unsafe { (&ObjectPair(keys.data))[high] }.b == voidptr(b)
	}
}
