module scheme

import reader

fn (mut b Builder) bytevector_endianness(nodes []reader.NodeId, origin reader.NodeId) ! {
	check_arity('endianness', nodes.len - 1, 1, 1)!
	if b.code.node(nodes[1])!.kind != .symbol {
		return failure('endianness requires big or little symbol name')
	}
	name := b.code.datum_name(nodes[1])!
	if name !in ['big', 'little'] { return failure('unsupported endianness symbol') }
	b.constant(text_value(.symbol, name), origin)
}
