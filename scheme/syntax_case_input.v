module scheme

import reader

@[heap]
struct SyntaxCaseValues {
mut:
	items map[u64]Value
}

// Read-only singleton: V may heap-promote an address-taken local even for
// an empty struct. Every empty input has the same immutable structural view.
struct SyntaxCaseEmptySource {}

const syntax_case_empty_source = SyntaxCaseEmptySource{}

fn (source &SyntaxCaseEmptySource) value(_ reader.NodeId) Value {
	return nil_value()
}

fn case_input_node[T](source &T, id i32) !reader.Node {
	$if T is SyntaxCaseEmptySource {
		return reader.Node{ kind: .empty_list }
	} $else $if T is SyntaxObjectData {
		return graph_source_node(source.tree, reader.NodeId(id))
	} $else {
		return graph_source_node(source, reader.NodeId(id))
	}
}

fn case_input_vector_at[T](source &T, id i32, index int) !i32 {
	$if T is SyntaxCaseEmptySource {
		return failure('empty syntax has no vector elements')
	} $else $if T is SyntaxObjectData {
		return i32(graph_source_vector_at(source.tree, reader.NodeId(id), index)!)
	} $else {
		return i32(graph_source_vector_at(source, reader.NodeId(id), index)!)
	}
}

fn case_input_atom[T](source &T, id i32) !Value {
	$if T is SyntaxObjectData {
		return graph_source_atom(source.tree, reader.NodeId(id))
	} $else {
		value := source.value(reader.NodeId(id))
		if value.tag != .syntax { return value }
		object := syntax_object_ref(value)!
		return graph_source_atom(object.data.tree, reader.NodeId(object.index))
	}
}

fn case_literal_binding(literal SyntaxBinding, actual SyntaxBinding, owner &Owner, input_owner &Owner) bool {
	return runtime_syntax_binding_equal(literal, actual, owner, input_owner)
}

fn case_input_literal[T](matcher &SyntaxCaseMatcher, source &T, id i32, literal SyntaxBinding) !bool {
	$if T is SyntaxObjectData {
		actual := source.tree.identifiers[source.tree.nodes[id].car].binding
		return case_literal_binding(literal, actual, matcher.owner, source.owner)
	} $else {
		value := source.value(reader.NodeId(id))
		if !syntax_identifier(value) { return false }
		info := syntax_identifier_info(value)!
		object := syntax_object_ref(value)!
		return case_literal_binding(literal, info.binding, matcher.owner, object.data.owner)
	}
}

fn capture_case_value[T](source &T, id i32, variable int, path i32, mut captures SyntaxCaseCaptures) ! {
	key := syntax_capture_key(variable, path)
	$if T is SyntaxObjectData {
		captures.coordinates.items[key] = id
	} $else {
		capture_case_raw(source.value(reader.NodeId(id)), variable, path, mut captures)
	}
}

fn capture_case_raw(value Value, variable int, path i32, mut captures SyntaxCaseCaptures) {
	if isnil(captures.values) { captures.values = &SyntaxCaseValues{} }
	captures.values.items[syntax_capture_key(variable, path)] = value
}
