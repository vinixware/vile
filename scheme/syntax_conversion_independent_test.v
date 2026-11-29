module scheme

import arena
import reader

// Desired-result tests for the source17 private conversion successor.
// Authored read-only; no compiler or formatter execution by this reviewer.
fn review_conversion_input(source string) Value {
	code := &Code{ doc: reader.read_all(source) or { panic(err.msg()) } }
	mut builder := Builder{ code: code, function: &Function{ code: code } }
	tree, roots := builder.freeze_syntax_input(code.doc.forms) or { panic(err.msg()) }
	return wrapped_syntax(&SyntaxObjectData{ tree: tree }, int(roots[0])) or { panic(err.msg()) }
}

fn review_conversion_vector_bytes(input Value) int {
	mut output := arena.new(chunk_size: 1024 * 1024)
	output.push()
	value := syntax_to_datum(input) or { panic(err.msg()) }
	assert output.is_current()
	assert value.tag == .vector && output.owns(value.pointer())
	assert output.owns(value.vector_pointer().items.data)
	used := output.used()
	output.pop()
	output.free()
	return used
}

fn test_independent_conversion_subform_follows_backreferences_outside_its_parent_path() {
	input := review_conversion_input('#1=#(111 #2=(7 . #1#) #2#)')
	child := syntax_vector_ref(input, 1) or { panic(err.msg()) }
	first := syntax_to_datum(child) or { panic(err.msg()) }
	assert first.tag == .pair && !first.read_only
	assert first.pair_pointer().car.as_integer() or { panic(err.msg()) } == 7
	parent := first.pair_pointer().cdr
	assert parent.tag == .vector && !parent.read_only
	assert parent.vector_pointer().items.len == 3
	assert parent.vector_pointer().items[0].as_integer() or { panic(err.msg()) } == 111
	assert eqv(first, parent.vector_pointer().items[1])
	assert eqv(first, parent.vector_pointer().items[2])
	mut changed := parent.vector_pointer()
	changed.items[0] = integer(99)
	second := syntax_to_datum(child) or { panic(err.msg()) }
	assert !eqv(first, second)
	assert second.pair_pointer().cdr.vector_pointer().items[0].as_integer() or { panic(err.msg()) } == 111
}

fn test_independent_conversion_fresh_outputs_keep_internal_sharing_and_survive_work_arena_churn() {
	input := review_conversion_input('#(#1=(1 . #2=#(2 #1#)) #1# #2#)')
	mut output := arena.new()
	output.push()
	first := syntax_to_datum(input) or { panic(err.msg()) }
	pair := first.vector_pointer().items[0]
	inner := first.vector_pointer().items[2]
	assert eqv(pair, first.vector_pointer().items[1])
	assert eqv(inner, pair.pair_pointer().cdr)
	assert eqv(pair, inner.vector_pointer().items[1])
	assert output.owns(first.pointer()) && output.owns(pair.pointer()) && output.owns(inner.pointer())
	assert output.owns(first.vector_pointer().items.data) && output.owns(inner.vector_pointer().items.data)
	for _ in 0 .. 40 {
		another := syntax_to_datum(input) or { panic(err.msg()) }
		assert !eqv(first, another)
		assert !eqv(pair, another.vector_pointer().items[0])
		assert output.is_current()
	}
	gc_collect()
	assert pair.pair_pointer().car.as_integer() or { panic(err.msg()) } == 1
	assert eqv(pair, inner.vector_pointer().items[1])
	output.pop()
	output.free()
}

fn test_independent_conversion_vector_retains_only_header_and_element_storage() {
	small := review_conversion_input('#(' + '1 '.repeat(8) + ')')
	large := review_conversion_input('#(' + '1 '.repeat(4096) + ')')
	assert review_conversion_vector_bytes(large) - review_conversion_vector_bytes(small) == (4096 - 8) * int(sizeof(Value))
}

fn test_independent_conversion_direct_syntax_tree_memo_is_cleared_before_temporary_arena_release() {
	input := review_conversion_input('#1=#(#2=(7 . #1#) #2#)')
	object := syntax_object_ref(input) or { panic(err.msg()) }
	mut cache := map[reader.NodeId]Value{}
	first := materialize_datum_graph(object.data.tree, reader.NodeId(object.index), mut cache, false) or { panic(err.msg()) }
	assert cache.len == 0
	gc_collect()
	second := materialize_datum_graph(object.data.tree, reader.NodeId(object.index), mut cache, false) or { panic(err.msg()) }
	assert cache.len == 0 && !eqv(first, second)
	assert eqv(first.vector_pointer().items[0], first.vector_pointer().items[1])
	assert eqv(first, first.vector_pointer().items[0].pair_pointer().cdr)
	assert eqv(second, second.vector_pointer().items[0].pair_pointer().cdr)
	for _ in 0 .. 40 {
		next := materialize_datum_graph(object.data.tree, reader.NodeId(object.index), mut cache, false) or { panic(err.msg()) }
		assert cache.len == 0 && !eqv(first, next) && !eqv(second, next)
		assert eqv(next.vector_pointer().items[0], next.vector_pointer().items[1])
		assert eqv(next, next.vector_pointer().items[0].pair_pointer().cdr)
	}
	unsafe { cache.free() }
}

fn test_independent_conversion_direct_memo_recovers_after_partial_graph_error() {
	mut tree := &SyntaxTree{
		nodes: [SyntaxTreeNode{ kind: .vector, car: 0, cdr: 2 },
			SyntaxTreeNode{ kind: .pair, car: 0, cdr: 2 },
			SyntaxTreeNode{ kind: .reference }]
		elements: [i32(1), 2]
	}
	mut cache := map[reader.NodeId]Value{}
	if _ := materialize_datum_graph(tree, reader.NodeId(0), mut cache, false) {
		assert false, 'invalid scalar syntax must fail after compound publication'
	} else {
		assert err.msg().contains('expected a scalar syntax datum')
	}
	assert cache.len == 0
	gc_collect()
	tree.nodes[2] = SyntaxTreeNode{ kind: .empty_list }
	for _ in 0 .. 2 {
		value := materialize_datum_graph(tree, reader.NodeId(0), mut cache, false) or { panic(err.msg()) }
		assert cache.len == 0
		assert eqv(value, value.vector_pointer().items[0].pair_pointer().car)
		assert value.vector_pointer().items[1].tag == .nil
	}
	unsafe { cache.free() }
}

fn test_independent_conversion_direct_memo_symbol_growth_survives_work_arena_release() {
	mut names := []string{}
	for index in 0 .. 64 { names << 'symbol-${index}' }
	input := review_conversion_input('#(' + names.join(' ') + ')')
	object := syntax_object_ref(input) or { panic(err.msg()) }
	mut cache := map[reader.NodeId]Value{}
	for _ in 0 .. 4 {
		value := materialize_datum_graph(object.data.tree, reader.NodeId(object.index), mut cache, false) or { panic(err.msg()) }
		assert cache.len == 0 && value.vector_pointer().items.len == names.len
		for index, name in names {
			assert value.vector_pointer().items[index].symbol_name() or { panic(err.msg()) } == name
		}
		gc_collect()
	}
	unsafe { cache.free() }
}

struct ConversionCleanupResult {
mut:
	failed bool
}

fn review_conversion_clear_without_allocation(mut cache map[reader.NodeId]Value, mut result ConversionCleanupResult) {
	defer { if _ := recover() { result.failed = true } }
	clear_syntax_datum_cache(mut cache)
}

fn test_independent_conversion_direct_memo_cleanup_needs_no_backing_allocation() {
	for count in [1, 13, 26, 52] {
		mut cache := map[reader.NodeId]Value{}
		for index in 0 .. count { cache[reader.NodeId(index)] = integer(index) }
		mut denied := arena.new(limits: arena.ChunkLimits{ max_live_bytes: 0 })
		mut result := ConversionCleanupResult{}
		denied.push()
		review_conversion_clear_without_allocation(mut cache, mut result)
		denied.pop()
		assert !result.failed && denied.used() == 0
		denied.free()
		assert cache.len == 0
		cache[reader.NodeId(0)] = integer(42)
		assert cache[reader.NodeId(0)].as_integer() or { panic(err.msg()) } == 42
		unsafe { cache.free() }
	}
}

fn test_independent_conversion_supplied_memo_error_leaves_worklist_owned_by_caller() {
	tree := &SyntaxTree{
		nodes: [SyntaxTreeNode{ kind: .vector, car: 0, cdr: 2 },
			SyntaxTreeNode{ kind: .pair, car: 0, cdr: 2 },
			SyntaxTreeNode{ kind: .reference }]
		elements: [i32(1), 2]
	}
	mut output := arena.new()
	output.push()
	mut jobs := new_datum_graph_jobs()
	mut cache := new_scratch_datum_cache(jobs.storage)
	if _ := materialize_datum_graph_in(tree, reader.NodeId(0), mut cache, false, jobs) {
		assert false, 'invalid scalar syntax must fail after compound publication'
	} else {
		assert err.msg().contains('expected a scalar syntax datum')
	}
	assert cache.len == 0 && output.is_current()
	assert jobs.storage.used() > 0
	jobs.release()
	gc_collect()
	assert cache.len == 0 && output.is_current()
	output.pop()
	output.free()
}

fn test_independent_conversion_code_and_document_memos_remain_persistent_and_keep_literal_policy() {
	doc := reader.read_all('#1=(1 . #1#)') or { panic(err.msg()) }
	mut code := &Code{ doc: doc }
	code.enable_datum_graphs()
	literal := code.datum(doc.forms[0]) or { panic(err.msg()) }
	assert literal.read_only && code.literals.len > 0
	assert eqv(literal, code.datum(doc.forms[0]) or { panic(err.msg()) })
	mut cache := map[reader.NodeId]Value{}
	mutable := materialize_datum_graph(&doc, doc.forms[0], mut cache, false) or { panic(err.msg()) }
	assert cache.len > 0 && !mutable.read_only
	assert eqv(mutable, mutable.pair_pointer().cdr)
	gc_collect()
	assert eqv(mutable, materialize_datum_graph(&doc, doc.forms[0], mut cache, false) or { panic(err.msg()) })
	assert cache.len > 0
	assert !eqv(literal, mutable)
}

fn test_independent_conversion_atoms_keep_literal_payloads_and_restore_external_symbol_spellings() {
	for source, spelling in {
		'||':                       ''
		'|\\x0;1.2/x|':             '\x001.2/x'
		'|\\x0;source/name|':       '\x00source/name'
		'#!no-fold-case |MiXeD/a|': 'MiXeD/a'
		'|MiXeD/a|':                'mixed/a'
	} {
		value := syntax_to_datum(review_conversion_input(source)) or { panic(err.msg()) }
		assert value.symbol_name() or { panic(err.msg()) } == spelling
	}
	input := review_conversion_input('#("text" #u8(1 2) #(3))')
	object := syntax_object_ref(input) or { panic(err.msg()) }
	text_syntax := syntax_vector_ref(input, 0) or { panic(err.msg()) }
	bytes_syntax := syntax_vector_ref(input, 1) or { panic(err.msg()) }
	text_ref := syntax_object_ref(text_syntax) or { panic(err.msg()) }
	bytes_ref := syntax_object_ref(bytes_syntax) or { panic(err.msg()) }
	text_atom := object.data.tree.values[object.data.tree.nodes[text_ref.index].car]
	bytes_atom := object.data.tree.values[object.data.tree.nodes[bytes_ref.index].car]
	output := syntax_to_datum(input) or { panic(err.msg()) }
	items := output.vector_pointer().items
	assert eqv(items[0], text_atom) && items[0].read_only
	assert eqv(items[1], bytes_atom) && items[1].read_only
	assert !output.read_only && !items[2].read_only
	assert !eqv(items[2], syntax_to_datum(syntax_vector_ref(input, 2) or { panic(err.msg()) }) or { panic(err.msg()) })
}
