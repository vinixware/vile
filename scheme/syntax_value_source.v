module scheme

import arena
import reader

// A temporary indexed view lets the existing graph materializer copy runtime
// structure without parsing it or thawing wrapped fragments into another tree.
struct SyntaxValueNode {
	value Value
mut:
	car i32 = -1
	cdr i32 = -1
}

@[heap]
struct SyntaxValueDocument {
mut:
	nodes map[i32]i32
}

@[heap]
struct SyntaxValueSource {
	root     Value
	wrapping bool
	context  &SyntaxLookupContext = unsafe { nil }
	wrap     &SyntaxWrap          = unsafe { nil }
	owner    &Owner               = unsafe { nil }
	anchor   &SyntaxIdentifier    = unsafe { nil }
	storage  arena.Arena
mut:
	root_car   i32 = -1
	root_cdr   i32 = -1
	nodes      []SyntaxValueNode
	containers map[voidptr]i32
	documents  map[voidptr]&SyntaxValueDocument
	symbols    map[string]Value
	pool       &SyntaxObjectData = unsafe { nil }
}

fn (source &SyntaxValueSource) value(id reader.NodeId) Value {
	return if id == 0 { source.root } else { source.nodes[id - 1].value }
}

fn (mut source SyntaxValueSource) reference(value Value) !reader.NodeId {
	if value.tag in [.pair, .vector] {
		if source.root.tag == value.tag && source.root.pointer() == value.pointer() {
			return reader.NodeId(0)
		}
		if id := source.containers[value.pointer()] { return reader.NodeId(id) }
	} else if value.tag == .syntax && !source.wrapping {
		if source.root.tag == .syntax && eqv(source.root, value) { return reader.NodeId(0) }
		if doc := source.documents[value.pointer()] {
			if id := doc.nodes[value.syntax_index] { return reader.NodeId(id) }
		}
	}
	if source.nodes.len >= 2147483646 {
		return failure('syntax conversion exceeds supported range')
	}
	id := i32(source.nodes.len + 1)
	source.storage.push()
	defer { source.storage.pop() }
	source.nodes << SyntaxValueNode{ value: value }
	if value.tag in [.pair, .vector] {
		source.containers[value.pointer()] = id
	} else if value.tag == .syntax && !source.wrapping {
		mut document := source.documents[value.pointer()] or {
			created := &SyntaxValueDocument{}
			source.documents[value.pointer()] = created
			created
		}
		document.nodes[value.syntax_index] = id
	}
	return reader.NodeId(id)
}

fn (source &SyntaxValueSource) kind(value Value) !reader.Kind {
	if value.tag == .syntax && !source.wrapping {
		object := syntax_object_ref(value)!
		return object.data.tree.nodes[object.index].kind
	}
	return match value.tag {
		.pair { reader.Kind.pair }
		.vector { reader.Kind.vector }
		.nil { reader.Kind.empty_list }
		.symbol { reader.Kind.symbol }
		.boolean { reader.Kind.boolean }
		.integer, .rational, .real, .big_integer, .big_rational, .exact_complex, .inexact_complex {
			reader.Kind.number
		}
		.character { reader.Kind.character }
		.string { reader.Kind.string_literal }
		.bytevector { reader.Kind.bytevector }
		.keyword { reader.Kind.keyword }
		// Other nonsymbol values are valid unwrapped syntax leaves.
		else { reader.Kind.reference }
	}
}

fn (mut source SyntaxValueSource) node(id reader.NodeId) !reader.Node {
	value := source.value(id)
	kind := source.kind(value)!
	if kind == .pair {
		cached_car := if id == 0 { source.root_car } else { source.nodes[id - 1].car }
		if cached_car >= 0 {
			return reader.Node{
				kind: .pair
				car:  reader.NodeId(cached_car)
				cdr:  reader.NodeId(if id == 0 {
					source.root_cdr
				} else {
					source.nodes[id - 1].cdr
				})
			}
		}
		car, cdr := if value.tag == .pair {
			value.pair_parts()!
		} else {
			syntax_car(value)!, syntax_cdr(value)!
		}
		first := source.reference(car)!
		last := source.reference(cdr)!
		// Interning may grow nodes; retain indexes instead of borrowed entries.
		if id == 0 {
			source.root_car = i32(first)
			source.root_cdr = i32(last)
		} else {
			source.nodes[id - 1].car = i32(first)
			source.nodes[id - 1].cdr = i32(last)
		}
		return reader.Node{ kind: .pair, car: first, cdr: last }
	}
	if kind == .vector {
		length := if value.tag == .vector {
			value.vector_pointer().items.len
		} else {
			object := syntax_object_ref(value)!
			int(object.data.tree.nodes[object.index].cdr)
		}
		return reader.Node{ kind: .vector, count: length }
	}
	return reader.Node{ kind: kind }
}

fn (mut source SyntaxValueSource) vector_at(id reader.NodeId, index int) !reader.NodeId {
	value := source.value(id)
	child := if value.tag == .vector {
		value.vector_pointer().items[index]
	} else {
		syntax_vector_ref(value, index)!
	}
	return source.reference(child)
}

fn (mut source SyntaxValueSource) symbol(name string) !Value {
	if cached := source.symbols[name] { return cached }
	value := if source.wrapping {
		if isnil(source.context) {
			return failure('identifier lacks its arbitrary-name syntax context')
		}
		if isnil(source.pool) {
			source.pool = &SyntaxObjectData{ tree: &SyntaxTree{}, owner: source.owner, context: source.context }
		}
		mut tree := source.pool.tree
		if tree.nodes.len >= 2147483647 {
			return failure('syntax identifier count exceeds supported range')
		}
		// One owned compiler spelling also owns its external-name suffix. This
		// severs scratch symbol-string borrows without making a second copy.
		key := if name.len == 0 {
			external_identifier_prefix
		} else if name[0] == 0 {
			// Encoding already allocates an owned spelling.
			external_identifier_key(name)
		} else {
			name.clone()
		}
		raw := external_identifier_spelling(key)
		index := i32(tree.nodes.len)
		tree.nodes << SyntaxTreeNode{ kind: .symbol, car: i32(tree.identifiers.len) }
		// Recreating the anchor's own spelling preserves its complete location,
		// including a pending private declaration. Arbitrary other names still
		// use the detached lexical context and its mark-aware lookup rules.
		binding := if !isnil(source.anchor) && raw == source.anchor.raw_name {
			source.anchor.binding
		} else {
			source.context.binding_with_marks(key, source.wrap)
		}
		tree.identifiers << SyntaxIdentifier{ name: key, raw_name: raw, binding: freeze_syntax_binding(binding)!, wrap: source.wrap }
		wrapped_syntax(source.pool, int(index))!
	} else {
		text_value(.symbol, name)
	}
	source.storage.push()
	defer { source.storage.pop() }
	source.symbols[name] = value
	return value
}

fn (mut source SyntaxValueSource) atom(id reader.NodeId) !Value {
	value := source.value(id)
	if source.wrapping {
		return if value.tag == .symbol { source.symbol(value.text())! } else { value }
	}
	if value.tag == .symbol { return failure('unwrapped symbol is not a syntax identifier') }
	if value.tag != .syntax { return value }
	object := syntax_object_ref(value)!
	node := object.data.tree.nodes[object.index]
	if node.kind == .symbol {
		return source.symbol(object.data.tree.identifiers[node.car].raw_name)
	}
	return graph_source_atom(object.data.tree, reader.NodeId(object.index))
}

fn map_syntax_value_graph(value Value, wrapping bool, context &SyntaxLookupContext, wrap &SyntaxWrap, owner &Owner) !Value {
	return map_anchored_syntax_value_graph(value, wrapping, context, wrap, owner, unsafe { nil })
}

fn map_anchored_syntax_value_graph(value Value, wrapping bool, context &SyntaxLookupContext, wrap &SyntaxWrap, owner &Owner, anchor &SyntaxIdentifier) !Value {
	mut storage := arena.new(chunk_size: 1024)
	defer { storage.free() }
	mut source, mut cache := new_anchored_syntax_value_source(value, wrapping, context, wrap, owner, anchor, storage)
	return materialize_datum_graph(source, reader.NodeId(0), mut cache, false)
}

fn new_anchored_syntax_value_source(value Value, wrapping bool, context &SyntaxLookupContext, wrap &SyntaxWrap, owner &Owner, anchor &SyntaxIdentifier, storage arena.Arena) (&SyntaxValueSource, map[reader.NodeId]Value) {
	storage.push()
	defer { storage.pop() }
	mut source := &SyntaxValueSource{ root: value, wrapping: wrapping, context: context, wrap: wrap, owner: owner, anchor: anchor, storage: storage }
	mut cache := map[reader.NodeId]Value{}
	// No registry slice or entry address escapes this one-call facade.
	unsafe { source.nodes.flags.set(.noslices) }
	return source, cache
}
