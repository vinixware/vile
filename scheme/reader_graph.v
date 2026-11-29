module scheme

import arena
import reader

// Only labelled/shared datum programs create this compiler-side state. It is
// never a VM field or a source/Scope backreference on a published value.
@[heap]
struct SyntaxGraphState {
mut:
	expressions    map[reader.NodeId]bool
	groups         []reader.NodeId
	staged         &SourceGraphPath          = unsafe { nil }
	generated      &GeneratedGraphIdentities = unsafe { nil }
	literals       &SourceGraphLiterals      = unsafe { nil }
	outer_literals &OuterGraphLiterals       = unsafe { nil }
}

// Keep map-key addresses on helper parameters. Taking the address of the
// caller's local key makes this V compiler heap-box it even for graph-free
// expressions, whose deferred cleanup never enters the map at all.
fn (code &Code) enter_graph_expression(id reader.NodeId) ! {
	mut state := code.graphs
	if id in state.expressions { return failure('cannot evaluate circular syntax') }
	state.expressions[id] = true
}

fn (code &Code) leave_graph_expression(id reader.NodeId) {
	mut state := code.graphs
	state.expressions.delete(id)
}

// Only a multi-form driver owns this registry. Its children receive one cache
// handle, never the registry, so continuations can replay each source occurrence
// without ordinary escaping closures retaining other outer datums' literals.
struct OuterGraphLiterals {
mut:
	forms map[reader.NodeId]&SourceGraphLiterals
}

// Literal identity belongs to one source driver, including its staged forms
// and detached library declarations. Keys are detached source coordinates;
// neither cache retains a Code, lexical Scope, or VM.
struct SourceGraphLiterals {
mut:
	sources map[u64]&SourceGraphLiteralSet
}

struct SourceGraphLiteralSet {
mut:
	values map[reader.NodeId]Value
}

fn (code &Code) graph_literal_owner() &SourceGraphLiterals {
	mut state := code.graphs
	if isnil(state.literals) { state.literals = &SourceGraphLiterals{} }
	return state.literals
}

// A multi-form source driver or library-file parser must never acquire its
// children's caches: one escaping closure would retain unrelated outer datums.
// Nested begins/includes/libraries inherit an already scoped owner's handle.
fn (code &Code) child_graph_literal_owner() &SourceGraphLiterals {
	if !isnil(code.graphs.literals) { return code.graphs.literals }
	return &SourceGraphLiterals{}
}

fn (code &Code) source_form_graph_literals(source reader.NodeId) &SourceGraphLiterals {
	mut state := code.graphs
	if !isnil(state.literals) { return state.literals }
	if isnil(state.outer_literals) { state.outer_literals = &OuterGraphLiterals{} }
	if owner := state.outer_literals.forms[source] { return owner }
	owner := &SourceGraphLiterals{}
	state.outer_literals.forms[source] = owner
	return owner
}

fn (code &Code) shared_graph_literal(id reader.NodeId) ?Value {
	if isnil(code.graphs) || isnil(code.graphs.literals) { return none }
	identity := code.source_graph_identity(id) or { return none }
	if source := code.graphs.literals.sources[identity.seed] {
		if value := source.values[identity.node] { return value }
	}
	return none
}

fn (code &Code) keep_shared_graph_literal(id reader.NodeId, value Value) ! {
	identity := code.source_graph_identity(id)!
	mut owner := code.graph_literal_owner()
	mut source := owner.sources[identity.seed] or {
		created := &SourceGraphLiteralSet{}
		owner.sources[identity.seed] = created
		created
	}
	source.values[identity.node] = value
}

struct SourceGraphIdentity {
	seed u64
	node reader.NodeId
}

// Detached coordinates survive staged imports without keeping parent Code,
// source cursors, compiler scopes, or VM pointers alive.
struct SourceGraphPath {
	identity SourceGraphIdentity
	parent   &SourceGraphPath = unsafe { nil }
}

struct GeneratedGraphIdentities {
mut:
	nodes map[reader.NodeId]SourceGraphIdentity
}

fn (code &Code) source_graph_identity(id reader.NodeId) !SourceGraphIdentity {
	key := code.canonical_syntax_id(id)!
	if key >= reader.no_node {
		// Separate staged includes can fork source tables at the same virtual
		// base. The table's detached creating context distinguishes those IDs.
		seed := if !isnil(code.sources) && int(key) >= code.sources.first {
			code.sources.graph_seed
		} else {
			u64(0)
		}
		return SourceGraphIdentity{ seed: seed, node: key }
	}
	if !isnil(code.graphs) && !isnil(code.graphs.generated) {
		if identity := code.graphs.generated.nodes[key] { return identity }
	}
	return SourceGraphIdentity{ seed: code.syntax_seed, node: key }
}

fn (mut code Code) inherit_graph_identity(parent &Code, source reader.NodeId, target reader.NodeId) ! {
	if isnil(code.graphs) || target >= reader.no_node { return }
	if isnil(code.graphs.generated) { code.graphs.generated = &GeneratedGraphIdentities{} }
	code.graphs.generated.nodes[target] = parent.source_graph_identity(source)!
}

fn (mut code Code) enter_source_group(id reader.NodeId) ! {
	if isnil(code.graphs) { return }
	identity := code.source_graph_identity(id)!
	mut path := code.graphs.staged
	for !isnil(path) {
		if path.identity.seed == identity.seed && path.identity.node == identity.node {
			return failure('cannot evaluate circular syntax')
		}
		path = path.parent
	}
	code.graphs.staged = &SourceGraphPath{ identity: identity, parent: code.graphs.staged }
}

fn (mut code Code) enter_syntax_group(id reader.NodeId) ! {
	if isnil(code.graphs) { return }
	key := code.canonical_syntax_id(id)!
	for active in code.graphs.groups {
		if active == key { return failure('cannot evaluate circular syntax') }
	}
	code.graphs.groups << key
}

fn (mut code Code) enable_datum_graphs() {
	if isnil(code.graphs) { code.graphs = &SyntaxGraphState{} }
}

fn (code &Code) canonical_syntax_id(id reader.NodeId) !reader.NodeId {
	if id == reader.nil_node || id < reader.no_node { return id }
	doc, local, base := code.reader_source(id)!
	return source_node(base, doc.arena.canonical_id(local)!)
}

// Floyd traversal needs no per-list set and only runs on graph-bearing input.
fn (code &Code) require_finite_spine(id reader.NodeId) ! {
	mut slow := id
	mut fast := id
	for {
		first := code.node(fast)!
		if first.kind != .pair { return }
		second := code.node(first.cdr)!
		if second.kind != .pair { return }
		fast = second.cdr
		slow = code.node(slow)!.cdr
		if code.canonical_syntax_id(slow)! == code.canonical_syntax_id(fast)! {
			return failure('cannot evaluate circular syntax')
		}
	}
}

// Worklist storage is temporary, using the std arena only while it grows.
// Published pairs, vectors and atom payloads use the outer owner. Code and
// Document memos persist there too; one-call SyntaxTree memos use work storage.
struct DatumGraphJobs {
mut:
	nodes   []reader.NodeId
	created []reader.NodeId
	storage arena.Arena
}

fn new_datum_graph_jobs() &DatumGraphJobs {
	mut storage := arena.new(chunk_size: 1024)
	mut published := false
	defer { if !published { storage.free() } }
	jobs := new_datum_graph_jobs_in(storage)
	published = true
	return jobs
}

fn new_datum_graph_jobs_in(storage arena.Arena) &DatumGraphJobs {
	storage.push()
	defer { storage.pop() }
	mut jobs := &DatumGraphJobs{ storage: storage }
	unsafe { jobs.nodes.flags.set(.noslices) }
	unsafe { jobs.created.flags.set(.noslices) }
	return jobs
}

fn graph_vector_store(vector &Vector, index int, item Value) {
	unsafe { (&Value(vector.items.data))[index] = item }
}

fn (mut jobs DatumGraphJobs) add(id reader.NodeId, compound bool) {
	if jobs.nodes.len == jobs.nodes.cap || jobs.created.len == jobs.created.cap {
		jobs.reserve()
	}
	if compound { jobs.nodes << id }
	jobs.created << id
}

fn (mut jobs DatumGraphJobs) reserve() {
	jobs.storage.push()
	defer { jobs.storage.pop() }
	jobs.nodes.ensure_cap(jobs.nodes.len + 1)
	jobs.created.ensure_cap(jobs.created.len + 1)
}

fn keep_scratch_datum(storage arena.Arena, mut cache map[reader.NodeId]Value, key reader.NodeId, value Value) {
	storage.push()
	defer { storage.pop() }
	cache[key] = value
}

fn new_scratch_datum_cache(storage arena.Arena) map[reader.NodeId]Value {
	storage.push()
	defer { storage.pop() }
	return map[reader.NodeId]Value{}
}

fn clear_syntax_datum_cache(mut cache map[reader.NodeId]Value) {
	// A keyed overwrite can grow the hash table before looking up the key.
	// Mutable iteration clears retained handles without any insertion path.
	for _, mut value in cache { value = Value{} }
	cache.clear()
}

fn (mut jobs DatumGraphJobs) release() {
	mut storage := jobs.storage
	storage.free()
}

// Compile-time source selection borrows the existing Code/Document directly.
// Adapter structs would be heap-boxed by V even for a cached literal lookup.
fn graph_source_canonical[T](source &T, id reader.NodeId) !reader.NodeId {
	$if T is Code {
		return source.canonical_syntax_id(id)
	} $else $if T is SyntaxTree {
		return id
	} $else $if T is SyntaxValueSource {
		return id
	} $else {
		return source.arena.canonical_id(id)
	}
}

fn graph_source_node[T](source &T, id reader.NodeId) !reader.Node {
	$if T is Code {
		return source.node(id)
	} $else $if T is SyntaxValueSource {
		mut view := unsafe { &SyntaxValueSource(source) }
		return view.node(id)
	} $else $if T is SyntaxTree {
		node := source.nodes[id]
		return reader.Node{
			kind:  node.kind
			car:   reader.NodeId(node.car)
			cdr:   reader.NodeId(node.cdr)
			count: if node.kind == .vector {
				int(node.cdr)
			} else {
				0
			}
		}
	} $else {
		return source.arena.node(id)
	}
}

fn graph_source_vector_at[T](source &T, id reader.NodeId, index int) !reader.NodeId {
	$if T is Code {
		return source.vector_at(id, index)
	} $else $if T is SyntaxValueSource {
		mut view := unsafe { &SyntaxValueSource(source) }
		return view.vector_at(id, index)
	} $else $if T is SyntaxTree {
		return reader.NodeId(source.elements[source.nodes[id].car + index])
	} $else {
		return source.arena.vector_at(id, index)
	}
}

fn graph_source_atom[T](source &T, id reader.NodeId) !Value {
	$if T is Code {
		node := source.node(id)!
		return match node.kind {
			.empty_list { nil_value() }
			.symbol { text_value(.symbol, source.datum_name(id)!) }
			.boolean, .number, .character, .string_literal, .bytevector, .keyword {
				source.atom_datum(id)!
			}
			else { return failure('expected a scalar datum') }
		}
	} $else $if T is SyntaxValueSource {
		mut view := unsafe { &SyntaxValueSource(source) }
		return view.atom(id)
	} $else $if T is SyntaxTree {
		node := source.nodes[id]
		return match node.kind {
			.empty_list { nil_value() }
			.symbol { text_value(.symbol, source.identifiers[node.car].raw_name) }
			.boolean, .number, .character, .string_literal, .bytevector, .keyword {
				source.values[node.car]
			}
			else { return failure('expected a scalar syntax datum') }
		}
	} $else {
		return read_port_datum(source, id)
	}
}

fn graph_datum_reference[T](source &T, id reader.NodeId, mut cache map[reader.NodeId]Value, mut jobs DatumGraphJobs, literal bool, temporary_cache bool) !Value {
	key := graph_source_canonical(source, id)!
	$if T is SyntaxValueSource {
		if graph_source_node(source, key)!.kind !in [.pair, .vector] {
			return graph_source_atom(source, key)
		}
	}
	$if T is SyntaxTree {
		frozen := source.nodes[key]
		if frozen.kind == .symbol {
			// Frozen nodes have nonnegative IDs. Negative keys intern stripped
			// symbol wrappers by identifier row, independently of occurrences.
			symbol_key := reader.NodeId(-1 - frozen.car)
			if value := cache[symbol_key] { return value }
			value := graph_source_atom(source, key)!
			if temporary_cache {
				keep_scratch_datum(jobs.storage, mut cache, symbol_key, value)
			} else {
				cache[symbol_key] = value
			}
			return value
		}
		if frozen.kind !in [.pair, .vector] {
			// Atoms already are immutable Values; copying the handle preserves
			// sharing without allocating a redundant memo entry.
			return graph_source_atom(source, key)
		}
	}
	if value := cache[key] { return value }
	$if T is Code {
		if value := source.shared_graph_literal(key) {
			jobs.add(key, false)
			cache[key] = value
			return value
		}
	}
	node := graph_source_node(source, key)!
	value := match node.kind {
		.pair { payload_value(.pair, &Pair{ car: nil_value(), cdr: nil_value() }) }
		.vector {
			payload_value(.vector, &Vector{ items: []Value{len: node.count, init: nil_value()} })
		}
		else { graph_source_atom(source, key)! }
	}
	read_only := $if T is SyntaxTree { literal || value.read_only } $else { literal }
	result := Value{ ...value, read_only: read_only, datum_graph: node.kind in [.pair, .vector] }
	// Record rollback before publishing a placeholder. Worklist growth itself
	// can fail, including after earlier nodes have entered the memo.
	$if T is SyntaxValueSource {
		if node.kind in [.pair, .vector] { jobs.add(key, true) }
	} $else $if T is SyntaxTree {
		if node.kind in [.pair, .vector] { jobs.add(key, true) }
	} $else {
		jobs.add(key, node.kind in [.pair, .vector])
	}
	$if T is SyntaxValueSource {
		keep_scratch_datum(jobs.storage, mut cache, key, result)
	} $else $if T is SyntaxTree {
		if temporary_cache {
			keep_scratch_datum(jobs.storage, mut cache, key, result)
		} else {
			// The direct caller reuses this map after the work arena is gone.
			// Keep its backing storage with the caller, just like its header.
			cache[key] = result
		}
	} $else {
		cache[key] = result
	}
	return result
}

fn materialize_datum_graph[T](source &T, id reader.NodeId, mut cache map[reader.NodeId]Value, literal bool) !Value {
	return materialize_datum_graph_in(source, id, mut cache, literal, unsafe { nil })
}

// A supplied worklist is owned by the caller. This keeps one-call syntax memo
// headers and their backing storage in the same temporary arena as the jobs.
fn materialize_datum_graph_in[T](source &T, id reader.NodeId, mut cache map[reader.NodeId]Value, literal bool, supplied &DatumGraphJobs) !Value {
	key := graph_source_canonical(source, id)!
	if value := cache[key] { return value }
	$if T is Code {
		if value := source.shared_graph_literal(key) {
			cache[key] = value
			return value
		}
	}
	node := graph_source_node(source, key)!
	if node.kind !in [.pair, .vector] {
		value := graph_source_atom(source, key)!
		$if T is SyntaxValueSource {
			return value
		} $else $if T is SyntaxTree {
			// One atomic root needs no memo or work arena at all.
			return value
		}
		result := Value{ ...value, read_only: literal }
		cache[key] = result
		$if T is Code {
			source.keep_shared_graph_literal(key, result)!
		}
		return result
	}
	mut jobs := if !isnil(supplied) {
		supplied
	} else {
		$if T is SyntaxValueSource {
			new_datum_graph_jobs_in(source.storage)
		} $else {
			new_datum_graph_jobs()
		}
	}
	mut complete := false
	defer {
		$if T is SyntaxValueSource {
			// This one-call memo is released below, including untracked atoms.
		} $else $if T is SyntaxTree {
			// This one-call memo is released or cleared below.
		} $else {
			if !complete {
				// Memo entries are appended in traversal order. Undo from the
				// dense tail so rollback needs no tombstone allocation or compaction.
				for index := jobs.created.len - 1; index >= 0; index-- {
					cache.delete(jobs.created[index])
				}
			}
		}
		$if T is SyntaxValueSource {
			// The facade never exposes this local memo again. The stdlib free
			// leaves a readable empty handle without allocating another header.
			unsafe { cache.free() }
		} $else $if T is SyntaxTree {
			if !isnil(supplied) {
				unsafe { cache.free() }
			} else {
				// Retain caller-owned backing storage for reuse, with no values
				// reachable and no replacement header allocation during cleanup.
				clear_syntax_datum_cache(mut cache)
			}
		}
		$if T is SyntaxValueSource {
			// The facade and worklists share its caller-owned temporary arena.
		} $else {
			if isnil(supplied) { jobs.release() }
		}
	}
	result := graph_datum_reference(source, id, mut cache, mut jobs, literal, !isnil(supplied))!
	for jobs.nodes.len > 0 {
		current := jobs.nodes.pop()
		node := graph_source_node(source, current)!
		value := cache[current]
		if node.kind == .pair {
			car := graph_datum_reference(source, node.car, mut cache, mut jobs, literal, !isnil(supplied))!
			cdr := graph_datum_reference(source, node.cdr, mut cache, mut jobs, literal, !isnil(supplied))!
			mut pair := value.pair_pointer()
			pair.car = car
			pair.cdr = cdr
		} else {
			mut vector := value.vector_pointer()
			for index in 0 .. node.count {
				child := graph_source_vector_at(source, current, index)!
				item := graph_datum_reference(source, child, mut cache, mut jobs, literal, !isnil(supplied))!
				graph_vector_store(vector, index, item)
			}
		}
	}
	// Publish only complete graphs. Failed inactive branches never expose their
	// placeholders to a later staged form or another occurrence of a label.
	$if T is Code {
		for index in 0 .. jobs.created.len {
			source.keep_shared_graph_literal(jobs.created[index], cache[jobs.created[index]])!
		}
	}
	complete = true
	return result
}
