module scheme

import reader

// Generated syntax uses negative IDs below the reader's -1 error sentinel.
// The lexer and reader remain unchanged. No pointer into either growable arena
// escapes; every link is a stable 32-bit index. Arena storage is created lazily.
struct SyntaxNode {
	kind    reader.Kind
	renamed bool
	car     reader.NodeId = reader.no_node
	cdr     reader.NodeId = reader.no_node
	origin  reader.NodeId = reader.no_node
}

struct SyntaxSymbol {
	name     string
	raw_name string
}

@[heap]
struct SyntaxArena {
mut:
	nodes          []SyntaxNode
	symbols        []SyntaxSymbol
	values         []Value
	symbol_ids     map[string]i32
	elements       []reader.NodeId
	enumerations   map[reader.NodeId]EnumerationDeclaration
	records        &RecordDeclarations   = unsafe { nil }
	record_names   &RecordSyntaxBindings = unsafe { nil }
	use_contexts   &SyntaxUseContexts    = unsafe { nil }
	compiled       bool
	aliases        map[string]IdentifierAlias
	alias_labels   []string
	globals        map[string]SyntaxBinding
	global_labels  []string
	serial         u64
	lexical_domain &SyntaxLexicalDomain = unsafe { nil }
}

fn (code &Code) source_origin(id reader.NodeId) reader.NodeId {
	if id == reader.nil_node && code.doc.arena.len() == 0 { return reader.no_node }
	if id >= reader.no_node { return id }
	index := -int(id) - 2
	if isnil(code.generated) { return reader.no_node }
	if index < code.generated.nodes.len { return code.generated.nodes[index].origin }
	return reader.no_node
}

fn (code &Code) node(id reader.NodeId) !reader.Node {
	if id == reader.nil_node { return reader.Node{ kind: .empty_list } }
	if id >= reader.no_node { return code.reader_node(id) }
	index := -int(id) - 2
	if isnil(code.generated) || index >= code.generated.nodes.len {
		return failure('invalid generated syntax node')
	}
	node := code.generated.nodes[index]
	// Compiler consumers need structural fields. Emit resolves provenance into
	// source IDs before these scratch cells are discarded.
	return reader.Node{
		kind:  node.kind
		car:   if node.kind == .pair { node.car } else { reader.no_node }
		cdr:   if node.kind == .pair { node.cdr } else { reader.no_node }
		first: if node.kind == .vector { int(node.car) } else { 0 }
		count: if node.kind == .vector { int(node.cdr) } else { 0 }
	}
}

fn (code &Code) vector_at(id reader.NodeId, index int) !reader.NodeId {
	if id >= reader.no_node {
		doc, local, base := code.reader_source(id)!
		return source_node(base, doc.arena.vector_at(local, index)!)
	}
	node := code.node(id)!
	if node.kind != .vector || index < 0 || index >= node.count {
		return failure('invalid syntax vector index')
	}
	return code.generated.elements[node.first + index]
}

fn (code &Code) atom_datum(id reader.NodeId) !Value {
	if id < -1 { return code.generated.values[code.generated.nodes[-int(id) - 2].car] }
	doc, local, _ := code.reader_source(id)!
	canonical := doc.arena.canonical_id(local)!
	node := doc.arena.node(canonical)!
	return match node.kind {
		.boolean { boolean(doc.arena.boolean_value(local)!) }
		.number { parse_number(number_view(doc.arena.source_text(), node.start, node.end))! }
		.character { character(doc.arena.character_value(local)!)! }
		.string_literal { text_value(.string, doc.arena.string_value(local)!) }
		.bytevector { read_bytevector_datum(doc, local, code.source_file(id))! }
		.keyword { text_value(.keyword, doc.arena.keyword_name(local)!) }
		else { return failure('expected an atomic datum') }
	}
}

fn (code &Code) datum_name(id reader.NodeId) !string {
	if id < -1 { return code.generated.symbols[code.generated.nodes[-int(id) - 2].car].raw_name }
	doc, local, _ := code.reader_source(id)!
	return doc.arena.symbol_name(local)
}

fn (mut code Code) syntax_arena() &SyntaxArena {
	if isnil(code.generated) {
		code.generated = &SyntaxArena{}
		// Only stable indices and copied element values leave these buffers.
		// Reuse their previous growth storage; payloads keep their own owners.
		unsafe {
			code.generated.nodes.flags.set(.noslices)
			code.generated.symbols.flags.set(.noslices)
			code.generated.values.flags.set(.noslices)
			code.generated.elements.flags.set(.noslices)
		}
	}
	return code.generated
}

fn (mut code Code) syntax_node(node SyntaxNode) !reader.NodeId {
	mut arena := code.syntax_arena()
	if arena.compiled { return failure('cannot change compiled syntax') }
	if arena.nodes.len >= 2147483646 { return failure('generated syntax exceeds supported range') }
	id := reader.NodeId(-2 - arena.nodes.len)
	arena.nodes << node
	return id
}

fn (mut code Code) syntax_symbol(name string, raw_name string, origin reader.NodeId) !reader.NodeId {
	mut arena := code.syntax_arena()
	if arena.compiled { return failure('cannot change compiled syntax') }
	index := if existing := arena.symbol_ids[name] {
		if arena.symbols[existing].raw_name != raw_name {
			return failure('inconsistent generated identifier')
		}
		existing
	} else {
		index := i32(arena.symbols.len)
		arena.symbols << SyntaxSymbol{name, raw_name}
		arena.symbol_ids[name] = index
		index
	}
	return code.syntax_node(SyntaxNode{ kind: .symbol, renamed: name.len > 0 && name[0] == 0, car: reader.NodeId(index), origin: code.source_origin(origin) })
}

fn (mut code Code) syntax_atom(value Value, origin reader.NodeId) !reader.NodeId {
	if value.tag == .symbol {
		return code.syntax_symbol(external_identifier_key(value.text()), value.text(), origin)
	}
	kind := match value.tag {
		.nil { reader.Kind.empty_list }
		.boolean { reader.Kind.boolean }
		.integer, .rational, .real, .big_integer, .big_rational, .exact_complex, .inexact_complex {
			reader.Kind.number
		}
		.character { reader.Kind.character }
		.string { reader.Kind.string_literal }
		.bytevector { reader.Kind.bytevector }
		.keyword { reader.Kind.keyword }
		else { return failure('value cannot appear as an atomic syntax datum') }
	}
	if kind == .empty_list {
		return code.syntax_node(SyntaxNode{ kind: kind, renamed: true, origin: code.source_origin(origin) })
	}
	mut arena := code.syntax_arena()
	if arena.compiled { return failure('cannot change compiled syntax') }
	index := reader.NodeId(arena.values.len)
	arena.values << literal_value(value)
	return code.syntax_node(SyntaxNode{ kind: kind, renamed: true, car: index, origin: code.source_origin(origin) })
}

fn (mut code Code) syntax_pair(car reader.NodeId, cdr reader.NodeId, origin reader.NodeId) !reader.NodeId {
	return code.syntax_node(SyntaxNode{ kind: .pair, renamed: code.syntax_renamed(car) && code.syntax_renamed(cdr), car: car, cdr: cdr, origin: code.source_origin(origin) })
}

fn (mut code Code) syntax_list(items []reader.NodeId, origin reader.NodeId) !reader.NodeId {
	if items.len == 0 { return code.syntax_atom(nil_value(), origin) }
	mut tail := reader.nil_node
	for i := items.len - 1; i >= 0; i-- { tail = code.syntax_pair(items[i], tail, origin)! }
	return tail
}

fn (mut code Code) syntax_vector(items []reader.NodeId, origin reader.NodeId) !reader.NodeId {
	mut arena := code.syntax_arena()
	if arena.compiled { return failure('cannot change compiled syntax') }
	if items.len > 2147483647 - arena.elements.len {
		return failure('generated syntax vector exceeds supported range')
	}
	start := arena.elements.len
	arena.elements << items
	mut renamed := true
	for item in items {
		if !code.syntax_renamed(item) {
			renamed = false
			break
		}
	}
	return code.syntax_node(SyntaxNode{ kind: .vector, renamed: renamed, car: reader.NodeId(start), cdr: reader.NodeId(items.len), origin: code.source_origin(origin) })
}

fn (code &Code) syntax_renamed(id reader.NodeId) bool {
	if id == reader.nil_node { return true }
	if id < reader.no_node { return code.generated.nodes[-int(id) - 2].renamed }
	node := code.reader_node(id) or { return false }
	return node.kind !in [.symbol, .pair, .vector]
}

fn (mut code Code) freeze_syntax_locations() {
	if isnil(code.generated) { return }
	mut arena := code.generated
	if arena.compiled { return }
	// Instruction origins already refer to retained source documents. Execution needs
	// neither generated cells nor a second provenance table for those cells.
	// Free only owned containers. Names, values, contexts and transformer
	// payloads can be retained by emitted code or frozen syntax objects.
	// []string.free() also frees its elements. Clear just the logical lengths
	// first so the calls below release only label backing storage.
	arena.alias_labels.clear()
	arena.global_labels.clear()
	unsafe {
		arena.nodes.free()
		arena.symbols.free()
		arena.values.free()
		arena.symbol_ids.free()
		arena.elements.free()
		arena.aliases.free()
		arena.alias_labels.free()
		arena.globals.free()
		arena.global_labels.free()
		arena.enumerations.free()
	}
	arena.nodes = []SyntaxNode{}
	arena.symbols = []SyntaxSymbol{}
	arena.values = []Value{}
	arena.symbol_ids = map[string]i32{}
	arena.elements = []reader.NodeId{}
	arena.aliases = map[string]IdentifierAlias{}
	arena.alias_labels = []string{}
	arena.globals = map[string]SyntaxBinding{}
	arena.global_labels = []string{}
	arena.enumerations = map[reader.NodeId]EnumerationDeclaration{}
	arena.records = unsafe { nil }
	code.record_uids = unsafe { nil }
	arena.record_names = unsafe { nil }
	arena.use_contexts = unsafe { nil }
	arena.compiled = true
}

fn (mut generated SyntaxArena) set_alias(name string, binding IdentifierAlias) {
	if name !in generated.aliases { generated.alias_labels << name.clone() }
	generated.aliases[name] = binding
}

fn (mut generated SyntaxArena) set_global_binding(name string, binding SyntaxBinding) {
	if name !in generated.globals { generated.global_labels << name.clone() }
	generated.globals[name] = binding
}

// Host-side tests may prepare maps directly. Repair the compiler-only label
// index for those maps; normal writers register each key once without cloning
// every string key during subsequent snapshot traversals.
fn (mut generated SyntaxArena) prepare_binding_labels() {
	mut aliases_valid := generated.alias_labels.len == generated.aliases.len
	if aliases_valid {
		for name in generated.alias_labels {
			if name !in generated.aliases {
				aliases_valid = false
				break
			}
		}
	}
	if !aliases_valid {
		generated.alias_labels = []string{cap: generated.aliases.len}
		for name, _ in generated.aliases { generated.alias_labels << name }
	}
	mut globals_valid := generated.global_labels.len == generated.globals.len
	if globals_valid {
		for name in generated.global_labels {
			if name !in generated.globals {
				globals_valid = false
				break
			}
		}
	}
	if !globals_valid {
		generated.global_labels = []string{cap: generated.globals.len}
		for name, _ in generated.globals { generated.global_labels << name }
	}
}
