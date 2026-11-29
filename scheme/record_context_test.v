module scheme

import arena
import reader

fn record_context_snapshot() (&SyntaxTree, []i32) {
	mut code := &Code{ doc: reader.read_all('') or { panic(err.msg()) }, syntax_seed: 42 }
	mut b := Builder{ code: code, function: &Function{ code: code } }
	first := &Scope{ function: b.function }
	second := &Scope{ function: b.function }
	mut roots := []reader.NodeId{}
	for scope in [first, first, second] {
		name := code.identifier_alias(IdentifierAlias{ binding: SyntaxBinding{ kind: .global, name: 'x', unbound: true }, use_site: true, use_scope: scope, use_name: 'x' }) or { panic(err.msg()) }
		roots << code.syntax_symbol(name, 'x', reader.no_node) or { panic(err.msg()) }
	}
	mut one := SyntaxExpansion{ origin: reader.no_node }
	mut two := SyntaxExpansion{ origin: reader.no_node }
	for raw in ['x', 'y'] {
		name := b.template_record_identifier(SyntaxIdentifier{ name: raw, raw_name: raw, binding: SyntaxBinding{ kind: .global, name: raw, unbound: true } }, 0, mut one) or { panic(err.msg()) }
		roots << code.syntax_symbol(name, raw, reader.no_node) or { panic(err.msg()) }
	}
	name := b.template_record_identifier(SyntaxIdentifier{ name: 'x', raw_name: 'x', binding: SyntaxBinding{ kind: .global, name: 'x', unbound: true } }, 0, mut two) or { panic(err.msg()) }
	roots << code.syntax_symbol(name, 'x', reader.no_node) or { panic(err.msg()) }
	roots << code.syntax_symbol('ordinary', 'ordinary', reader.no_node) or { panic(err.msg()) }
	return b.freeze_syntax(roots) or { panic(err.msg()) }
}

fn test_record_context_freezing_preserves_foreign_scope_and_introduction_equivalence_without_scopes() {
	tree, roots := record_context_snapshot()
	gc_collect()
	mut groups := []i32{len: roots.len}
	for index, root in roots { groups[index] = tree.record_context(tree.nodes[root].car) }
	assert groups[0] != 0 && groups[0] == groups[1]
	assert groups[2] != 0 && groups[0] != groups[2]
	assert groups[3] != 0 && groups[3] == groups[4]
	assert groups[5] != 0 && groups[3] != groups[5]
	assert groups[0] != groups[3] && groups[2] != groups[3]
	assert groups[6] == 0
	for info in tree.identifiers {
		assert isnil(info.binding.function)
	}
}

fn test_record_context_sidecar_stays_nil_for_ordinary_first_level_freezing() {
	mut code := &Code{ doc: reader.read_all('(let ((temporary input)) (if temporary (list temporary) #f))') or { panic(err.msg()) } }
	mut b := Builder{ code: code, function: &Function{ code: code } }
	tree, roots := b.freeze_syntax(code.doc.forms) or { panic(err.msg()) }
	assert isnil(tree.record_contexts)
	assert roots.len == 1
	for index in 0 .. tree.identifiers.len {
		assert tree.record_context(i32(index)) == 0
	}
}

fn test_record_context_family_prefix_is_an_allocation_free_view_of_its_existing_key() {
	name := '\x0042.17/raw/name'
	mut storage := arena.new()
	storage.push()
	before := storage.used()
	for _ in 0 .. 1001 {
		family := record_introduction_family(name)
		assert family == '\x0042.17'
		assert voidptr(family.str) == voidptr(name.str)
		assert record_introduction_family('ordinary/identifier') == ''
	}
	assert storage.used() == before
	storage.pop()
	storage.free()
}

fn test_record_context_nested_exported_macro_outlives_its_expansion_after_gc() {
	mut vm := new()
	vm.eval('(define-syntax publish (syntax-rules () ((_ output)
  (begin (define-record-type hidden(fields x))
   (define-syntax output (syntax-rules () ((_ value)(hidden-x(make-hidden value)))))))))
  (publish reader-one) (publish reader-two)') or { panic(err.msg()) }
	for _ in 0 .. 4 {
		gc_collect()
		result := vm.eval('(list(reader-one 20)(reader-two 22))') or { panic(err.msg()) }
		assert write(result) or { panic(err.msg()) } == '(20 22)'
	}
	assert vm.active.len == 0
}
