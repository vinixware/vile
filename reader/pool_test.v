module reader

fn test_cell_pool_growth_preserves_every_initialized_field() {
	mut pool := new_cell_pool(1)
	for i in 0 .. 20000 {
		pool.ensure_cap(i + 1)
		// The test has established the destination capacity; publish afterwards.
		unsafe {
			pool.data[i] = Cell{
				kind:         .pair
				abbreviation: .quasiquote
				car:          NodeId(i)
				cdr:          NodeId(i - 1)
				line_index:   u32(i + 1)
				start:        i * 123456
				end:          i * 123456 + 99
			}
		}
		pool.len++
	}
	gc_collect()
	for i in 0 .. pool.len {
		n := unsafe { pool.data[i] }
		assert n.kind == .pair
		assert n.abbreviation == .quasiquote
		assert n.car == NodeId(i)
		assert n.cdr == NodeId(i - 1)
		assert n.line_index == u32(i + 1)
		assert n.start == i * 123456
		assert n.end == i * 123456 + 99
	}
	// This pool is private to the test and no view is used after release.
	unsafe { free(pool.data) }
}

fn test_atomic_arena_keeps_sources_and_old_documents_alive() {
	first_source := '(EARLY "a\\\"b" #(x y))\n' + '(later 123)\n'.repeat(10000)
	first := read_all(first_source) or { panic(err) }
	for _ in 0 .. 5 {
		other := read_all('#(1 2 3)\n'.repeat(10000)) or { panic(err) }
		gc_collect()
		assert first.arena.write(first.forms[0]) or { panic(err) } == '(early "a\\\"b" #(x y))'
		assert first.arena.write(first.forms.last()) or { panic(err) } == '(later 123)'
		assert first.arena.source_text() == first_source
		assert other.arena.write(other.forms.last()) or { panic(err) } == '#(1 2 3)'
	}
}
