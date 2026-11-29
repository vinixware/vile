module scheme

import arena
import reader

// Independent source53 detached/live boundary parity. Authored, not run here.
fn test_independent_overlay_zero_slot_boundary_does_not_reenable_old_syntax_entries() {
	code := &Code{ doc: reader.read_all('') or { panic(err.msg()) } }
	function := &Function{ code: code }
	mut boundary := &Scope{ function: function, syntax: &SyntaxBindings{} }
	mut builder := Builder{ code: code, function: function, scope: boundary }
	mark := &SyntaxWrap{ domain: &SyntaxLexicalDomain{}, mark: 1 }
	mut storage := arena.new(chunk_size: 1024)
	key := syntax_capture_family(mark, storage) + '/x'
	old := &SyntaxTransformer{}
	boundary.syntax.entries[key] = SyntaxBinding{ kind: .transformer, name: key, transformer: old }
	base := &SyntaxLookupContext{
		globals: {
			'x': SyntaxBinding{ kind: .global, name: 'x', global_slot: 7 }
		}
	}
	alias := IdentifierAlias{ context: base, capture_scope: boundary, capture_slots: 0 }
	boundary.declare('unrelated-new-slot')
	// Live lookup refuses the old transformer even after a new runtime slot exists.
	assert scope_capture_binding(boundary, key, boundary, 0) == none
	current := builder.capture_syntax_lookup_context() or { panic(err.msg()) }
	mut origins := SyntaxInputOrigins{ storage: storage }
	overlay := builder.overlay_identifier_context(base, alias, current, mut origins)
	assert overlay.overlay_boundary
	assert overlay.overlay_slots == 0
	actual := overlay.binding_with_marks('x', mark)
	assert actual.kind == .global && actual.global_slot == 7
	storage.free()
}

fn test_independent_overlay_zero_slot_boundary_accepts_new_enumeration_hidden_slot_zero() {
	domain := &SyntaxLexicalDomain{}
	mark := &SyntaxWrap{ domain: domain, mark: 1 }
	mut storage := arena.new(chunk_size: 1024)
	key := syntax_capture_family(mark, storage) + '/x'
	hidden := SyntaxBinding{ kind: .lexical, name: 'hidden', slot: 0, lexical_domain: domain, lexical_id: 1 }
	transformer := &SyntaxTransformer{ enumeration: &EnumerationSyntax{ binding: hidden } }
	frame := &SyntaxLexicalFrame{
		domain:      domain
		function_id: 1
		syntax:      {
			key: SyntaxBinding{ kind: .transformer, name: key, transformer: transformer }
		}
	}
	base := &SyntaxLookupContext{
		globals: {
			'x': SyntaxBinding{ kind: .global, name: 'x', global_slot: 7 }
		}
	}
	overlay := &SyntaxLookupContext{ origin: base, lexical: frame, overlay_boundary: true, overlay_slots: 0 }
	actual := overlay.binding_with_marks('x', mark)
	assert actual.kind == .transformer
	assert voidptr(actual.transformer) == voidptr(transformer)
	storage.free()
}

fn test_independent_overlay_publication_retains_no_temporary_scope_or_origins_storage() {
	mut published := arena.new(chunk_size: 1048576)
	published.push()
	mark := &SyntaxWrap{ domain: &SyntaxLexicalDomain{}, mark: 1 }
	mut scratch := arena.new(chunk_size: 4096)
	key := syntax_capture_family(mark, scratch) + '/x'
	base := &SyntaxLookupContext{
		globals: {
			'x': SyntaxBinding{ kind: .global, name: 'x', global_slot: 7 }
		}
	}
	scratch.push()
	code := &Code{ doc: reader.read_all('') or { panic(err.msg()) } }
	function := &Function{ code: code }
	mut boundary := &Scope{ function: function }
	mut child := &Scope{ parent: boundary, function: function }
	child.declare(key)
	mut builder := Builder{ code: code, function: function, scope: child }
	scratch.pop()
	current := builder.capture_syntax_lookup_context() or { panic(err.msg()) }
	mut origins := SyntaxInputOrigins{ storage: scratch }
	overlay := builder.overlay_identifier_context(base, IdentifierAlias{ context: base, capture_scope: boundary, capture_slots: 0 }, current, mut origins)
	assert published.owns(overlay)
	assert published.owns(overlay.lexical)
	assert published.owns(overlay.lexical.domain)
	scratch.free()
	gc_collect()
	actual := overlay.binding_with_marks('x', mark)
	assert actual.kind == .lexical && actual.slot == 0
	assert isnil(actual.function)
	assert voidptr(actual.lexical_domain) == voidptr(overlay.lexical.domain)
	published.pop()
	published.free()
}
