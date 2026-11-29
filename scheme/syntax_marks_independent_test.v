module scheme

import arena
import reader

struct ReviewMarksOracleCase {
	indices []int
	mask    u32
}

fn review_marks_history(tokens []&SyntaxWrap, indices []int) &SyntaxWrap {
	mut result := unsafe { &SyntaxWrap(nil) }
	for index in indices {
		result = &SyntaxWrap{ parent: result, domain: tokens[index].domain, mark: tokens[index].mark }
	}
	return result
}

fn review_marks_identifier(name string, spelling string, wrap &SyntaxWrap, owner &Owner) Value {
	tree := &SyntaxTree{
		nodes:       [SyntaxTreeNode{ kind: .symbol, car: 0 }]
		identifiers: [SyntaxIdentifier{
			name:     name
			raw_name: spelling
			binding:  SyntaxBinding{ kind: .global, name: external_identifier_key(spelling), unbound: true }
			wrap:     wrap
		}]
	}
	return wrapped_syntax(&SyntaxObjectData{ tree: tree, owner: owner }, 0) or { panic(err.msg()) }
}

fn review_marks_tree_object(tree &SyntaxTree, root i32) Value {
	return wrapped_syntax(&SyntaxObjectData{ tree: tree }, int(root)) or { panic(err.msg()) }
}

fn test_independent_positive_mark_sets_follow_explicit_membership_oracle_without_allocation() {
	tokens := [fresh_syntax_mark(unsafe { nil }), fresh_syntax_mark(unsafe { nil }),
		fresh_syntax_mark(unsafe { nil }), fresh_syntax_mark(unsafe { nil }),
		fresh_syntax_mark(unsafe { nil })]
	// Masks are independent semantic oracles; no implementation helper computes them.
	cases := [
		ReviewMarksOracleCase{ indices: []int{}, mask: 0 },
		ReviewMarksOracleCase{ indices: [0], mask: 1 },
		ReviewMarksOracleCase{ indices: [0, 0], mask: 1 },
		ReviewMarksOracleCase{ indices: [0, 1, 2], mask: 7 },
		ReviewMarksOracleCase{ indices: [2, 1, 0], mask: 7 },
		ReviewMarksOracleCase{ indices: [0, 1, 3], mask: 11 },
		ReviewMarksOracleCase{ indices: [4], mask: 16 },
		ReviewMarksOracleCase{ indices: [0, 1, 2, 3, 4], mask: 31 },
		ReviewMarksOracleCase{ indices: [0, 1, 2, 0], mask: 7 },
		ReviewMarksOracleCase{ indices: [1, 2], mask: 6 },
	]
	mut histories := []&SyntaxWrap{}
	mut values := []Value{}
	for index, item in cases {
		history := review_marks_history(tokens, item.indices)
		histories << history
		values << review_marks_identifier('internal-${index}', 'x', history, unsafe { nil })
	}
	assert !eqv(values[1], values[2])
	mut storage := arena.new()
	storage.push()
	defer {
		storage.pop()
		storage.free()
	}
	before := storage.used()
	for _ in 0 .. 101 {
		for i, a in cases {
			for j, b in cases {
				expected := a.mask == b.mask
				assert same_syntax_marks(histories[i], histories[j]) == expected
				assert bound_syntax_identifier_equal(values[i], values[j]) or { panic(err.msg()) } == expected
				assert free_syntax_identifier_equal(values[i], values[j]) or { panic(err.msg()) }
			}
		}
	}
	assert storage.used() == before
}

fn test_independent_transcription_secondary_nil_parent_excludes_first_parent_marks() {
	prior := fresh_syntax_mark(unsafe { nil })
	mut state := SyntaxExpansion{ origin: reader.no_node }
	with_prior := state.transcription_wrap(prior)
	without_prior := state.transcription_wrap(unsafe { nil })
	// The mark token is shared, but its first history's parent is not a mark in this output.
	oracle := &SyntaxWrap{ domain: with_prior.domain, mark: with_prior.mark }
	assert same_syntax_marks(without_prior, oracle)
	assert !same_syntax_marks(with_prior, without_prior)
	assert !syntax_mark_present(without_prior, prior.domain, prior.mark)
	assert with_prior.mark == without_prior.mark && voidptr(with_prior.domain) == voidptr(without_prior.domain)
	mut storage := arena.new()
	storage.push()
	defer {
		storage.pop()
		storage.free()
	}
	before := storage.used()
	for _ in 0 .. 1001 {
		assert voidptr(state.transcription_wrap(unsafe { nil })) == voidptr(without_prior)
		assert voidptr(state.transcription_wrap(prior)) == voidptr(with_prior)
		assert same_syntax_marks(without_prior, oracle)
	}
	assert storage.used() == before
}

fn test_independent_mixed_capture_and_literal_transcription_preserves_only_capture_history() {
	mut code := &Code{ doc: reader.read_all('(m x)\n(list x fresh)') or { panic(err.msg()) }, syntax_seed: 71 }
	mut builder := Builder{ code: code, function: &Function{ code: code } }
	tree, roots := builder.freeze_syntax(code.doc.forms) or { panic(err.msg()) }
	pattern := tree.compile_pattern(roots[0], map[i32]SyntaxBinding{}) or { panic(err.msg()) }
	template := tree.compile_template(roots[1], pattern) or { panic(err.msg()) }
	mut previous := SyntaxExpansion{ origin: reader.no_node }
	key := builder.template_record_identifier(SyntaxIdentifier{
		name:     'fresh'
		raw_name: 'fresh'
		binding:  SyntaxBinding{ kind: .global, name: 'fresh', unbound: true }
	}, 0, mut previous) or { panic(err.msg()) }
	captured := code.syntax_symbol(key, 'fresh', reader.no_node) or { panic(err.msg()) }
	head := code.syntax_symbol('m', 'm', reader.no_node) or { panic(err.msg()) }
	input := code.syntax_list([head, captured], reader.no_node) or { panic(err.msg()) }
	mut captures := SyntaxCaptures{}
	assert builder.match_syntax_pattern(tree, pattern, map[i32]SyntaxBinding{}, input, mut captures) or { panic(err.msg()) }
	output := builder.expand_syntax_template(tree, pattern, template, captures, reader.no_node) or { panic(err.msg()) }
	parts := code.nodes(output) or { panic(err.msg()) }
	assert parts.len == 3 && parts[1] == captured
	introduced := builder.identifier_wrap(code.name(parts[2]) or { panic(err.msg()) })
	list_wrap := builder.identifier_wrap(code.name(parts[0]) or { panic(err.msg()) })
	assert !isnil(introduced) && introduced.mark == list_wrap.mark && voidptr(introduced.domain) == voidptr(list_wrap.domain)
	assert !same_syntax_marks(introduced, previous.wrap)
	out, ids := builder.freeze_syntax_input([parts[1], parts[2]]) or { panic(err.msg()) }
	a := review_marks_tree_object(out, ids[0])
	b := review_marks_tree_object(out, ids[1])
	assert !(bound_syntax_identifier_equal(a, b) or { panic(err.msg()) })
	assert free_syntax_identifier_equal(a, b) or { panic(err.msg()) }
}

fn test_independent_prior_histories_and_record_groups_remain_separate_dimensions() {
	prior := fresh_syntax_mark(unsafe { nil })
	other := fresh_syntax_mark(unsafe { nil })
	mut code := &Code{ doc: reader.read_all('') or { panic(err.msg()) }, syntax_seed: 72 }
	mut builder := Builder{ code: code, function: &Function{ code: code } }
	mut state := SyntaxExpansion{ origin: reader.no_node }
	parents := [prior, prior, other, unsafe { &SyntaxWrap(nil) }]
	mut nodes := []reader.NodeId{}
	mut names := []string{}
	for index, parent in parents {
		name := builder.template_record_identifier(SyntaxIdentifier{
			name:     'old-${index}'
			raw_name: 'x'
			binding:  SyntaxBinding{ kind: .global, name: 'x', unbound: true }
			wrap:     parent
		}, i32(index + 10), mut state) or { panic(err.msg()) }
		names << name
		nodes << code.syntax_symbol(name, 'x', reader.no_node) or { panic(err.msg()) }
	}
	assert record_introduction_family(names[0]) != record_introduction_family(names[1])
	tree, roots := builder.freeze_syntax_input(nodes) or { panic(err.msg()) }
	mut values := []Value{}
	for root in roots { values << review_marks_tree_object(tree, root) }
	assert bound_syntax_identifier_equal(values[0], values[1]) or { panic(err.msg()) }
	for i in [2, 3] {
		assert !(bound_syntax_identifier_equal(values[0], values[i]) or { panic(err.msg()) })
		assert free_syntax_identifier_equal(values[0], values[i]) or { panic(err.msg()) }
	}
	for root in roots {
		info := tree.identifiers[tree.nodes[root].car]
		assert info.wrap.mark == state.wrap.mark && voidptr(info.wrap.domain) == voidptr(state.wrap.domain)
	}
	assert voidptr(builder.identifier_wrap(names[0])) == voidptr(builder.identifier_wrap(names[1]))
}

fn test_independent_generated_cycle_two_hop_import_keeps_original_mark_chain_after_freeze() {
	mut parent := &Code{ doc: reader.read_all('') or { panic(err.msg()) }, syntax_seed: 73 }
	parent.enable_datum_graphs()
	mut builder := Builder{ code: parent, function: &Function{ code: parent } }
	mut first := SyntaxExpansion{ origin: reader.no_node }
	first_name := builder.template_record_identifier(SyntaxIdentifier{
		name:     'x'
		raw_name: 'x'
		binding:  SyntaxBinding{ kind: .global, name: 'x', unbound: true }
	}, 0, mut first) or { panic(err.msg()) }
	first_node := parent.syntax_symbol(first_name, 'x', reader.no_node) or { panic(err.msg()) }
	first_tree, first_roots := builder.freeze_syntax_input([first_node]) or { panic(err.msg()) }
	mut second := SyntaxExpansion{ origin: reader.no_node }
	info := first_tree.identifiers[first_tree.nodes[first_roots[0]].car]
	name := builder.template_record_identifier(info, 0, mut second) or { panic(err.msg()) }
	x := parent.syntax_symbol(name, 'x', reader.no_node) or { panic(err.msg()) }
	pair := parent.syntax_pair(x, reader.nil_node, reader.no_node) or { panic(err.msg()) }
	parent.generated.nodes[-int(pair) - 2] = SyntaxNode{ ...parent.generated.nodes[-int(pair) - 2], cdr: pair }
	original, original_roots := builder.freeze_syntax_input([pair]) or { panic(err.msg()) }
	mut middle := &Code{ doc: parent.doc, syntax_seed: 74 }
	middle.enable_datum_graphs()
	mut to_middle := SourceImporter{ parent: parent, code: middle }
	middle_pair := to_middle.import_form(pair) or { panic(err.msg()) }
	parent.freeze_syntax_locations()
	mut child := &Code{ doc: parent.doc, syntax_seed: 75 }
	child.enable_datum_graphs()
	mut to_child := SourceImporter{ parent: middle, code: child }
	child_pair := to_child.import_form(middle_pair) or { panic(err.msg()) }
	middle.freeze_syntax_locations()
	mut receiver := Builder{ code: child, function: &Function{ code: child } }
	copied, copied_roots := receiver.freeze_syntax_input([child_pair, child_pair]) or { panic(err.msg()) }
	child.freeze_syntax_locations()
	gc_collect()
	assert copied_roots[0] == copied_roots[1]
	assert copied.nodes[copied_roots[0]].cdr == copied_roots[0]
	left := syntax_car(review_marks_tree_object(original, original_roots[0])) or { panic(err.msg()) }
	right := syntax_car(review_marks_tree_object(copied, copied_roots[0])) or { panic(err.msg()) }
	assert bound_syntax_identifier_equal(left, right) or { panic(err.msg()) }
	assert free_syntax_identifier_equal(left, right) or { panic(err.msg()) }
	assert !eqv(left, right)
	assert same_syntax_marks(syntax_identifier_info(right) or { panic(err.msg()) }.wrap, second.wrap)
	assert syntax_mark_present(syntax_identifier_info(right) or { panic(err.msg()) }.wrap, first.wrap.domain, first.wrap.mark)
}

fn test_independent_record_derived_alias_paths_preserve_exact_type_wrap() {
	mut code := &Code{ doc: reader.read_all('') or { panic(err.msg()) }, syntax_seed: 76 }
	mut builder := Builder{ code: code, function: &Function{ code: code } }
	mut state := SyntaxExpansion{ origin: reader.no_node }
	type_key := builder.template_record_identifier(SyntaxIdentifier{
		name:     'p'
		raw_name: 'p'
		binding:  SyntaxBinding{ kind: .global, name: 'p', unbound: true }
	}, 0, mut state) or { panic(err.msg()) }
	type_node := code.syntax_symbol(type_key, 'p', reader.no_node) or { panic(err.msg()) }
	introduced := builder.derive_record_name(type_node, 'make-p') or { panic(err.msg()) }
	foreign := &Scope{ function: &Function{ code: code } }
	alias := code.identifier_alias(IdentifierAlias{
		binding:   SyntaxBinding{ kind: .global, name: 'p', unbound: true }
		use_site:  true
		use_scope: foreign
		use_name:  'p'
		wrap:      state.wrap
	}) or { panic(err.msg()) }
	alias_node := code.syntax_symbol(alias, 'p', reader.no_node) or { panic(err.msg()) }
	derived := builder.derive_record_name(alias_node, 'make-p') or { panic(err.msg()) }
	cached := code.identifier_alias(IdentifierAlias{
		binding:   SyntaxBinding{ kind: .global, name: 'make-p', unbound: true }
		use_site:  true
		use_scope: foreign
		use_name:  'make-p'
		wrap:      state.wrap
	}) or { panic(err.msg()) }
	code.generated.aliases.delete(cached)
	code.keep_syntax_use_context(code.syntax_seed, 1, code.generated.serial, 0, {
		'p':      alias
		'make-p': cached
	})
	reused := builder.derive_record_name(alias_node, 'make-p') or { panic(err.msg()) }
	assert reused == cached
	mut nodes := []reader.NodeId{}
	for key in [introduced, derived, reused] {
		assert voidptr(builder.identifier_wrap(key)) == voidptr(state.wrap)
		nodes << code.syntax_symbol(key, 'make-p', reader.no_node) or { panic(err.msg()) }
	}
	tree, roots := builder.freeze_syntax_input(nodes) or { panic(err.msg()) }
	for root in roots {
		assert bound_syntax_identifier_equal(review_marks_tree_object(tree, roots[0]), review_marks_tree_object(tree, root)) or { panic(err.msg()) }
	}
}

fn test_independent_real_legacy_macro_composition_has_three_distinct_fresh_identifier_classes() {
	mut vm := new()
	vm.eval('(define-syntax second (syntax-rules () ((_ x y) (list x y fresh))))
	 (define-syntax first (syntax-rules () ((_ x) (second x fresh))))') or { panic(err.msg()) }
	doc := reader.read_all('(first fresh)') or { panic(err.msg()) }
	code := vm.new_code(doc, vm.next_context(), unsafe { nil }, '')
	mut builder := Builder{ code: code, function: &Function{ code: code } }
	expanded := builder.expand_syntax_head(doc.forms[0]) or { panic(err.msg()) }
	parts := code.nodes(expanded) or { panic(err.msg()) }
	assert parts.len == 4
	tree, roots := builder.freeze_syntax_input(parts[1..]) or { panic(err.msg()) }
	mut values := []Value{}
	for root in roots { values << review_marks_tree_object(tree, root) }
	for i in 0 .. 3 {
		for j in 0 .. 3 {
			assert bound_syntax_identifier_equal(values[i], values[j]) or { panic(err.msg()) } == (i == j)
			assert free_syntax_identifier_equal(values[i], values[j]) or { panic(err.msg()) }
		}
	}
	assert isnil(syntax_identifier_info(values[0]) or { panic(err.msg()) }.wrap)
	assert !isnil(syntax_identifier_info(values[1]) or { panic(err.msg()) }.wrap)
	assert !isnil(syntax_identifier_info(values[2]) or { panic(err.msg()) }.wrap)
}
