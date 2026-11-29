module scheme

import reader

@[inline]
fn (vm &VM) new_source_program(doc reader.Document, context u64, space &Namespace, path string, discard bool) !&Function {
	if vm.uses_bounded_operations() {
		return vm.owner.bounded_files.build_program(vm, doc, context, space, path, discard)
	}
	return source_program(vm.new_code(doc, context, space, path), doc.forms, discard)
}

// The instruction pointer is the resume cursor. A continuation taken in one
// form therefore resumes the correct remaining forms, including on reentry.
fn source_program(code &Code, forms []reader.NodeId, discard bool) &Function {
	// Empty programs need no staged driver or retained expansion scratch.
	if forms.len == 0 { return compile_program(code, []) }
	function := &Function{ code: code }
	mut b := Builder{ code: code, function: function }
	for i, id in forms {
		tail := i == forms.len - 1 && !discard
		b.emit(.source_form, int(id), int(tail), id)
		if !tail { b.emit(.drop, 0, 0, id) }
	}
	if discard { b.constant(unspecified(), reader.no_node) }
	b.emit(.ret, 0, 0, reader.no_node)
	// Only compilation borrows the VM name table. A staged driver (including
	// one retained by a continuation) must not keep the VM through this borrow.
	b.code.release_compile_borrows()
	return function
}

struct SourceImportJob {
	source reader.NodeId
	target reader.NodeId
}

struct SourceImporter {
mut:
	parent             &Code
	code               &Code
	indices            map[reader.NodeId]reader.NodeId
	pending            []SourceImportJob
	use_contexts       &SyntaxUseImportState = unsafe { nil }
	share_use_contexts bool
}

fn (mut importer SourceImporter) reference(source reader.NodeId) !reader.NodeId {
	// Reader and included-document nodes are immutable and contain no generated links.
	if source >= reader.no_node { return source }
	if target := importer.indices[source] { return target }
	node := importer.parent.generated.nodes[-int(source) - 2]
	mut target := reader.no_node
	if node.kind == .symbol {
		symbol_info := importer.parent.generated.symbols[node.car]
		target = importer.code.syntax_symbol(symbol_info.name, symbol_info.raw_name, node.origin)!
		if alias := importer.parent.generated.aliases[symbol_info.name] {
			importer.code.generated.set_alias(symbol_info.name, alias)
			importer.import_use_context(symbol_info.name, alias)
		}
	} else if node.kind in [.pair, .vector] {
		target = importer.code.syntax_node(SyntaxNode{ kind: node.kind, renamed: node.renamed, origin: node.origin })!
		importer.pending << SourceImportJob{source, target}
	} else {
		value := if node.kind == .empty_list {
			nil_value()
		} else {
			importer.parent.atom_datum(source)!
		}
		target = importer.code.syntax_atom(value, node.origin)!
	}
	if !isnil(importer.code.graphs) {
		importer.code.inherit_graph_identity(importer.parent, source, target)!
	}
	if node.kind == .pair {
		token := importer.parent.record_source_uid(source)!
		if token.tag == .record_uid {
			importer.code.keep_record_source_uid(target, token)
		}
	}
	importer.indices[source] = target
	return target
}

// Import just the referenced generated subtree, never its driver's entire
// arena. This keeps a flat datum begin or macro-generated begin linear in size.
// Binding aliases travel with their identifiers so hygiene survives staging.
fn (mut importer SourceImporter) import_form(source reader.NodeId) !reader.NodeId {
	unsafe { importer.pending.flags.set(.noslices) }
	root := importer.reference(source)!
	for importer.pending.len > 0 {
		job := importer.pending.pop()
		node := importer.parent.generated.nodes[-int(job.source) - 2]
		mut result := SyntaxNode{ kind: node.kind, renamed: node.renamed, origin: node.origin }
		if node.kind == .pair {
			car := importer.reference(node.car)!
			cdr := importer.reference(node.cdr)!
			result = SyntaxNode{ ...result, car: car, cdr: cdr }
		} else {
			start := importer.code.generated.elements.len
			count := int(node.cdr)
			if count > 2147483647 - start {
				return failure('source vector exceeds supported range')
			}
			unsafe { importer.code.generated.elements.grow_len(count) }
			for i in 0 .. count {
				child := importer.reference(importer.parent.generated.elements[int(node.car) + i])!
				importer.code.generated.elements[start + i] = child
			}
			result = SyntaxNode{ ...result, car: reader.NodeId(start), cdr: reader.NodeId(count) }
		}
		importer.code.generated.nodes[-int(job.target) - 2] = result
	}
	return root
}

@[inline]
fn (mut m Machine) compile_source_form(mut vm VM, source reader.NodeId) !&Function {
	// Bootstrap uses its constructor's outer allocation boundary. Later forms
	// build private compiler state before their Function enters this machine.
	if vm.uses_bounded_operations() {
		return vm.owner.bounded_files.compile_form(mut vm, mut m, source)
	}
	return m.compile_source_form_inner(mut vm, source)
}

fn (mut m Machine) compile_source_form_inner(mut vm VM, source reader.NodeId) !&Function {
	parent := m.function.code
	mut code := vm.new_code(parent.doc, vm.next_context(), parent.namespace, parent.source_path)
	code.sources = parent.sources
	if !isnil(parent.graphs) {
		code.enable_datum_graphs()
		code.graphs.staged = parent.graphs.staged
		code.graphs.literals = parent.source_form_graph_literals(source)
	}
	code.record_seed = if parent.record_seed != 0 { parent.record_seed } else { parent.syntax_seed }
	code.has_static = parent.has_static
	code.expansions = m.expansions
	scratch := code.enter_list_scratch()
	defer { code.leave_list_scratch(scratch) }
	imported := if source >= reader.no_node {
		source
	} else {
		import_source_form(parent, code, source, true)!
	}
	mut probe := Builder{ code: code, function: &Function{ code: code }, definition_context: true }
	before_expansion := code.expansions
	id := probe.expand_syntax_head(imported)!
	// A new transformer expansion has new occurrences. Plain begin staging and
	// code generation preserve the original reader-backed occurrence identities.
	if code.expansions != before_expansion { code.record_seed = code.syntax_seed }
	node := code.node(id)!
	if node.kind == .pair && code.node(node.car)!.kind == .symbol {
		name := probe.keyword_name(node.car)!
		if name in ['include', 'include-ci', 'cond-expand'] {
			forms := probe.static_forms(name, code.nodes(id)!, id)!
			code.enter_source_group(id)!
			m.expansions = code.expansions
			return source_program(code, forms, false)
		}
	}
	if node.kind == .pair && code.node(node.car)!.kind == .symbol && probe.keyword_name(node.car)! == 'begin' {
		forms := code.nodes(id)!
		code.enter_source_group(id)!
		m.expansions = code.expansions
		return source_program(code, forms[1..], false)
	}
	probe.sequence([id], true)
	probe.emit(.ret, 0, 0, id)
	function := probe.finish_program()
	if !isnil(code.procedural) && !isnil(code.procedural.aborted) {
		return code.procedural.aborted.error
	}
	m.expansions = code.expansions
	return function
}

@[noinline]
fn (mut m Machine) enter_source_form(mut vm VM, source reader.NodeId, tail bool) ! {
	if !tail && vm.options.max_frames > 0 && m.frames.len >= vm.options.max_frames {
		return failure('continuation frame limit exceeded')
	}
	function := m.compile_source_form(mut vm, source)!
	if !tail { m.reserve_frame_slot(vm)! }
	scope := m.checked_activation_for(vm, function, unsafe { nil }, tail)!
	if !tail {
		m.frames << CallFrame{ function: m.function, env: m.env, ip: m.ip, base: m.base }
		m.base = m.stack.len
	} else {
		m.truncate(m.base)
	}
	m.function = function
	m.env = scope
	m.ip = 0
}
