module scheme

import arena
import reader

fn syntax_input_header_is_in_scratch(origins &SyntaxInputOrigins) bool {
	return origins.storage.owns(voidptr(origins))
}

fn test_procedural_input_origins_header_stays_in_its_scratch_arena() {
	mut owner := arena.new()
	defer { owner.free() }
	owner.push()
	mut storage := arena.new(chunk_size: 1024)
	initial := owner.used()
	mut origins := new_syntax_input_origins(storage)
	owned_header := syntax_input_header_is_in_scratch(origins)
	origins.keep(0, reader.NodeId(42))
	correct := origins.nodes[0] == reader.NodeId(42)
	outer_bytes := owner.used() - initial
	storage.free()
	owner.pop()
	assert owned_header
	assert correct
	assert outer_bytes == 0
}
