module scheme

// A document is allocated once for one frozen syntax graph. Individual
// wrapped subforms are Value handles, not separately allocated objects.
// Binding owners distinguish locations from different embedding VMs.
@[heap]
struct SyntaxObjectData {
	tree    &SyntaxTree
	owner   &Owner               = unsafe { nil }
	context &SyntaxLookupContext = unsafe { nil }
}

struct SyntaxObjectRef {
	data  &SyntaxObjectData
	index i32
}

fn wrapped_syntax(data &SyntaxObjectData, index int) !Value {
	if index < 0 || index >= data.tree.nodes.len || index > 2147483647 {
		return failure('invalid syntax node index')
	}
	return Value{ tag: .syntax, syntax_index: i32(index), bits: ValueBits{ payload: data } }
}

fn syntax_object_ref(value Value) !SyntaxObjectRef {
	if value.tag != .syntax { return failure('expected a syntax object') }
	return SyntaxObjectRef{unsafe { &SyntaxObjectData(value.pointer()) }, value.syntax_index}
}

fn syntax_identifier(value Value) bool {
	if value.tag != .syntax { return false }
	object := unsafe { &SyntaxObjectData(value.pointer()) }
	return object.tree.nodes[value.syntax_index].kind == .symbol
}

fn syntax_identifier_info(value Value) !&SyntaxIdentifier {
	object := syntax_object_ref(value)!
	node := object.data.tree.nodes[object.index]
	if node.kind != .symbol { return failure('expected a syntax identifier') }
	return &object.data.tree.identifiers[node.car]
}

fn bound_syntax_identifier_equal(left Value, right Value) !bool {
	a := syntax_identifier_info(left)!
	b := syntax_identifier_info(right)!
	return a.raw_name == b.raw_name && same_syntax_marks(a.wrap, b.wrap)
}

fn free_syntax_identifier_equal(left Value, right Value) !bool {
	a := syntax_identifier_info(left)!
	b := syntax_identifier_info(right)!
	x := syntax_object_ref(left)!
	y := syntax_object_ref(right)!
	return runtime_syntax_binding_equal(a.binding, b.binding, x.data.owner, y.data.owner)
}

fn syntax_car(value Value) !Value {
	object := syntax_object_ref(value)!
	node := object.data.tree.nodes[object.index]
	if node.kind != .pair { return failure('expected list-structured syntax') }
	return wrapped_syntax(object.data, int(node.car))
}

fn syntax_cdr(value Value) !Value {
	object := syntax_object_ref(value)!
	node := object.data.tree.nodes[object.index]
	if node.kind != .pair { return failure('expected list-structured syntax') }
	return wrapped_syntax(object.data, int(node.cdr))
}

fn syntax_vector_ref(value Value, index int) !Value {
	object := syntax_object_ref(value)!
	node := object.data.tree.nodes[object.index]
	if node.kind != .vector { return failure('expected vector-structured syntax') }
	if index < 0 || index >= int(node.cdr) { return failure('syntax vector index out of range') }
	return wrapped_syntax(object.data, int(object.data.tree.elements[int(node.car) + index]))
}

fn syntax_identifier_context(value Value) !&SyntaxLookupContext {
	info := syntax_identifier_info(value)!
	if !isnil(info.context) { return info.context }
	object := syntax_object_ref(value)!
	if !isnil(object.data.context) { return object.data.context }
	return object.data.tree.context
}
