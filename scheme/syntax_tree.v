module scheme

import reader

// A transformer retains only its own compact, immutable syntax graph. It does
// not retain the caller's complete reader document or compilation caches.
struct SyntaxTreeNode {
	kind reader.Kind
	car  i32 = -1
	cdr  i32 = -1
}

struct SyntaxIdentifier {
	context  &SyntaxLookupContext = unsafe { nil }
	name     string
	raw_name string
	binding  SyntaxBinding
	wrap     &SyntaxWrap = unsafe { nil }
}

@[heap]
struct SyntaxTree {
mut:
	nodes           []SyntaxTreeNode
	elements        []i32
	identifiers     []SyntaxIdentifier
	values          []Value
	context         &SyntaxLookupContext = unsafe { nil }
	record_contexts &RecordTreeContexts  = unsafe { nil }
	// Known only when the freezer has seen every incoming source reference.
	unique_subtrees bool
	// Custom markers use frozen identifier identity, including hygienic aliases.
	ellipsis_identifier i32 = -1
	ellipsis_literal    bool
}

struct FreezeSyntaxJob {
	source reader.NodeId
	target i32
}

struct SyntaxFreezer {
	code      &Code
	origins   &SyntaxInputOrigins = unsafe { nil }
	canonical bool
mut:
	tree           &SyntaxTree
	indices        map[reader.NodeId]i32
	names          map[string]i32
	pending        []FreezeSyntaxJob
	scope_contexts &RecordFreezeGroups = unsafe { nil }
}

fn (mut freezer SyntaxFreezer) reference(input reader.NodeId) !i32 {
	// Intern the canonical cell, not a label alias. Root aliases and backedges
	// must share one index so a self-cycle never acquires an extra prefix.
	source := if freezer.canonical { freezer.code.canonical_syntax_id(input)! } else { input }
	if index := freezer.indices[source] {
		if source != reader.nil_node && freezer.tree.unique_subtrees {
			if freezer.code.node(source)!.kind in [.pair, .vector] {
				freezer.tree.unique_subtrees = false
			}
		}
		return index
	}
	if freezer.tree.nodes.len >= 2147483647 {
		return failure('transformer syntax exceeds supported range')
	}
	index := i32(freezer.tree.nodes.len)
	freezer.tree.nodes << SyntaxTreeNode{}
	freezer.indices[source] = index
	if !isnil(freezer.origins) { freezer.origins.keep(index, source) }
	freezer.pending << FreezeSyntaxJob{source, index}
	return index
}

fn (mut b Builder) freeze_syntax(roots []reader.NodeId) !(&SyntaxTree, []i32) {
	return b.freeze_syntax_graph(roots, true)
}

// Transformer arguments are graphs, including cyclic fragments which a macro
// may discard. Only transformer definitions require a finite syntax tree.
fn (mut b Builder) freeze_syntax_input(roots []reader.NodeId) !(&SyntaxTree, []i32) {
	return b.freeze_syntax_graph(roots, false)
}

fn (mut b Builder) freeze_syntax_graph(roots []reader.NodeId, finite bool) !(&SyntaxTree, []i32) {
	return b.freeze_syntax_graph_origins(roots, finite, unsafe { nil })
}

fn (mut b Builder) freeze_syntax_graph_origins(roots []reader.NodeId, finite bool, origins &SyntaxInputOrigins) !(&SyntaxTree, []i32) {
	mut freezer := &SyntaxFreezer{
		code:      b.code
		origins:   origins
		canonical: !isnil(b.code.graphs) || b.code.doc.arena.has_labels()
		tree:      &SyntaxTree{ nodes: [SyntaxTreeNode{ kind: .empty_list }], unique_subtrees: true }
		indices:   {
			reader.nil_node: i32(0)
		}
	}
	unsafe { freezer.pending.flags.set(.noslices) }
	defer {
		freezer.release_scratch()
		unsafe { free(freezer) }
	}
	mut result := []i32{len: roots.len}
	for i, root in roots { result[i] = freezer.reference(root)! }
	for freezer.pending.len > 0 {
		job := freezer.pending.pop()
		node := b.code.node(job.source)!
		mut frozen := SyntaxTreeNode{ kind: node.kind }
		match node.kind {
			.empty_list {}
			.pair {
				frozen = SyntaxTreeNode{ kind: .pair, car: freezer.reference(node.car)!, cdr: freezer.reference(node.cdr)! }
			}
			.vector {
				if node.count > 2147483647 - freezer.tree.elements.len {
					return failure('transformer vector exceeds supported range')
				}
				start := freezer.tree.elements.len
				for i in 0 .. node.count {
					freezer.tree.elements << freezer.reference(b.code.vector_at(job.source, i)!)!
				}
				frozen = SyntaxTreeNode{ kind: .vector, car: i32(start), cdr: i32(node.count) }
			}
			.symbol {
				name := b.code.name(job.source)!
				index := if existing := freezer.names[name] {
					existing
				} else {
					index := i32(freezer.tree.identifiers.len)
					raw := if job.source >= reader.no_node && node.abbreviation != .alt_statement {
						external_identifier_spelling(name)
					} else {
						b.code.datum_name(job.source)!
					}
					group := freezer.freeze_record_context(mut b, name)
					if group != 0 {
						if isnil(freezer.tree.record_contexts) {
							freezer.tree.record_contexts = &RecordTreeContexts{}
						}
						freezer.tree.record_contexts.groups[index] = group
					}
					freezer.tree.identifiers << SyntaxIdentifier{ name: name, raw_name: raw, binding: b.freeze_resolved_syntax_binding(name)!, wrap: b.identifier_wrap(name), context: b.identifier_context(name) }
					freezer.names[name] = index
					index
				}
				frozen = SyntaxTreeNode{ kind: .symbol, car: index }
			}
			else {
				index := i32(freezer.tree.values.len)
				freezer.tree.values << b.code.datum(job.source)!
				frozen = SyntaxTreeNode{ kind: node.kind, car: index }
			}
		}
		freezer.tree.nodes[job.target] = frozen
	}
	if finite && freezer.canonical {
		freezer.tree.require_finite_transformer()!
	}
	return freezer.tree, result
}

fn (tree &SyntaxTree) symbol_name(id i32) ?string {
	node := tree.nodes[id]
	if node.kind != .symbol { return none }
	return tree.identifiers[node.car].name
}

fn (tree &SyntaxTree) ellipsis(id i32) bool {
	node := tree.nodes[id]
	return !tree.ellipsis_literal && node.kind == .symbol && if tree.ellipsis_identifier >= 0 {
		node.car == tree.ellipsis_identifier
	} else {
		tree.identifiers[node.car].raw_name == '...'
	}
}

fn (tree &SyntaxTree) wildcard(id i32) bool {
	node := tree.nodes[id]
	return node.kind == .symbol && tree.identifiers[node.car].raw_name == '_'
}
