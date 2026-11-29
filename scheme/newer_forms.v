module scheme

import reader

fn (mut b Builder) guarded_sequence(name string, nodes []reader.NodeId, tail bool, origin reader.NodeId) ! {
	check_arity(name, nodes.len - 1, 2, -1)!
	b.expression(nodes[1], false)
	branch := b.emit(.jump_false, 0, 0, origin)
	if name == 'when' {
		b.sequence(nodes[2..], tail)
	} else {
		b.constant(unspecified(), origin)
	}
	finish := b.emit(.jump, 0, 0, origin)
	b.patch(branch, b.function.instructions.len)
	if name == 'unless' {
		b.sequence(nodes[2..], tail)
	} else {
		b.constant(unspecified(), origin)
	}
	b.patch(finish, b.function.instructions.len)
}
