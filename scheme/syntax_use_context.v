module scheme

import strconv

// Keep only identifier spellings and private alias labels from normalization.
// These contexts contain no Code, Scope, VM, reader arena or expanded tree.
@[heap]
struct SyntaxUseContext {
	seed         u64
	first        u64
	last         u64
	namespace_id u64
mut:
	names map[string]string
}

@[heap]
struct SyntaxUseRanges {
mut:
	by_first map[u64]&SyntaxUseContext
	ordered  []&SyntaxUseContext
	dirty    bool
}

@[heap]
struct SyntaxUseContexts {
mut:
	seeds map[u64]&SyntaxUseRanges
}

struct SyntaxUseCoordinate {
	seed   u64
	serial u64
}

// Alias labels are already owned, small decimal coordinates. Borrow their two
// components and use the stdlib's checked, allocation-free integer parser.
fn syntax_use_coordinate(name string) ?SyntaxUseCoordinate {
	if name.len < 4 || name[0] != 0 { return none }
	dot := name.index_u8(`.`)
	if dot < 2 || dot == name.len - 1 { return none }
	seed, seed_error := strconv.common_parse_uint2(text_view(name, 1, dot), 10, 64)
	serial, serial_error := strconv.common_parse_uint2(text_view(name, dot + 1, name.len), 10, 64)
	if seed_error != 0 || serial_error != 0 { return none }
	return SyntaxUseCoordinate{seed, serial}
}

fn (mut code Code) syntax_namespace_identity() u64 {
	if isnil(code.namespace) { return 0 }
	mut space := unsafe { &Namespace(code.namespace) }
	if space.syntax_identity == 0 {
		if code.syntax_seed == 0 { panic('missing namespace syntax coordinate') }
		space.syntax_identity = code.syntax_seed
	}
	return space.syntax_identity
}

fn (mut code Code) keep_syntax_use_context(seed u64, first u64, last u64, namespace_id u64, names map[string]string) &SyntaxUseContext {
	mut arena := code.syntax_arena()
	if isnil(arena.use_contexts) { arena.use_contexts = &SyntaxUseContexts{} }
	mut contexts := arena.use_contexts
	mut ranges := contexts.seeds[seed] or {
		created := &SyntaxUseRanges{}
		contexts.seeds[seed] = created
		created
	}
	if mut existing := ranges.by_first[first] {
		// Authored map iteration copies string keys in this V compiler. The
		// common repeated registration only borrows the same identity map.
		if names.len == 0 || existing.names == names { return existing }
		for name, alias in names { existing.names[name] = alias }
		return existing
	}
	context := &SyntaxUseContext{ seed: seed, first: first, last: last, namespace_id: namespace_id, names: names }
	ranges.by_first[first] = context
	if ranges.ordered.len > 0 && ranges.ordered.last().first > first { ranges.dirty = true }
	ranges.ordered << context
	return context
}

fn (mut code Code) syntax_use_context(alias string) ?&SyntaxUseContext {
	if isnil(code.generated) || isnil(code.generated.use_contexts) { return none }
	coordinate := syntax_use_coordinate(alias) or { return none }
	mut ranges := code.generated.use_contexts.seeds[coordinate.seed] or { return none }
	if ranges.dirty {
		ranges.ordered.sort(a.first < b.first)
		ranges.dirty = false
	}
	mut low := 0
	mut high := ranges.ordered.len
	for low < high {
		middle := low + (high - low) / 2
		if ranges.ordered[middle].last < coordinate.serial {
			low = middle + 1
		} else {
			high = middle
		}
	}
	if low < ranges.ordered.len {
		context := ranges.ordered[low]
		if coordinate.serial >= context.first { return context }
	}
	return none
}

// Importers retain only entries for aliases reached by that imported subtree.
// Source context pointers are temporary keys here, never fields on Code.
@[heap]
struct SyntaxUseImportState {
mut:
	contexts map[voidptr]&SyntaxUseContext
}

fn (mut importer SourceImporter) import_use_context(name string, alias IdentifierAlias) {
	if !alias.use_site { return }
	context := importer.parent.syntax_use_context(name) or { return }
	if context.names[alias.use_name] or { '' } != name { return }
	if isnil(importer.use_contexts) { importer.use_contexts = &SyntaxUseImportState{} }
	mut state := importer.use_contexts
	mut target := state.contexts[voidptr(context)] or {
		// A staged driver has already detached its owned body. Its forms must
		// share helper identities with siblings which compile later. Declaration
		// importers instead filter entries to their reachable body subtrees.
		names := if importer.share_use_contexts { context.names } else { map[string]string{} }
		created := importer.code.keep_syntax_use_context(context.seed, context.first, context.last, context.namespace_id, names)
		state.contexts[voidptr(context)] = created
		created
	}
	if importer.share_use_contexts { return }
	target.names[alias.use_name] = name
}
