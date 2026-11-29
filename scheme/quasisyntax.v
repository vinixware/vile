module scheme

import reader

// Expressions are captured once, outside template repetitions. Private splice
// variables carry their list unchanged; the renderer copies only output cells.
struct QuasisyntaxPlan {
mut:
	patterns []reader.NodeId
	inputs   []reader.NodeId
	splices  []string
}

fn (mut b Builder) quasisyntax_marker(id reader.NodeId) !(string, []reader.NodeId) {
	node := b.code.node(id)!
	if node.kind != .pair || b.code.node(node.car)!.kind != .symbol { return '', []reader.NodeId{} }
	name := b.keyword_name(node.car)!
	if name !in ['quasisyntax', 'unsyntax', 'unsyntax-splicing'] { return '', []reader.NodeId{} }
	parts := b.code.nodes(id)!
	if name == 'quasisyntax' && parts.len != 2 { return failure('quasisyntax needs one template') }
	return name, parts
}

// Reuse the existing pointer-free quasiquote work arena. Graph paths are checked
// before rebuilding, including cycles whose nesting depth would otherwise grow.
// Active operands are expressions and retain the ordinary compiler's graph rules.
fn (mut b Builder) validate_quasisyntax_graph(id reader.NodeId) ! {
	mut scratch := new_qq_graph_scratch()
	defer { scratch.release() }
	scratch.add(id, 1, false)
	for scratch.jobs.len > 0 {
		job := scratch.jobs.pop()
		if job.depth > 512 { return failure('quasisyntax nesting limit exceeded') }
		canonical := if isnil(b.code.graphs) { job.id } else { b.code.canonical_syntax_id(job.id)! }
		key := syntax_capture_key(int(canonical), i32(job.depth))
		if job.leaving {
			scratch.mark(canonical, key, true)
			continue
		}
		if !isnil(b.code.graphs) {
			if canonical in scratch.active {
				return failure('cannot evaluate circular quasisyntax template')
			}
			if key in scratch.done { continue }
		}
		node := b.code.node(job.id)!
		if node.kind !in [.pair, .vector] { continue }
		if !isnil(b.code.graphs) {
			scratch.mark(canonical, key, false)
			scratch.add(canonical, job.depth, true)
		}
		if node.kind == .pair {
			name, parts := b.quasisyntax_marker(job.id)!
			if name != '' {
				if name == 'quasisyntax' || job.depth > 1 {
					for argument in parts[1..] {
						scratch.add(argument, job.depth + if name == 'quasisyntax' { 1 } else { -1 }, false)
					}
				}
			} else {
				scratch.add(node.cdr, job.depth, false)
				scratch.add(node.car, job.depth, false)
			}
		} else {
			for i in 0 .. node.count { scratch.add(b.code.vector_at(job.id, i)!, job.depth, false) }
		}
	}
}

fn (mut b Builder) quasisyntax_form(nodes []reader.NodeId, tail bool, origin reader.NodeId) ! {
	check_arity('quasisyntax', nodes.len - 1, 1, 1)!
	if !isnil(b.code.graphs) { b.validate_quasisyntax_graph(nodes[1])! }
	mut plan := QuasisyntaxPlan{}
	template := b.quasisyntax_template(nodes[1], 1, 0, false, mut plan)!
	if plan.inputs.len == 0 {
		b.syntax_template(template, origin)!
		return
	}
	pattern := b.code.syntax_list(plan.patterns, origin)!
	clause := b.code.syntax_list([pattern, template], origin)!
	b.syntax_case_dispatch([], [clause], reader.no_node, plan.inputs, .template, plan.splices, tail, origin)!
}

fn (mut b Builder) quasisyntax_capture(expression reader.NodeId, splice bool, mut plan QuasisyntaxPlan) !reader.NodeId {
	mut generated := b.code.syntax_arena()
	if generated.serial == ~u64(0) {
		return failure('generated identifier count exceeds supported range')
	}
	generated.serial++
	// External NUL-leading names use a distinct escaped-source key space.
	name := '\x00~q${b.code.syntax_seed}.${generated.serial}'
	variable := b.code.syntax_symbol(name, 'quasisyntax-value', expression)!
	plan.patterns << variable
	plan.inputs << expression
	if splice { plan.splices << name }
	return variable
}

fn (mut b Builder) quasisyntax_element(id reader.NodeId, depth int, nesting int, mut plan QuasisyntaxPlan, mut output []reader.NodeId) ! {
	name, parts := b.quasisyntax_marker(id)!
	if depth == 1 && name in ['unsyntax', 'unsyntax-splicing'] {
		for expression in parts[1..] {
			output << b.quasisyntax_capture(expression, name == 'unsyntax-splicing', mut plan)!
		}
	} else {
		output << b.quasisyntax_template(id, depth, nesting, true, mut plan)!
	}
}

// Cdr chains iterate; recursion is limited to actual nesting. Unchanged regions
// keep their original source IDs and definition-site contexts.
fn (mut b Builder) quasisyntax_template(id reader.NodeId, depth int, nesting int, element bool, mut plan QuasisyntaxPlan) !reader.NodeId {
	if nesting > 512 || depth > 512 { return failure('quasisyntax nesting limit exceeded') }
	name, parts := b.quasisyntax_marker(id)!
	if name != '' {
		if name != 'quasisyntax' && !element && parts.len != 2 {
			return failure('${name} with zero or multiple operands needs a list or vector element position')
		}
		if depth == 1 && name != 'quasisyntax' {
			if name == 'unsyntax-splicing' {
				return failure('unsyntax-splicing needs a list or vector element position')
			}
			return b.quasisyntax_capture(parts[1], false, mut plan)
		}
		mut output := []reader.NodeId{cap: parts.len}
		output << parts[0]
		if name == 'quasisyntax' {
			output << b.quasisyntax_template(parts[1], depth + 1, nesting + 1, false, mut plan)!
		} else {
			for argument in parts[1..] {
				b.quasisyntax_element(argument, depth - 1, nesting + 1, mut plan, mut output)!
			}
		}
		if output == parts { return id }
		return b.code.syntax_list(output, id)
	}
	node := b.code.node(id)!
	if node.kind == .vector {
		mut output := []reader.NodeId{cap: node.count}
		mut changed := false
		for i in 0 .. node.count {
			item := b.code.vector_at(id, i)!
			before := output.len
			b.quasisyntax_element(item, depth, nesting + 1, mut plan, mut output)!
			if output.len != before + 1 || output[before] != item { changed = true }
		}
		return if changed { b.code.syntax_vector(output, id)! } else { id }
	}
	if node.kind != .pair { return id }
	mut output := []reader.NodeId{}
	mut cursor := id
	mut changed := false
	for {
		pair := b.code.node(cursor)!
		if pair.kind != .pair { break }
		if cursor != id {
			marker, _ := b.quasisyntax_marker(cursor)!
			if marker != '' { break }
		}
		before := output.len
		b.quasisyntax_element(pair.car, depth, nesting + 1, mut plan, mut output)!
		if output.len != before + 1 || output[before] != pair.car { changed = true }
		cursor = pair.cdr
	}
	mut result := b.quasisyntax_template(cursor, depth, nesting + 1, false, mut plan)!
	if !changed && result == cursor { return id }
	for i := output.len - 1; i >= 0; i-- { result = b.code.syntax_pair(output[i], result, id)! }
	return result
}
