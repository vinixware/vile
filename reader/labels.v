module reader

import arena
import lexer

struct LabelRequirement {
	index int
	token lexer.TokenSpan
}

struct LabelEntry {
	token lexer.TokenSpan
mut:
	definition    lexer.TokenSpan
	defined       bool
	target        NodeId = no_node
	alias         int    = -1
	kind          Kind
	resolved      NodeId = no_node
	resolved_kind Kind
	status        u8
}

// Parser-only storage. All retained graph edges are pointer-free arena cells;
// the standard lexical arena below is released before publishing a Document.
@[heap]
struct LabelTable {
mut:
	storage          arena.Arena
	names            map[string]int
	entries          []LabelEntry
	references       []NodeId
	path             []int
	required_numbers []LabelRequirement
}

fn new_label_table() &LabelTable {
	mut storage := arena.new(chunk_size: 4096)
	mut published := false
	defer { if !published { storage.free() } }
	table := allocate_label_table(storage)
	published = true
	return table
}

fn allocate_label_table(storage arena.Arena) &LabelTable {
	storage.push()
	defer { storage.pop() }
	mut table := &LabelTable{ storage: storage }
	unsafe {
		table.entries.flags.set(.noslices)
		table.references.flags.set(.noslices)
		table.path.flags.set(.noslices)
		table.required_numbers.flags.set(.noslices)
	}
	return table
}

fn (mut table LabelTable) release() {
	// Header belongs to the same scratch owner; free through a local handle so
	// Arena.free does not write its nil handle back into already-freed storage.
	mut storage := table.storage
	storage.free()
}

fn label_key(source string, token lexer.TokenSpan) string {
	mut start := token.start + 1
	end := token.end - 1
	for start + 1 < end && source[start] == `0` { start++ }
	return unsafe { (&char(source.str + start)).vstring_literal_with_len(end - start) }
}

fn (mut table LabelTable) index(source string, token lexer.TokenSpan) int {
	key := label_key(source, token)
	if index := table.names[key] { return index }
	return table.add_label(key, token)
}

fn (mut table LabelTable) add_label(key string, token lexer.TokenSpan) int {
	table.storage.push()
	defer { table.storage.pop() }
	index := table.entries.len
	table.names[key] = index
	table.entries << LabelEntry{ token: token }
	return index
}

fn (mut table LabelTable) definition(index int, token lexer.TokenSpan) ! {
	if table.entries[index].defined {
		return read_error(token, 'duplicate datum label definition', false)
	}
	table.entries[index].defined = true
	table.entries[index].definition = token
}

fn (mut table LabelTable) target(index int, target NodeId, alias int, kind Kind) {
	table.entries[index].target = target
	table.entries[index].alias = alias
	table.entries[index].kind = kind
}

fn (mut table LabelTable) add_reference(id NodeId) {
	table.storage.push()
	defer { table.storage.pop() }
	table.references << id
}

fn (mut table LabelTable) path_push(index int) {
	table.storage.push()
	defer { table.storage.pop() }
	table.path << index
}

fn (mut table LabelTable) resolve() ! {
	for start in 0 .. table.entries.len {
		if table.entries[start].status == 2 { continue }
		unsafe { table.path.len = 0 }
		mut cursor := start
		mut result := no_node
		mut kind := Kind.empty_list
		for {
			entry := table.entries[cursor]
			if !entry.defined {
				return read_error(entry.token, 'undefined datum label reference', false)
			}
			if entry.status == 2 {
				result = entry.resolved
				kind = entry.resolved_kind
				break
			}
			if entry.status == 1 {
				return read_error(entry.definition, 'datum label alias cycle has no value', false)
			}
			table.entries[cursor].status = 1
			table.path_push(cursor)
			if entry.alias < 0 {
				result = entry.target
				kind = entry.kind
				break
			}
			cursor = entry.alias
		}
		for index in table.path {
			table.entries[index].resolved = result
			table.entries[index].resolved_kind = kind
			table.entries[index].status = 2
		}
	}
	for requirement in table.required_numbers {
		if table.entries[requirement.index].resolved_kind != .number {
			return read_error(requirement.token, 'bytevector elements must be number datums', false)
		}
	}
}

fn (mut table LabelTable) require_number(index int, token lexer.TokenSpan) {
	table.storage.push()
	defer { table.storage.pop() }
	table.required_numbers << LabelRequirement{ index: index, token: token }
}

fn (mut table LabelTable) reset() {
	table.storage.push()
	defer { table.storage.pop() }
	table.names.clear()
	unsafe {
		table.entries.len = 0
		table.references.len = 0
		table.path.len = 0
		table.required_numbers.len = 0
	}
}

fn (mut p Parser) labels() &LabelTable {
	if isnil(p.label_work) { p.label_work = new_label_table() }
	return p.label_work
}

@[noinline]
fn (mut p Parser) read_label(depth int) !NodeId {
	token := p.token
	line_index := p.line_index
	mut labels := p.labels()
	index := labels.index(p.arena.source, token)
	definition := token.kind == .label_definition
	if definition { labels.definition(index, token)! }
	id := p.arena.add(Cell{ kind: .reference, car: NodeId(index), start: token.start, end: token.end, line_index: line_index })!
	labels.add_reference(id)
	p.advance()!
	if definition {
		if p.token.kind == .eof { return read_error(token, 'datum label needs a value', true) }
		target := p.read_element(depth + 1)!
		n := p.arena.stored(target)
		labels.target(index, target, if n.kind == .reference { int(n.car) } else { -1 }, n.kind)
		old := p.arena.stored(id)
		p.arena.put_reserved(int(id), Cell{ ...old, end: n.end })
	}
	return id
}

@[noinline]
fn (mut p Parser) finish_labels(first int) ! {
	if isnil(p.label_work) || p.label_work.entries.len == 0 { return }
	mut labels := p.label_work
	labels.resolve()!
	for id in labels.references {
		n := p.arena.stored(id)
		target := labels.entries[int(n.car)].resolved
		p.arena.put_reserved(int(id), Cell{ ...n, car: target })
		original := p.arena.stored(target)
		p.arena.put_reserved(int(target), Cell{ ...original, flags: original.flags | 32 })
	}
	p.arena.flags |= 1
	// Bytevector numeric aliases are structural numbers only after resolution;
	// exactness and0..255 remain the runtime's normal numeric conversion policy.
	for index in first .. p.arena.nodes.len {
		n := p.arena.stored(NodeId(index))
		if n.kind != .bytevector { continue }
		for offset in 0 .. int(n.cdr) {
			id := p.arena.element(int(n.car) + offset)
			value := p.arena.semantic_cell(id)!
			if value.kind != .number {
				span := p.arena.stored(id)
				line, column := p.arena.position(span)
				return ReadError{ offset: span.start, line: line, column: column, message: 'bytevector elements must be number datums' }
			}
		}
	}
	labels.reset()
}
