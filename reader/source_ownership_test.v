module reader

import arena

fn test_both_readers_copy_source_only_for_a_complete_document() {
	for alt in [false, true] {
		mut bytes := 'original'.bytes()
		source := unsafe { tos(bytes.data, bytes.len) }
		doc := if alt {
			read_alt(source, copy_source: true)!
		} else {
			read_all(source, copy_source: true)!
		}
		bytes[0] = `x`
		assert doc.arena.source == 'original'
		assert voidptr(doc.arena.source.str) != voidptr(bytes.data)
	}
}

fn test_incomplete_read_uses_the_same_arena_bytes_with_either_source_ownership() {
	source := '(' + ' '.repeat(64 * 1024)
	for alt in [false, true] {
		mut used := [2]int{}
		for i in 0 .. 2 {
			mut region := arena.new()
			region.push()
			options := ReadOptions{ copy_source: i == 1 }
			if alt {
				if _ := read_alt(source, options) { panic('accepted incomplete Vile source') }
			} else {
				if _ := read_all(source, options) { panic('accepted incomplete Scheme source') }
			}
			used[i] = region.used()
			region.pop()
			region.free()
		}
		assert used[0] == used[1]
	}
}
