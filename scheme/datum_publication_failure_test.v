module scheme

import arena
import reader

fn attempt_denied_datum(mut code Code, root reader.NodeId, mut jobs DatumGraphJobs, mut result BoundedResult) {
	defer {
		if message := recover() {
			result.exhausted = arena.allocation_failure() or { panic(message) }
		}
	}
	result.value = materialize_datum_graph_in(code, root, mut code.literals, true, jobs) or { panic(err) }
}

fn check_denied_datum_publication(capacity int) ! {
	doc := reader.read_all('#0=(42 . #0#)')!
	mut owner := arena.new()
	defer { owner.free() }
	owner.push()
	mut storage := arena.new(limits: arena.ChunkLimits{ max_live_bytes: 0 })
	mut code := &Code{ doc: doc, graphs: &SyntaxGraphState{} }
	code.literals.reserve(16)
	mut jobs := DatumGraphJobs{
		storage: storage
		nodes: []reader.NodeId{cap: capacity}
		created: []reader.NodeId{cap: capacity}
	}
	mut result := BoundedResult{}
	attempt_denied_datum(mut code, doc.forms[0], mut jobs, mut result)
	restored := owner.is_current()
	if !restored { unsafe { v_arena_pop(v_arena_current()) } }
	storage.free()
	remaining := code.literals.len
	owner.pop()
	assert restored
	assert (result.exhausted or { panic('expected graph worklist denial') }) == .chunk_limit
	assert remaining == 0
	owner.push()
	value := code.datum(doc.forms[0])!
	pair := value.pair_pointer()
	valid := pair.car.as_integer()! == 42 && pair.cdr.pointer() == value.pointer() && value.read_only
	owner.pop()
	assert valid
}

fn test_denied_first_graph_worklist_growth_does_not_publish_a_placeholder() {
	check_denied_datum_publication(0)!
}

fn test_denied_later_graph_worklist_growth_rolls_back_all_new_memo_entries() {
	check_denied_datum_publication(1)!
}
