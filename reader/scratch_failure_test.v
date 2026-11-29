module reader

import arena
import lexer

struct ReaderScratchFailure {
mut:
	reason ?arena.AllocationFailure
}

fn attempt_label_scratch(mut result ReaderScratchFailure) {
	defer {
		if message := recover() {
			result.reason = arena.allocation_failure() or { panic(message) }
		}
	}
	mut table := new_label_table()
	table.release()
}

fn attempt_label_index(mut table LabelTable, mut result ReaderScratchFailure) {
	defer {
		if message := recover() {
			result.reason = arena.allocation_failure() or { panic(message) }
		}
	}
	table.index('#1=', lexer.TokenSpan{ start: 0, end: 3 })
}

fn attempt_print_scratch(doc Document, mut result ReaderScratchFailure) {
	defer {
		if message := recover() {
			result.reason = arena.allocation_failure() or { panic(message) }
		}
	}
	doc.arena.write(doc.forms[0]) or { panic(err) }
}

fn test_denied_label_table_construction_restores_the_callers_allocator() {
	mut owner := arena.new(limits: arena.ChunkLimits{ max_live_bytes: 0 })
	defer { owner.free() }
	mut result := ReaderScratchFailure{}
	owner.push()
	attempt_label_scratch(mut result)
	restored := owner.is_current()
	if !restored {
		child := v_arena_current()
		unsafe {
			v_arena_pop(child)
			v_arena_free(child)
		}
	}
	owner.pop()
	assert restored
	assert (result.reason or { panic('expected scratch denial') }) == .chunk_limit
}

fn test_denied_label_index_growth_restores_the_callers_allocator() {
	mut owner := arena.new()
	defer { owner.free() }
	mut storage := arena.new(limits: arena.ChunkLimits{ max_live_bytes: 0 })
	defer { storage.free() }
	mut table := LabelTable{ storage: storage }
	mut result := ReaderScratchFailure{}
	owner.push()
	attempt_label_index(mut table, mut result)
	restored := owner.is_current()
	if !restored { unsafe { v_arena_pop(v_arena_current()) } }
	owner.pop()
	assert restored
	assert (result.reason or { panic('expected scratch denial') }) == .chunk_limit
	assert table.entries.len == 0
}

fn test_denied_graph_print_scratch_restores_the_callers_allocator() {
	doc := read_all('#0=(1 . #0#)')!
	mut owner := arena.new(limits: arena.ChunkLimits{ max_live_bytes: 0 })
	defer { owner.free() }
	mut result := ReaderScratchFailure{}
	owner.push()
	attempt_print_scratch(doc, mut result)
	restored := owner.is_current()
	if !restored {
		child := v_arena_current()
		unsafe {
			v_arena_pop(child)
			v_arena_free(child)
		}
	}
	owner.pop()
	assert restored
	assert (result.reason or { panic('expected scratch denial') }) == .chunk_limit
}

fn attempt_alt_discard(mut parser AltParser, mut result ReaderScratchFailure) {
	defer {
		if message := recover() {
			result.reason = arena.allocation_failure() or { panic(message) }
		}
	}
	parser.discard_alt_expression(0, false) or { panic(err) }
}

fn test_denied_alt_discard_restores_the_parser_and_callers_allocator() {
	mut parser := AltParser{
		scanner: lexer.new_alt_scanner('1')!
		base:    Parser{ arena: DatumArena{ source: '1' } }
	}
	parser.base.own_buffers()
	parser.base.arena.nodes = new_cell_pool(64)
	parser.base.arena.initialize_sentinel()
	parser.advance()!
	original := parser.base
	mut owner := arena.new(limits: arena.ChunkLimits{ max_live_bytes: 0 })
	defer { owner.free() }
	mut result := ReaderScratchFailure{}
	owner.push()
	attempt_alt_discard(mut parser, mut result)
	restored := owner.is_current()
	restored_parser := parser.base.arena.nodes.data == original.arena.nodes.data
	if !restored {
		child := v_arena_current()
		unsafe {
			v_arena_pop(child)
			v_arena_free(child)
		}
	}
	owner.pop()
	parser.base = original
	parser.base.release_buffers(false)
	assert restored
	assert restored_parser
	assert (result.reason or { panic('expected scratch denial') }) == .chunk_limit
}
