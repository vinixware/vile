module scheme

import reader

struct RenameSyntaxJob {
	source reader.NodeId
	target reader.NodeId
}

struct SyntaxRenamer {
mut:
	indices map[reader.NodeId]reader.NodeId
	names   map[string]string
	pending []RenameSyntaxJob
}

fn (mut b Builder) rename_reference(source reader.NodeId, mut state SyntaxRenamer) !reader.NodeId {
	if b.code.syntax_renamed(source) { return source }
	key := if !isnil(b.code.graphs) { b.code.canonical_syntax_id(source)! } else { source }
	if target := state.indices[key] { return target }
	node := b.code.node(source)!
	origin := b.code.source_origin(source)
	if node.kind == .symbol {
		original := b.code.name(source)!
		name := if existing := state.names[original] {
			existing
		} else {
			binding := b.resolve_binding(original)
			alias := b.code.identifier_alias(IdentifierAlias{ binding: binding, use_site: true, use_scope: b.scope, use_name: original })!
			state.names[original] = alias
			alias
		}
		target := b.code.syntax_symbol(name, b.code.datum_name(source)!, origin)!
		state.indices[key] = target
		return target
	}
	// Scalar input stays in the reader arena, without decoding numeric text or
	// allocating another literal. Only compound input needs generated cells.
	target := b.code.syntax_node(SyntaxNode{ kind: node.kind, renamed: true, origin: origin })!
	state.indices[key] = target
	if !isnil(b.code.graphs) { b.code.inherit_graph_identity(b.code, key, target)! }
	state.pending << RenameSyntaxJob{source, target}
	return target
}

// Normalize an input context once. Later macro invocations reuse complete
// normalized subtrees, so composing macros does not repeatedly copy an argument.
fn (mut b Builder) rename_syntax(source reader.NodeId) !reader.NodeId {
	first_alias := if isnil(b.code.generated) { u64(0) } else { b.code.generated.serial }
	mut state := SyntaxRenamer{}
	root := b.rename_reference(source, mut state)!
	for state.pending.len > 0 {
		job := state.pending.pop()
		node := b.code.node(job.source)!
		mut result := SyntaxNode{ kind: node.kind, renamed: true, origin: b.code.source_origin(job.source) }
		if node.kind == .pair {
			car := b.rename_reference(node.car, mut state)!
			cdr := b.rename_reference(node.cdr, mut state)!
			result = SyntaxNode{ kind: .pair, renamed: true, car: car, cdr: cdr, origin: result.origin }
		} else {
			if node.count > 2147483647 - b.code.generated.elements.len {
				return failure('generated syntax vector exceeds supported range')
			}
			start := b.code.generated.elements.len
			// The private reserved range is filled before publishing the root;
			// only integer IDs live here, so unfilled slots cannot hide GC roots.
			unsafe { b.code.generated.elements.grow_len(node.count) }
			for i in 0 .. node.count {
				child := b.rename_reference(b.code.vector_at(job.source, i)!, mut state)!
				b.code.generated.elements[start + i] = child
			}
			result = SyntaxNode{ kind: .vector, renamed: true, car: reader.NodeId(start), cdr: reader.NodeId(node.count), origin: result.origin }
		}
		b.code.generated.nodes[-int(job.target) - 2] = result
	}
	if state.names.len > 0 {
		b.code.keep_syntax_use_context(b.code.syntax_seed, first_alias + 1, b.code.generated.serial, b.code.syntax_namespace_identity(), state.names)
	}
	return root
}
