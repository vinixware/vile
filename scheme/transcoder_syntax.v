module scheme

import reader

fn (mut b Builder) transcoder_choice_syntax(name string, nodes []reader.NodeId, origin reader.NodeId) ! {
	check_arity(name, nodes.len - 1, 1, 1)!
	if b.code.node(nodes[1])!.kind != .symbol {
		return failure('${name} requires a literal symbol name')
	}
	raw := b.code.datum_name(nodes[1])!
	if name == 'eol-style' {
		style := parse_eol_name(raw)!
		b.constant(text_value(.symbol, eol_name(style)), origin)
	} else if name == 'error-handling-mode' {
		mode := parse_error_mode_name(raw)!
		b.constant(text_value(.symbol, error_mode_name(mode)), origin)
	} else {
		mode := parse_buffer_mode_name(raw)!
		b.constant(file_buffer_mode_symbols[int(mode)], origin)
	}
}
