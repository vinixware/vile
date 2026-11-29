module scheme

import reader

// A compiled enumeration macro retains immutable validation metadata and a
// binding location, never a VM, compiler Scope, or generated syntax arena.
@[heap]
struct EnumerationSyntax {
	universe    Value
	binding     SyntaxBinding
	constructor bool
}

struct EnumerationDeclaration {
	type_name        string
	constructor_name string
	hidden           string
	universe         Value
}

fn (mut b Builder) enumeration_declaration(nodes []reader.NodeId) !EnumerationDeclaration {
	check_arity('define-enumeration', nodes.len - 1, 3, 3)!
	type_name := b.code.variable(nodes[1])!
	constructor_name := b.code.variable(nodes[3])!
	if b.code.binding_key(type_name) == b.code.binding_key(constructor_name) {
		return failure('duplicate enumeration syntax binding')
	}
	universe := new_enumeration(enumeration_universe(b.code.datum(nodes[2])!)!)
	mut arena := b.code.syntax_arena()
	arena.serial++
	return EnumerationDeclaration{ type_name: type_name, constructor_name: constructor_name, hidden: '\x00enum${b.code.syntax_seed}.${arena.serial}', universe: universe }
}

fn (mut b Builder) enumeration_local_syntax(name string, transformer &SyntaxTransformer) ! {
	mut target := name
	if alias := b.code.generated.aliases[name] {
		if alias.use_site && voidptr(alias.use_scope) == voidptr(b.scope) {
			target = alias.use_name
		}
	}
	key := b.code.binding_key(name)
	if target in b.scope.names || name in b.scope.names || key in b.scope.names {
		return failure('duplicate internal enumeration binding')
	}
	if isnil(b.scope.syntax) { b.scope.syntax = &SyntaxBindings{} }
	if target in b.scope.syntax.entries || name in b.scope.syntax.entries || key in b.scope.syntax.entries {
		return failure('duplicate internal enumeration binding')
	}
	binding := SyntaxBinding{ kind: .transformer, name: target, transformer: transformer }
	b.scope.syntax.entries[target] = binding
	b.scope.syntax.entries[name] = binding
	b.scope.syntax.entries[key] = binding
}

fn (mut b Builder) install_enumeration(nodes []reader.NodeId, origin reader.NodeId) !EnumerationDeclaration {
	mut arena := b.code.syntax_arena()
	if declaration := arena.enumerations[origin] { return declaration }
	declaration := b.enumeration_declaration(nodes)!
	b.code.has_syntax = true
	if isnil(b.scope) {
		b.global_definition_name(declaration.hidden)
	} else {
		b.declare_definition(declaration.hidden)
	}
	hidden := freeze_syntax_binding(b.resolve_binding(declaration.hidden))!
	for i, name in [declaration.type_name, declaration.constructor_name] {
		transformer := &SyntaxTransformer{ enumeration: &EnumerationSyntax{ universe: declaration.universe, binding: hidden, constructor: i == 1 } }
		if isnil(b.scope) {
			target := b.global_definition_name(name)
			binding := SyntaxBinding{ kind: .transformer, name: target, transformer: transformer, top_level: true, namespace: b.code.namespace }
			b.code.generated.set_global_binding(name, binding)
			b.code.generated.set_global_binding(target, binding)
		} else {
			b.enumeration_local_syntax(name, transformer)!
		}
	}
	arena.enumerations[origin] = declaration
	return declaration
}

fn (mut b Builder) enumeration_definition(nodes []reader.NodeId, origin reader.NodeId) ! {
	declaration := b.install_enumeration(nodes, origin)!
	index := b.function.constants.len
	b.function.constants << declaration.universe
	b.emit(.enumeration_define, index, 0, origin)
	b.store(declaration.hidden, true, origin)!
	b.emit(.drop, 0, 0, origin)
	if isnil(b.scope) {
		for name in [declaration.type_name, declaration.constructor_name] {
			binding := b.resolve_binding(name)
			export_index := b.code.syntax_exports.len
			b.code.syntax_exports << SyntaxInstallation{binding.name, binding.transformer}
			b.emit(.define_syntax, export_index, 0, origin)
		}
	}
	b.constant(unspecified(), origin)
}

fn (mut b Builder) enumeration_expression(binding SyntaxBinding, nodes []reader.NodeId, origin reader.NodeId) ! {
	syntax := binding.transformer.enumeration
	if b.code.expansion_limit > 0 && b.code.expansions >= b.code.expansion_limit {
		return failure('macro expansion limit exceeded')
	}
	b.code.expansions++
	if !syntax.constructor { check_arity(binding.name, nodes.len - 1, 1, 1)! }
	template := syntax.universe.enumeration_pointer()
	mut low := u64(0)
	mut high := []u64{len: template.high.len}
	for node in nodes[1..] {
		if b.code.node(node)!.kind != .symbol {
			return failure('enumeration syntax requires symbol names')
		}
		name := b.code.datum_name(node)!
		index := template.enumeration.universe.indices[name] or { return failure('symbol ${name} is outside the enumeration universe') }
		if !syntax.constructor {
			b.constant(template.enumeration.universe.symbols[index], origin)
			return
		}
		bit := u64(1) << (index % 64)
		if index < 64 { low |= bit } else { high[index / 64 - 1] |= bit }
	}
	alias := b.code.identifier_alias(IdentifierAlias{ binding: syntax.binding })!
	b.load(alias, origin)!
	index := b.function.constants.len
	b.function.constants << payload_value(.enumeration, &EnumerationSet{ enumeration: template.enumeration, low: low, high: high })
	b.emit(.enumeration_select, index, 0, origin)
}

fn enumeration_select(universe Value, selection Value) !Value {
	set := checked_enumeration(universe)!
	mask := selection.enumeration_pointer()
	if enumeration_is_full(set.enumeration.universe, mask.low, mask.high) {
		return set.enumeration.full
	}
	// The compiler-owned word vector is immutable and can be shared across
	// executions; only the result header adopts this execution's distinct type.
	return payload_value(.enumeration, &EnumerationSet{ enumeration: set.enumeration, low: mask.low, high: mask.high })
}
