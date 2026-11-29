module scheme

import reader

// Compile-time pattern-variable bindings share a runtime capture-frame slot.
// The detached descriptor carries no Function, Scope, Code or VM reference.
struct SyntaxCaseVariable {
	pattern  &SyntaxPattern
	variable int
	splice   bool
}

struct SyntaxTemplateReference {
	depth    int
	slot     int
	variable int
	pattern  &SyntaxPattern
}

struct CompiledSyntaxTemplate {
	template   SyntaxCaseTemplate
	references []SyntaxTemplateReference
}

@[heap]
struct ProceduralSyntaxCode {
mut:
	globals_cache &SyntaxGlobalCache       = unsafe { nil }
	private_cache &SyntaxPrivateCache      = unsafe { nil }
	aborted       &CompilerControlTransfer = unsafe { nil }
	matchers      []SyntaxCaseMatcher
	templates     []CompiledSyntaxTemplate
}

fn (mut code Code) procedural_syntax() &ProceduralSyntaxCode {
	if isnil(code.procedural) { code.procedural = &ProceduralSyntaxCode{} }
	return code.procedural
}

fn (b &Builder) syntax_owner() &Owner {
	return if isnil(b.code.compiler_vm) {
		unsafe { nil }
	} else {
		unsafe { (&VM(b.code.compiler_vm)).owner }
	}
}

// One ordinary helper evaluates the input once. Each matched clause receives
// its own activation, so captured syntax and continuations keep fresh lexical
// locations. Rejected fenders return to the selector; only the
// fender needs a return frame, discarded before accepted output runs.
enum SyntaxClauseKind {
	expression
	body
	template
}

fn (mut b Builder) syntax_case_form(nodes []reader.NodeId, tail bool, origin reader.NodeId) ! {
	check_arity('syntax-case', nodes.len - 1, 2, -1)!
	literals := b.code.nodes(nodes[2])!
	b.syntax_case_dispatch(literals, nodes[3..], nodes[1], [], .expression, [], tail, origin)!
}

// The derived with-syntax form shares matching, captures and control transfer.
// Its parallel RHS values are collected without consulting a variable named list.
fn (mut b Builder) with_syntax_form(nodes []reader.NodeId, tail bool, origin reader.NodeId) ! {
	check_arity('with-syntax', nodes.len - 1, 2, -1)!
	bindings := b.code.nodes(nodes[1])!
	mut patterns := []reader.NodeId{cap: bindings.len}
	mut inputs := []reader.NodeId{cap: bindings.len}
	for binding in bindings {
		parts := b.code.nodes(binding)!
		if parts.len != 2 { return failure('with-syntax binding needs a pattern and expression') }
		patterns << parts[0]
		inputs << parts[1]
	}
	pattern := b.code.syntax_list(patterns, origin)!
	mut clause := []reader.NodeId{cap: nodes.len - 1}
	clause << pattern
	clause << nodes[2..]
	combined := b.code.syntax_list(clause, origin)!
	b.syntax_case_dispatch([], [combined], reader.no_node, inputs, .body, [], tail, origin)!
}

fn (mut b Builder) syntax_case_dispatch(literals []reader.NodeId, clauses []reader.NodeId, input reader.NodeId, inputs []reader.NodeId, kind SyntaxClauseKind, splices []string, tail bool, origin reader.NodeId) ! {
	parallel_inputs := kind != .expression
	mut names := map[string]bool{}
	for literal in literals {
		name := b.code.name(literal)!
		if b.code.datum_name(literal)! in ['_', '...'] {
			return failure('syntax-case literal cannot be underscore or ellipsis')
		}
		if b.code.binding_key(name) in names { return failure('duplicate syntax-case literal') }
		names[b.code.binding_key(name)] = true
	}
	function := &Function{ code: b.code, params: 1, slot_count: 1 }
	scope := new_compile_scope(Scope{ parent: b.scope, function: function })
	mut inner := Builder{ code: b.code, function: function, scope: scope, return_tail: b.return_tail && tail }
	for clause in clauses {
		parts := b.code.nodes(clause)!
		if (parallel_inputs && parts.len < 2) || (!parallel_inputs && parts.len !in [
			2,
			3,
		]) {
			return failure('syntax-case clause needs a pattern, optional fender and output expression')
		}
		mut roots := []reader.NodeId{cap: literals.len + 1}
		roots << literals
		roots << parts[0]
		tree, frozen := inner.freeze_syntax(roots)!
		mut bindings := map[i32]SyntaxBinding{}
		for id in frozen[..literals.len] {
			literal := tree.identifiers[tree.nodes[id].car].binding
			for i, info in tree.identifiers {
				if same_syntax_binding(literal, info.binding) { bindings[i32(i)] = literal }
			}
		}
		pattern := tree.compile_case_pattern(frozen.last(), bindings)!
		mut seen := map[string]bool{}
		for variable in pattern.variables {
			key := b.code.binding_key(tree.identifiers[variable.identifier].name)
			if key in seen { return failure('duplicate syntax-case pattern variable') }
			seen[key] = true
		}
		mut metadata := b.code.procedural_syntax()
		index := metadata.matchers.len
		metadata.matchers << SyntaxCaseMatcher{ tree: tree, pattern: &pattern, literals: bindings, owner: b.syntax_owner() }
		inner.emit(.local, 0, 0, origin)
		inner.emit(.syntax_match, index, 0, origin)
		inner.emit(.duplicate, 0, 0, origin)
		miss := inner.emit(.jump_false, 0, 0, origin)
		body := inner.syntax_clause_body(tree, pattern, parts, kind, splices, origin)!
		inner.syntax_scope_function(body, origin)
		inner.emit(.swap, 0, 0, origin)
		inner.emit(if parallel_inputs || parts.len == 2 {
			Op.syntax_scope_tail
		} else {
			Op.syntax_scope_call
		}, 0, 0, origin)
		inner.patch(miss, inner.function.instructions.len)
		inner.emit(.drop, 0, 0, origin)
	}
	inner.fault(if parallel_inputs {
		'no matching with-syntax pattern'
	} else {
		'no matching syntax-case clause'
	}, origin)
	inner.emit(.ret, 0, 0, origin)
	b.syntax_scope_function(function, origin)
	if parallel_inputs {
		for expression in inputs {
			b.expression(expression, false)
			b.emit(.unpack_values, 1, 0, expression)
		}
		b.constant(nil_value(), origin)
		for _ in 0 .. inputs.len { b.emit(.qq_cons, 0, 0, origin) }
	} else {
		b.expression(input, false)
	}
	b.emit(if tail { Op.syntax_scope_tail } else { Op.syntax_scope_call }, 0, 0, origin)
}

fn (mut b Builder) syntax_clause_body(tree &SyntaxTree, pattern &SyntaxPattern, parts []reader.NodeId, kind SyntaxClauseKind, splices []string, origin reader.NodeId) !&Function {
	function := &Function{ code: b.code, params: 1, slot_count: 1 }
	mut scope := new_compile_scope(Scope{ parent: b.scope, function: function, syntax: &SyntaxBindings{} })
	for variable, spec in pattern.variables {
		name := tree.identifiers[spec.identifier].name
		binding := SyntaxBinding{ kind: .lexical, name: name, function: function, slot: 0, pattern_variable: &SyntaxCaseVariable{ pattern: pattern, variable: variable, splice: name in splices } }
		scope.syntax.entries[name] = binding
		key := b.code.binding_key(name)
		if key != name { scope.syntax.entries[key] = binding }
	}
	mut inner := Builder{ code: b.code, function: function, scope: scope, return_tail: b.return_tail }
	if kind == .template {
		inner.syntax_template(parts[1], origin)!
	} else if kind == .body {
		inner.body_sequence(parts[1..], true)
	} else if parts.len == 2 {
		inner.expression(parts[1], true)
	} else {
		// Fender results control selection, so return/break cross this helper.
		inner.return_tail = false
		inner.expression(parts[1], false)
		miss := inner.emit(.jump_false, 0, 0, origin)
		inner.emit(.syntax_accept, 0, 0, origin)
		inner.return_tail = b.return_tail
		inner.expression(parts[2], true)
		inner.emit(.ret, 0, 0, origin)
		inner.patch(miss, inner.function.instructions.len)
		inner.constant(boolean(false), origin)
	}
	inner.emit(.ret, 0, 0, origin)
	return function
}

fn (mut b Builder) syntax_form(nodes []reader.NodeId, origin reader.NodeId) ! {
	check_arity('syntax', nodes.len - 1, 1, 1)!
	b.syntax_template(nodes[1], origin)!
}

fn (mut b Builder) syntax_template(source reader.NodeId, origin reader.NodeId) ! {
	tree, roots := b.freeze_syntax([source])!
	mut pattern := &SyntaxPattern{ root: roots[0] }
	mut references := []SyntaxTemplateReference{}
	mut splices := []bool{}
	for identifier, info in tree.identifiers {
		binding := b.resolve_binding(info.name)
		if isnil(binding.pattern_variable) { continue }
		variable := binding.pattern_variable
		if variable.splice {
			if splices.len == 0 { splices = []bool{len: tree.identifiers.len} }
			splices[identifier] = true
		}
		index := pattern.variables.len
		pattern.indices[i32(identifier)] = index
		pattern.variables << SyntaxVariable{i32(identifier), variable.pattern.variables[variable.variable].depth}
		depth := b.syntax_binding_depth(binding)!
		if depth > b.function.capture_depth { b.function.capture_depth = depth }
		references << SyntaxTemplateReference{ depth: depth, slot: binding.slot, variable: variable.variable, pattern: variable.pattern }
	}
	data := &SyntaxObjectData{ tree: tree, owner: b.syntax_owner(), context: b.capture_syntax_lookup_context()! }
	template := data.compile_case_template_with_splices(roots[0], pattern, splices)!
	mut metadata := b.code.procedural_syntax()
	index := metadata.templates.len
	metadata.templates << CompiledSyntaxTemplate{template, references}
	b.emit(.syntax_expand, index, 0, origin)
}

fn (mut m Machine) match_syntax_case(mut vm VM, index int) ! {
	prototype := m.function.code.procedural.matchers[index]
	matcher := SyntaxCaseMatcher{ ...prototype, owner: vm.owner }
	mut captures := &SyntaxCaseCaptures{ pattern: matcher.pattern }
	input := m.pop_value()
	if matcher.matches_value(input, mut captures)! {
		m.push(payload_value(.syntax_captures, captures))
	} else {
		m.push(boolean(false))
	}
}

struct SyntaxTemplateEnvironment {
	pattern     &SyntaxPattern
	compiled    &CompiledSyntaxTemplate
	environment &Environment = unsafe { nil }
}

fn (source &SyntaxTemplateEnvironment) frame(variable int) !&SyntaxCaseCaptures {
	ref := source.compiled.references[variable]
	env := source.environment.ancestor(ref.depth)
	value := env.slots[ref.slot]
	if value.tag != .syntax_captures { return failure('invalid syntax capture environment') }
	captures := unsafe { &SyntaxCaseCaptures(value.pointer()) }
	if voidptr(captures.pattern) != voidptr(ref.pattern) {
		return failure('syntax capture pattern environment mismatch')
	}
	return captures
}

fn template_capture_value[T](source &T, variable int, indices []int, offset int) !Value {
	$if T is SyntaxCaseCaptures {
		return source.value_at(variable, indices, offset)
	} $else {
		captures := source.frame(variable)!
		return captures.value_at(source.compiled.references[variable].variable, indices, offset)
	}
}

fn template_repeat_length[T](shape &SyntaxTemplate, body i32, indices []int, source &T, levels int) !int {
	depth := indices.len
	drivers := shape.repeats[template_repeat_key(body, depth, depth + levels)] or { return failure('invalid compiled template repetition') }
	mut count := -1
	for driver in drivers {
		variable, coordinates := template_capture_coordinates(source, int(driver.variable))!
		path := coordinates.coordinate(indices, int(driver.offset))!
		width := coordinates.items[syntax_capture_key(variable, path)] or { return failure('missing syntax repetition dimension') }
		if count >= 0 && count != int(width) {
			return failure('template repetition lengths do not match')
		}
		count = int(width)
	}
	return count
}

fn template_capture_coordinates[T](source &T, variable int) !(int, &SyntaxCaptures) {
	$if T is SyntaxCaseCaptures {
		return variable, &source.coordinates
	} $else {
		captures := source.frame(variable)!
		return source.compiled.references[variable].variable, &captures.coordinates
	}
}

fn (mut m Machine) expand_syntax_value(index int) ! {
	compiled := &m.function.code.procedural.templates[index]
	source := SyntaxTemplateEnvironment{ pattern: compiled.template.pattern, compiled: compiled, environment: m.env }
	m.push(compiled.template.expand(&source)!)
}

fn (mut b Builder) syntax_scope_function(function &Function, origin reader.NodeId) {
	index := b.function.children.len
	b.function.children << function
	b.emit(.scope_function, index, 0, origin)
}

// Immediate one-argument helpers share the existing activation cache.
// No Scheme Procedure or permanent escape mark is needed for these calls.
@[direct_array_access]
fn (mut m Machine) call_syntax_scope(mut vm VM, tail bool) ! {
	m.charge(vm.options.max_steps)!
	if !tail && vm.options.max_frames > 0 && m.frames.len >= vm.options.max_frames {
		return failure('continuation frame limit exceeded')
	}
	base := m.stack.len - 2
	function := unsafe { &Function(m.stack[base].pointer()) }
	argument := m.stack[base + 1]
	parent := if function.capture_depth > 0 { m.env } else { unsafe { &Environment(nil) } }
	if !tail { m.reserve_frame_slot(vm)! }
	mut scope := m.checked_activation_for(vm, function, parent, tail && isnil(parent))!
	scope.tail_parent = tail && !isnil(parent)
	container_store_validated(mut scope.slots, 0, argument)
	if !tail {
		m.frames << CallFrame{ function: m.function, env: m.env, ip: m.ip, base: m.base }
		m.base = base
	}
	m.truncate(if tail { m.base } else { base })
	m.function = function
	m.env = scope
	m.ip = 0
}

// The fender's selector return is no longer needed once its clause is accepted.
// Keep fresh pattern locations, but let output share the source tail context.
@[direct_array_access]
fn (mut m Machine) accept_syntax_clause() ! {
	if m.frames.len == 0 { return failure('invalid syntax-case fender continuation') }
	index := m.frames.len - 1
	frame := m.frames[index]
	container_store_validated(mut m.frames, index, CallFrame{})
	m.frames.trim(index)
	m.release_bridge_sites(m.frames.len)
	m.truncate(m.base)
	m.base = frame.base
	if !isnil(m.env.parent) && voidptr(m.env.parent) == voidptr(frame.env) {
		m.env.tail_parent = true
	} else if !isnil(frame.env) {
		// This body does not need its selector activation. Release its transparent
		// tail-parent chain just as an ordinary completed immediate helper does.
		saved := m.env
		m.env = frame.env
		if m.env.tail_parent { m.release_tail_parents(unsafe { nil }) }
		m.cache_environment(mut m.env)
		m.env = saved
	}
}

// Explicit return operands cross transparent helpers through the existing
// ret-only bridge. Materialize only this rare private callee before it exits
// its physical caller; ordinary syntax-case helpers keep their direct path.
@[direct_array_access]
fn (mut m Machine) call_syntax_return(mut vm VM, exit_index int) ! {
	base := m.stack.len - 2
	function := unsafe { &Function(m.stack[base].pointer()) }
	parent := if function.capture_depth > 0 { m.env } else { unsafe { &Environment(nil) } }
	escape_environment(parent)
	value := procedure_value(&Procedure{ mode: .closure, owner: vm.owner, function: function, env: parent })
	container_store_validated(mut m.stack, base, value)
	m.call_return(mut vm, 1, exit_index)!
}

struct CompilerControlTransfer {
	error IError
}
