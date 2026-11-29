module scheme

import arena
import reader

fn marks_object(tree &SyntaxTree, root i32) Value {
	return wrapped_syntax(&SyntaxObjectData{ tree: tree }, int(root)) or { panic(err) }
}

fn test_one_transcription_shares_a_mark_across_foreign_record_scope_groups() {
	for use_current in [false, true] {
		mut code := &Code{ doc: reader.read_all('') or { panic(err) }, syntax_seed: 42 }
		f := &Function{ code: code }
		g := &Function{ code: code }
		first := &Scope{ function: f }
		second := &Scope{ function: g }
		mut builder := Builder{
			code:     code
			function: &Function{ code: code }
			scope:    if use_current {
				first
			} else {
				unsafe { &Scope(nil) }
			}
		}
		mut inputs := []reader.NodeId{}
		for scope in [first, second] {
			key := code.identifier_alias(IdentifierAlias{ binding: SyntaxBinding{ kind: .lexical, name: 'x', function: scope.function, slot: 0 }, use_site: true, use_scope: scope, use_name: 'x' }) or { panic(err) }
			inputs << code.syntax_symbol(key, 'x', reader.no_node) or { panic(err) }
		}
		tree, roots := builder.freeze_syntax(inputs) or { panic(err) }
		assert tree.record_context(tree.nodes[roots[0]].car) != tree.record_context(tree.nodes[roots[1]].car)
		assert bound_syntax_identifier_equal(marks_object(tree, roots[0]), marks_object(tree, roots[1])) or { panic(err) }
		assert !(free_syntax_identifier_equal(marks_object(tree, roots[0]), marks_object(tree, roots[1])) or { panic(err) })
		mut state := SyntaxExpansion{ origin: reader.no_node }
		mut output := []reader.NodeId{}
		mut keys := []string{}
		for root in roots {
			node := tree.nodes[root]
			key := builder.template_record_identifier(tree.identifiers[node.car], tree.record_context(node.car), mut state) or { panic(err) }
			keys << key
			output << code.syntax_symbol(key, 'x', reader.no_node) or { panic(err) }
		}
		assert record_introduction_family(keys[0]) != record_introduction_family(keys[1])
		out, ids := builder.freeze_syntax(output) or { panic(err) }
		assert bound_syntax_identifier_equal(marks_object(out, ids[0]), marks_object(out, ids[1])) or { panic(err) }
		assert !(free_syntax_identifier_equal(marks_object(out, ids[0]), marks_object(out, ids[1])) or { panic(err) })
		assert !isnil(state.wrap) && isnil(state.other_wraps)
	}
}

fn test_equal_private_family_coordinates_in_different_documents_do_not_alias_marks() {
	mut values := []Value{}
	mut keys := []string{}
	for _ in 0 .. 2 {
		mut code := &Code{ doc: reader.read_all('') or { panic(err) }, syntax_seed: 42 }
		mut builder := Builder{ code: code, function: &Function{ code: code } }
		mut state := SyntaxExpansion{ origin: reader.no_node }
		key := builder.template_record_identifier(SyntaxIdentifier{ name: 'x', raw_name: 'x', binding: SyntaxBinding{ kind: .global, name: 'x', unbound: true } }, 0, mut state) or { panic(err) }
		keys << key
		node := code.syntax_symbol(key, 'x', reader.no_node) or { panic(err) }
		tree, roots := builder.freeze_syntax([node]) or { panic(err) }
		values << marks_object(tree, roots[0])
	}
	assert keys[0] == keys[1]
	assert !(bound_syntax_identifier_equal(values[0], values[1]) or { panic(err) })
}

fn test_transcription_preserves_prior_mark_distinctions_and_reuses_equal_histories() {
	prior := fresh_syntax_mark(unsafe { nil })
	other := fresh_syntax_mark(unsafe { nil })
	mut state := SyntaxExpansion{ origin: reader.no_node }
	a := state.transcription_wrap(prior)
	b := state.transcription_wrap(other)
	c := state.transcription_wrap(prior)
	assert voidptr(a) == voidptr(c)
	assert a.mark == b.mark && voidptr(a.domain) == voidptr(b.domain)
	assert !same_syntax_marks(a, b)
	assert same_syntax_marks(a, c)
	assert same_syntax_marks(a, &SyntaxWrap{ domain: prior.domain, mark: prior.mark, parent: &SyntaxWrap{ domain: a.domain, mark: a.mark } })
}

fn test_mark_comparison_uses_metadata_not_external_nul_or_slash_spellings() {
	mut code := &Code{ doc: reader.read_all('') or { panic(err) } }
	mut builder := Builder{ code: code, function: &Function{ code: code } }
	for spelling in ['', '\x00ordinary/name', '\x0042.1/x', 'a/b/c'] {
		key := external_identifier_key(spelling)
		assert isnil(builder.identifier_wrap(key))
		assert same_syntax_marks(builder.identifier_wrap(key), unsafe { nil })
	}
}

fn test_transcription_mark_cache_and_comparisons_allocate_nothing_after_first_use() {
	mut storage := arena.new()
	storage.push()
	defer {
		storage.pop()
		storage.free()
	}
	mut state := SyntaxExpansion{ origin: reader.no_node }
	prior := fresh_syntax_mark(unsafe { nil })
	a := state.transcription_wrap(unsafe { nil })
	b := state.transcription_wrap(prior)
	before := storage.used()
	for _ in 0 .. 1001 {
		assert voidptr(state.transcription_wrap(unsafe { nil })) == voidptr(a)
		assert voidptr(state.transcription_wrap(prior)) == voidptr(b)
		assert same_syntax_marks(a, a)
		assert !same_syntax_marks(a, b)
	}
	assert storage.used() == before
}

fn test_imported_generated_subtrees_retain_mark_identity_after_parent_freeze_and_gc() {
	mut parent := &Code{ doc: reader.read_all('') or { panic(err) }, syntax_seed: 42 }
	mut builder := Builder{ code: parent, function: &Function{ code: parent } }
	mut state := SyntaxExpansion{ origin: reader.no_node }
	key := builder.template_record_identifier(SyntaxIdentifier{ name: 'x', raw_name: 'x', binding: SyntaxBinding{ kind: .global, name: 'x', unbound: true } }, 0, mut state) or { panic(err) }
	original := parent.syntax_symbol(key, 'x', reader.no_node) or { panic(err) }
	before, before_ids := builder.freeze_syntax([original]) or { panic(err) }
	mut child := &Code{ doc: parent.doc, syntax_seed: 43 }
	mut importer := SourceImporter{ parent: parent, code: child }
	imported := importer.import_form(original) or { panic(err) }
	parent.freeze_syntax_locations()
	mut receiver := Builder{ code: child, function: &Function{ code: child } }
	after, after_ids := receiver.freeze_syntax([imported]) or { panic(err) }
	child.freeze_syntax_locations()
	gc_collect()
	assert bound_syntax_identifier_equal(marks_object(before, before_ids[0]), marks_object(after, after_ids[0])) or { panic(err) }
	assert voidptr(before.identifiers[0].wrap) == voidptr(after.identifiers[0].wrap)
}

fn test_forwarded_pattern_captures_keep_their_previous_marks_without_a_new_transcription() {
	mut code := &Code{ doc: reader.read_all('(m x)\nx') or { panic(err) }, syntax_seed: 42 }
	mut builder := Builder{ code: code, function: &Function{ code: code } }
	tree, roots := builder.freeze_syntax(code.doc.forms) or { panic(err) }
	pattern := tree.compile_pattern(roots[0], map[i32]SyntaxBinding{}) or { panic(err) }
	template := tree.compile_template(roots[1], pattern) or { panic(err) }
	mut previous := SyntaxExpansion{ origin: reader.no_node }
	key := builder.template_record_identifier(SyntaxIdentifier{ name: 'input', raw_name: 'input', binding: SyntaxBinding{ kind: .global, name: 'input', unbound: true } }, 0, mut previous) or { panic(err) }
	captured := code.syntax_symbol(key, 'input', reader.no_node) or { panic(err) }
	head := code.syntax_symbol('m', 'm', reader.no_node) or { panic(err) }
	input := code.syntax_list([head, captured], reader.no_node) or { panic(err) }
	mut captures := SyntaxCaptures{}
	assert builder.match_syntax_pattern(tree, pattern, map[i32]SyntaxBinding{}, input, mut captures) or { panic(err) }
	result := builder.expand_syntax_template(tree, pattern, template, captures, reader.no_node) or { panic(err) }
	assert result == captured
	assert voidptr(builder.identifier_wrap(code.name(result) or { panic(err) })) == voidptr(previous.wrap)
}
