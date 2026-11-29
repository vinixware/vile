module scheme

import reader
import arena

// Items are already on the stack in source order. Repeated cons operations
// build the list in place without an intermediate array or a shadowable `list`
// binding. These allocations happen only when the class definition executes.
fn (mut b Builder) goops_stack_list(count int, origin reader.NodeId) {
	b.constant(nil_value(), origin)
	for _ in 0 .. count { b.emit(.qq_cons, 0, 0, origin) }
}

fn (mut b Builder) goops_slot_syntax(id reader.NodeId, definition bool) ! {
	if b.code.node(id)!.kind == .symbol {
		b.constant(b.code.datum(id)!, id)
		b.goops_stack_list(1, id)
		return
	}
	parts := b.code.nodes(id)!
	if parts.len == 0 || b.code.node(parts[0])!.kind != .symbol {
		return failure('class slot name must be a symbol')
	}
	if (parts.len - 1) % 2 != 0 { return failure('class slot options need keyword/value pairs') }
	mut items := parts.len
	b.constant(b.code.datum(parts[0])!, id)
	for index := 1; index < parts.len; index += 2 {
		option := b.code.datum(parts[index])!
		if option.tag != .keyword { return failure('class slot option must be a keyword') }
		b.constant(option, parts[index])
		if option.text() == 'init-form' {
			b.constant(b.code.datum(parts[index + 1])!, parts[index + 1])
			items += 2
			b.constant(keyword('init-thunk')!, parts[index])
			b.make_closure(b.expression_child(parts[index + 1]), parts[index + 1])
		} else if definition && option.text() in ['init-keyword', 'allocation'] {
			value := b.code.datum(parts[index + 1])!
			if value.tag != .keyword { return failure('slot ${option.text()} must be a keyword') }
			b.constant(value, parts[index + 1])
		} else if definition && option.text() in ['getter', 'setter', 'accessor'] {
			name := b.code.variable(parts[index + 1])!
			b.declare_global_keyword(name)
			depth, slot := b.goops_definition_slot(name)!
			b.constant(b.code.datum(parts[index + 1])!, parts[index + 1])
			b.emit(if option.text() == 'accessor' {
				.goops_define_accessor
			} else {
				.goops_define_generic
			},
				depth, -slot - 1, parts[index + 1])
		} else {
			b.expression(parts[index + 1], false)
		}
	}
	b.goops_stack_list(items, id)
}

fn (mut b Builder) goops_class_expression(supers_id reader.NodeId, items []reader.NodeId, name reader.NodeId, origin reader.NodeId) ! {
	supers := b.code.nodes(supers_id)!
	mut options := items.len
	for index, item in items {
		if b.code.node(item)!.kind == .keyword {
			options = index
			break
		}
	}
	if (items.len - options) % 2 != 0 { return failure('class options need keyword/value pairs') }
	// Definition syntax publishes all accessor bindings before class operands.
	// A slot initializer can refer to an accessor declared by a later slot.
	if name != reader.no_node {
		for slot_id in items[..options] {
			if b.code.node(slot_id)!.kind == .symbol { continue }
			parts := b.code.nodes(slot_id)!
			for index := 1; index + 1 < parts.len; index += 2 {
				option := b.code.datum(parts[index])!
				if option.tag != .keyword || option.text() !in ['getter', 'setter', 'accessor'] {
					continue
				}
				accessor := b.code.variable(parts[index + 1])!
				b.declare_global_keyword(accessor)
				depth, slot := b.goops_definition_slot(accessor)!
				b.constant(b.code.datum(parts[index + 1])!, parts[index + 1])
				b.emit(if option.text() == 'accessor' {
					.goops_define_accessor
				} else {
					.goops_define_generic
				}, depth, -slot - 1, parts[index + 1])
				b.emit(.drop, 0, 0, parts[index + 1])
			}
		}
	}
	for super in supers { b.expression(super, false) }
	b.goops_stack_list(supers.len, supers_id)
	for slot in items[..options] { b.goops_slot_syntax(slot, name != reader.no_node)! }
	b.goops_stack_list(options, origin)
	for index := options; index < items.len; index += 2 {
		option := b.code.datum(items[index])!
		if option.tag != .keyword { return failure('class option must be a keyword') }
		b.constant(option, items[index])
		b.expression(items[index + 1], false)
	}
	if name != reader.no_node {
		b.constant(keyword('name')!, origin)
		b.constant(b.code.datum(name)!, name)
	}
	count := 2 + items.len - options + if name == reader.no_node { 0 } else { 2 }
	b.emit(.goops_make_class, count, 0, origin)
}

fn (mut b Builder) goops_class_definition(nodes []reader.NodeId, origin reader.NodeId) ! {
	check_arity('define-class', nodes.len - 1, 2, -1)!
	name := b.code.variable(nodes[1])!
	b.declare_global_keyword(name)
	b.goops_class_expression(nodes[2], nodes[3..], nodes[1], origin)!
	depth, slot := b.goops_definition_slot(name)!
	b.emit(.goops_class_redefinition, depth, slot, origin)
	b.store(name, true, origin)!
}

fn (mut b Builder) goops_accessor_definition(nodes []reader.NodeId, origin reader.NodeId) ! {
	check_arity('define-accessor', nodes.len - 1, 1, 1)!
	name := b.code.variable(nodes[1])!
	b.declare_global_keyword(name)
	depth, slot := b.goops_definition_slot(name)!
	b.constant(b.code.datum(nodes[1])!, nodes[1])
	b.emit(.goops_define_accessor, depth, slot, origin)
}

fn (mut b Builder) goops_generic_definition(nodes []reader.NodeId, origin reader.NodeId) ! {
	check_arity('define-generic', nodes.len - 1, 1, 1)!
	name := b.code.variable(nodes[1])!
	b.declare_global_keyword(name)
	depth, slot := b.goops_definition_slot(name)!
	b.constant(b.code.datum(nodes[1])!, nodes[1])
	b.emit(.goops_define_generic, depth, slot, origin)
}

fn (mut b Builder) goops_definition_slot(name string) !(int, int) {
	binding := b.resolve_binding(name)
	if binding.kind == .lexical { return b.syntax_binding_depth(binding)!, binding.slot }
	return -1, b.name_index(b.global_definition_name(name))
}

fn (mut b Builder) goops_method_definition(nodes []reader.NodeId, origin reader.NodeId) ! {
	check_arity('define-method', nodes.len - 1, 2, -1)!
	signature := b.code.node(nodes[1])!
	if signature.kind != .pair { return failure('define-method needs a generic name') }
	name := b.code.variable(signature.car)!
	b.declare_global_keyword(name)
	depth, slot := b.goops_definition_slot(name)!
	b.constant(b.code.datum(signature.car)!, signature.car)
	rest := b.goops_method_body(signature.cdr, nodes[2..], origin)!
	b.goops_method_metadata(signature.cdr, nodes[2..], origin)!
	b.emit(.goops_define_method, depth, if rest { -slot - 1 } else { slot }, origin)
}

fn (mut b Builder) goops_method_expression(nodes []reader.NodeId, origin reader.NodeId) ! {
	check_arity('method', nodes.len - 1, 1, -1)!
	rest := b.goops_method_body(nodes[1], nodes[2..], origin)!
	b.goops_method_metadata(nodes[1], nodes[2..], origin)!
	b.emit(.goops_make_method, if rest { 1 } else { 0 }, 0, origin)
}

fn (mut b Builder) goops_method_body(formals reader.NodeId, body []reader.NodeId, origin reader.NodeId) !bool {
	if !isnil(b.code.graphs) { b.code.require_finite_spine(formals)! }
	mut signature := []reader.NodeId{}
	mut cursor := formals
	mut rest := ''
	for {
		item := b.code.node(cursor)!
		if item.kind == .empty_list { break }
		if item.kind == .symbol {
			rest = b.code.variable(cursor)!
			break
		}
		if item.kind != .pair { return failure('method formals must be a list') }
		signature << item.car
		cursor = item.cdr
	}
	mut params := []string{cap: signature.len}
	mut seen := map[string]bool{}
	for spec in signature {
		item := b.code.node(spec)!
		if item.kind == .symbol {
			param := b.code.variable(spec)!
			if b.code.binding_key(param) in seen {
				return failure('duplicate method parameter ${param}')
			}
			seen[b.code.binding_key(param)] = true
			params << param
			b.emit(.goops_top, 0, 0, spec)
		} else {
			parts := b.code.nodes(spec)!
			if parts.len != 2 { return failure('method argument needs a name and class') }
			param := b.code.variable(parts[0])!
			if b.code.binding_key(param) in seen {
				return failure('duplicate method parameter ${param}')
			}
			seen[b.code.binding_key(param)] = true
			params << param
			b.expression(parts[1], false)
		}
	}
	if rest != '' {
		if b.code.binding_key(rest) in seen { return failure('duplicate method parameter ${rest}') }
	}
	b.goops_stack_list(params.len, formals)
	b.make_closure(b.goops_method_child(params, rest, body), origin)
	return rest != ''
}

fn (mut b Builder) goops_method_star_definition(nodes []reader.NodeId, origin reader.NodeId) ! {
	check_arity('define-method*', nodes.len - 1, 2, -1)!
	if !isnil(b.code.graphs) { b.code.require_finite_spine(nodes[1])! }
	signature := b.code.node(nodes[1])!
	if signature.kind != .pair { return failure('define-method* needs a generic name') }
	name := b.code.variable(signature.car)!
	formals := b.code.star_formals(signature.cdr, true)!
	b.declare_global_keyword(name)
	depth, slot := b.goops_definition_slot(name)!
	b.constant(b.code.datum(signature.car)!, signature.car)
	b.goops_method_star_body(formals, nodes[2..], origin)!
	b.goops_method_metadata(signature.cdr, nodes[2..], origin)!
	rest := formals.optional.len > 0 || formals.has_keys || formals.rest != ''
	b.emit(.goops_define_method, depth, if rest { -slot - 1 } else { slot }, origin)
}

fn (mut b Builder) goops_method_star_expression(nodes []reader.NodeId, origin reader.NodeId) ! {
	check_arity('method*', nodes.len - 1, 1, -1)!
	formals := b.code.star_formals(nodes[1], true)!
	b.goops_method_star_body(formals, nodes[2..], origin)!
	b.goops_method_metadata(nodes[1], nodes[2..], origin)!
	rest := formals.optional.len > 0 || formals.has_keys || formals.rest != ''
	b.emit(.goops_make_method, if rest { 1 } else { 0 }, 0, origin)
}

fn (mut b Builder) goops_method_star_body(formals StarDeclaration, body []reader.NodeId, origin reader.NodeId) ! {
	for specializer in formals.required_specializers {
		if specializer == reader.no_node {
			b.emit(.goops_top, 0, 0, origin)
		} else {
			b.expression(specializer, false)
		}
	}
	b.goops_stack_list(formals.required.len, origin)
	b.make_closure(b.star_child(formals, body, true), origin)
}

// Preserve public source metadata while removing only required specializers.
// Optional and keyword declarations retain their original syntax.
fn (mut b Builder) goops_method_metadata(formals reader.NodeId, body []reader.NodeId, origin reader.NodeId) ! {
	mut names := []Value{}
	mut cursor := formals
	mut required := true
	for {
		node := b.code.node(cursor)!
		if node.kind != .pair { break }
		item := b.code.node(node.car)!
		if item.kind == .keyword { required = false }
		name := if required && item.kind == .pair {
			b.code.datum(item.car)!
		} else {
			b.code.datum(node.car)!
		}
		names << name
		cursor = node.cdr
	}
	mut declaration := b.code.datum(cursor)!
	for index := names.len - 1; index >= 0; index-- {
		declaration = literal_value(cons(names[index], declaration))
	}
	mut expressions := nil_value()
	for index := body.len - 1; index >= 0; index-- {
		expressions = literal_value(cons(b.code.datum(body[index])!, expressions))
	}
	if body.len == 0 {
		expressions = literal_value(cons(literal_value(list([
			symbol('if', reader.ReadOptions{})!,
			boolean(false),
			boolean(false),
		])), nil_value()))
	}
	b.constant(declaration, origin)
	b.constant(expressions, origin)
}

fn (mut b Builder) goops_extended_constructor(origin reader.NodeId) ! {
	if isnil(b.code.compiler_vm) {
		return failure('extended generic definition needs a compilation VM')
	}
	vm := unsafe { &VM(b.code.compiler_vm) }
	b.constant(vm.goops.extended_constructor, origin)
}

fn (mut b Builder) goops_extended_definition(nodes []reader.NodeId, origin reader.NodeId) ! {
	check_arity('define-extended-generic', nodes.len - 1, 2, 2)!
	name := b.code.variable(nodes[1])!
	b.declare_global_keyword(name)
	b.goops_extended_constructor(origin)!
	b.expression(nodes[2], false)
	b.constant(b.code.datum(nodes[1])!, nodes[1])
	b.emit(.call, 2, 0, origin)
	b.store(name, true, origin)!
}

fn (mut code Code) goops_extended_prefixes(nodes []reader.NodeId) !([]reader.NodeId, []reader.NodeId) {
	check_arity('define-extended-generics', nodes.len - 1, 3, 3)!
	marker := code.datum(nodes[2])!
	if marker.tag != .keyword || marker.text() != 'prefix' {
		return failure('define-extended-generics needs #:prefix')
	}
	names := code.nodes(nodes[1])!
	prefixes := code.nodes(nodes[3])!
	for name in names { _ = code.variable(name)! }
	for prefix in prefixes { _ = code.variable(prefix)! }
	return names, prefixes
}

// Guile's datum->syntax anchor is the unprefixed name, not the prefix token.
// Reuse the ordinary context capture and hydration path so manufactured names
// retain lexical and macro definition scopes even when absent from the input.
fn (mut b Builder) goops_prefixed_reference(name reader.NodeId, prefix reader.NodeId) !reader.NodeId {
	mut storage := arena.new(chunk_size: 1024)
	defer { storage.free() }
	mut origins := new_syntax_input_origins(storage)
	input := b.procedural_input(name, mut origins)!
	raw := b.code.datum_name(prefix)! + b.code.datum_name(name)!
	output := datum_to_syntax(input, text_value(.symbol, raw))!
	return b.hydrate_procedural_output(output, (syntax_object_ref(input)!).data, origins, name)
}

fn (mut b Builder) goops_extended_definitions(nodes []reader.NodeId, origin reader.NodeId) ! {
	names, prefixes := b.code.goops_extended_prefixes(nodes)!
	if names.len == 0 {
		b.constant(unspecified(), origin)
		return
	}
	for index, id in names {
		name := b.code.variable(id)!
		b.declare_global_keyword(name)
		b.goops_extended_constructor(origin)!
		for prefix in prefixes { b.expression(b.goops_prefixed_reference(id, prefix)!, false) }
		b.goops_stack_list(prefixes.len, origin)
		b.constant(b.code.datum(id)!, id)
		b.emit(.call, 2, 0, origin)
		b.store(name, true, origin)!
		if index + 1 < names.len { b.emit(.drop, 0, 0, origin) }
	}
}
