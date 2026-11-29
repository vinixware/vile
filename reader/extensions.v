module reader

@[params]
pub struct ReadOptions {
pub:
	fold_case bool = true
	// Keep an independent source for a completed document. Failed reads never retain it.
	copy_source bool
}

pub fn (d &Document) final_fold_case() bool { return d.arena.flags & 2 == 0 }

pub fn (a &DatumArena) has_labels() bool { return a.flags & 1 != 0 }

pub fn (a &DatumArena) canonical_id(id NodeId) !NodeId {
	n := a.cell(id)!
	if n.kind != .reference { return id }
	if n.car < 0 || int(n.car) >= a.nodes.len { return error('invalid reader reference target') }
	return n.car
}

fn (a &DatumArena) semantic_cell(id NodeId) !Cell { return a.stored(a.canonical_id(id)!) }

pub fn (a &DatumArena) bytevector_length(id NodeId) !int {
	n := a.semantic_cell(id)!
	if n.kind != .bytevector { return error('reader node is not a bytevector') }
	return int(n.cdr)
}

pub fn (a &DatumArena) bytevector_at(id NodeId, index int) !NodeId {
	n := a.semantic_cell(id)!
	if n.kind != .bytevector || index < 0 || index >= int(n.cdr) {
		return error('invalid reader bytevector element')
	}
	return a.element(int(n.car) + index)
}

pub fn (a &DatumArena) symbol_matches(id NodeId, canonical_ascii string) !bool {
	n := a.semantic_cell(id)!
	if n.kind != .symbol { return error('reader node is not a symbol') }
	return source_symbol_matches(a.source, n, canonical_ascii)
}

fn source_symbol_matches(source string, n Cell, canonical_ascii string) bool {
	if n.abbreviation != .none { return abbreviation_name(n.abbreviation) == canonical_ascii }
	if n.flags & (2 | 4 | 16) != 0 {
		mut cursor := identifier_cursor(source, n)
		for expected in canonical_ascii {
			if cursor.next() != rune(expected) { return false }
		}
		return cursor.next() == rune(-1)
	}
	if n.end - n.start != canonical_ascii.len { return false }
	for i in 0 .. canonical_ascii.len {
		c := source[n.start + i]
		if n.flags & 1 == 0 && c >= `A` && c <= `Z` {
			if c + 32 != canonical_ascii[i] { return false }
		} else if c != canonical_ascii[i] {
			return false
		}
	}
	return true
}
