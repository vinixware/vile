module scheme

import reader

// Unspellable by a source identifier: Code.name preserves this generated
// reader abbreviation, while user-written leading NULs are encoded separately.
const implicit_statement_name = '\x00vile:statement'

fn (mut b Builder) implicit_statement(nodes []reader.NodeId, tail bool, origin reader.NodeId) ! {
	if nodes.len != 2 { return failure('invalid implicit call statement') }
	// Pattern substitution can replace a bare template variable with any
	// expression. Such an expression evaluates once without a second call.
	if b.code.node(nodes[1])!.kind != .symbol {
		b.expression(nodes[1], tail)
		return
	}
	name := b.code.name(nodes[1])!
	binding := b.resolve_binding(name)
	// Existing bare control keywords already compile their own exits.
	if binding.kind == .keyword && binding.name in ['return', 'break', 'continue'] {
		b.expression(nodes[1], tail)
		return
	}
	b.load_resolved(name, binding, nodes[1])!
	b.emit(.implicit_call, int(tail), 0, origin)
}
