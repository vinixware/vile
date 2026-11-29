module scheme

import reader

@[heap]
struct SyntaxBindings {
mut:
	entries map[string]SyntaxBinding
	records &RecordSyntaxBindings = unsafe { nil }
}

struct SyntaxInstallation {
	name        string
	transformer &SyntaxTransformer
}

struct SyntaxRule {
	pattern  SyntaxPattern
	template SyntaxTemplate
}

@[heap]
struct SyntaxTransformer {
	enumeration &EnumerationSyntax = unsafe { nil }
mut:
	procedure Value
	tree      &SyntaxTree = unsafe { nil }
	literals  map[i32]SyntaxBinding
	rules     []SyntaxRule
}

fn (mut vm VM) bind_syntax(name string, transformer &SyntaxTransformer) {
	if slot := (*vm.bindings)[name] { vm.ensure_goops_slot(slot) }
	if isnil(vm.syntax) { vm.syntax = &SyntaxBindings{} }
	binding := SyntaxBinding{ kind: .transformer, name: name, transformer: transformer, top_level: true }
	vm.syntax.entries[name] = binding
	vm.binding_epoch++
	vm.note_syntax_location(unsafe { nil }, name, binding)
}

fn (mut b Builder) transformer_spec(spec reader.NodeId, mut transformer SyntaxTransformer) ! {
	if b.code.node(spec)!.kind != .pair {
		return b.procedural_transformer_spec(spec, mut transformer)
	}
	parts := b.code.nodes(spec)!
	if parts.len == 0 || b.code.node(parts[0])!.kind != .symbol || b.keyword_name(parts[0])! != 'syntax-rules' {
		return b.procedural_transformer_spec(spec, mut transformer)
	}
	if parts.len < 2 { return failure('syntax-rules needs a literal list') }
	custom := b.code.node(parts[1])!.kind == .symbol
	literal_index := if custom { 2 } else { 1 }
	if parts.len <= literal_index {
		return failure('syntax-rules needs a literal list after its ellipsis identifier')
	}
	literal_ids := b.code.nodes(parts[literal_index])!
	mut roots := []reader.NodeId{cap: literal_ids.len + int(custom) + 2 * (parts.len - literal_index - 1)}
	for literal in literal_ids {
		b.code.name(literal)!
		roots << literal
	}
	if custom { roots << parts[1] }
	for rule in parts[literal_index + 1..] {
		items := b.code.nodes(rule)!
		if items.len != 2 { return failure('syntax-rules rule needs a pattern and template') }
		roots << items[0]
		roots << items[1]
	}
	mut tree, frozen := b.freeze_syntax(roots)!
	tree.context = b.capture_syntax_lookup_context()!
	if custom { tree.ellipsis_identifier = tree.nodes[frozen[literal_ids.len]].car }
	mut literals := map[i32]SyntaxBinding{}
	mut marker_literal := false
	for id in frozen[..literal_ids.len] {
		index := tree.nodes[id].car
		literals[index] = tree.identifiers[index].binding
		marker_literal = marker_literal || tree.ellipsis(id)
	}
	tree.ellipsis_literal = marker_literal
	mut rules := []SyntaxRule{cap: parts.len - literal_index - 1}
	for i := literal_ids.len + int(custom); i < frozen.len; i += 2 {
		pattern := tree.compile_pattern(frozen[i], literals)!
		template := tree.compile_template(frozen[i + 1], pattern)!
		rules << SyntaxRule{pattern, template}
	}
	transformer.tree = tree
	transformer.literals = literals
	transformer.rules = rules
}

fn (mut b Builder) expand_syntax_head(source reader.NodeId) !reader.NodeId {
	if !b.code.has_syntax { return source }
	mut id := source
	for {
		node := b.code.node(id)!
		head := if node.kind == .symbol {
			id
		} else if node.kind == .pair {
			node.car
		} else {
			return id
		}
		if b.code.node(head)!.kind != .symbol { return id }
		binding := b.resolve_binding(b.code.name(head)!)
		if binding.kind != .transformer { return id }
		if !isnil(binding.transformer.enumeration) { return id }
		b.note_body_keyword(b.code.name(head)!, binding)
		if b.code.expansion_limit > 0 && b.code.expansions >= b.code.expansion_limit {
			return failure('macro expansion limit exceeded')
		}
		b.code.expansions++
		transformer := binding.transformer
		if transformer.procedure.is_callable() {
			id = b.expand_procedural_transformer(transformer, id)!
			continue
		}
		if node.kind == .symbol { return failure('syntax-rules macro requires a list use') }
		if isnil(transformer.tree) {
			return failure('macro used before its transformer is initialized')
		}
		input := b.rename_syntax(id)!
		id = b.expand_syntax_rules(transformer, input, id, binding.name)!
	}
	return id
}

fn (mut b Builder) expand_syntax_rules(transformer &SyntaxTransformer, input reader.NodeId, origin reader.NodeId, name string) !reader.NodeId {
	if transformer.rules.len == 0 { return failure('no matching syntax-rules pattern for ${name}') }
	mut captures := &SyntaxCaptures{}
	defer {
		unsafe {
			captures.items.free()
			captures.paths.free()
			free(captures)
		}
	}
	for i in 0 .. transformer.rules.len {
		// Rules stay immutable after construction; avoid a private rule copy.
		rule := &transformer.rules[i]
		if b.match_syntax_pattern(transformer.tree, rule.pattern, transformer.literals, input, mut captures)! {
			return b.expand_syntax_template(transformer.tree, rule.pattern, rule.template, captures, origin)
		}
		// Keep backing storage, but never coordinates from a failed rule.
		captures.items.clear()
		captures.paths.clear()
		captures.next_path = 0
	}
	return failure('no matching syntax-rules pattern for ${name}')
}

fn (mut b Builder) syntax_definition(nodes []reader.NodeId, origin reader.NodeId) ! {
	check_arity('define-syntax', nodes.len - 1, 2, 2)!
	if !isnil(b.scope) { return failure('define-syntax is only valid at top level') }
	name := b.code.variable(nodes[1])!
	b.code.has_syntax = true
	b.code.syntax_arena()
	target := b.global_definition_name(name)
	mut transformer := &SyntaxTransformer{}
	binding := SyntaxBinding{ kind: .transformer, name: target, transformer: transformer, top_level: true, namespace: b.code.namespace }
	b.code.generated.set_global_binding(name, binding)
	b.code.generated.set_global_binding(target, binding)
	b.transformer_spec(nodes[2], mut transformer)!
	index := b.code.syntax_exports.len
	b.code.syntax_exports << SyntaxInstallation{target, transformer}
	b.emit(.define_syntax, index, 0, origin)
}

fn (mut b Builder) local_syntax(name string, nodes []reader.NodeId, tail bool) ! {
	check_arity(name, nodes.len - 1, 2, -1)!
	b.code.has_syntax = true
	bindings := b.code.nodes(nodes[1])!
	mut scope := new_compile_scope(Scope{ parent: b.scope, function: b.function, syntax: &SyntaxBindings{} })
	mut specs := []reader.NodeId{cap: bindings.len}
	mut transformers := []&SyntaxTransformer{cap: bindings.len}
	for binding in bindings {
		parts := b.code.nodes(binding)!
		if parts.len != 2 { return failure('each ${name} binding needs a keyword and transformer') }
		key := b.code.name(parts[0])!
		if b.code.binding_key(key) in scope.syntax.entries {
			return failure('duplicate ${name} keyword')
		}
		transformer := &SyntaxTransformer{}
		binding_value := SyntaxBinding{ kind: .transformer, name: key, transformer: transformer }
		scope.syntax.entries[key] = binding_value
		capture_key := b.code.binding_key(key)
		if capture_key != key { scope.syntax.entries[capture_key] = binding_value }
		specs << parts[1]
		transformers << transformer
	}
	previous := b.scope
	if name == 'letrec-syntax' { b.scope = scope }
	defer { b.scope = previous }
	for i, spec in specs { b.transformer_spec(spec, mut transformers[i])! }
	b.scope = scope
	b.body_sequence(nodes[2..], tail)
}
