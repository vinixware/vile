module reader

import strings

// write produces readable Scheme data. It expands abbreviation notation,
// lowercases symbols, and prints proper lists without dotted empty tails.
pub fn (a &DatumArena) write(id NodeId) !string {
	n := a.semantic_cell(id)!
	if a.flags & (1 | 4) != 0 { return a.write_graph(id) }
	match n.kind {
		.empty_list { return '()' }
		.symbol { return a.symbol_text(n) }
		.boolean { return if a.source[n.start + 1] in [`t`, `T`] { '#t' } else { '#f' } }
		.number, .character, .string_literal { return copy_source_range(a.source, n.start, n.end) }
		.pair, .vector, .bytevector, .keyword {}
		.reference { return a.write(a.canonical_id(id)!) }
	}
	// The root span is a cheap output-size hint. Bound speculative capacity
	// when comments/whitespace dominate, and let expansion grow normally.
	length := n.end - n.start
	capacity := if length < 64 {
		64
	} else if length > 4096 {
		4096
	} else {
		length
	}
	mut out := strings.new_builder(capacity)
	defer { unsafe { out.free() } }
	a.write_node(mut out, id)
	return out.str()
}

// The arena is private, immutable after parsing, acyclic and depth-checked by
// the reader. Public write validates its root once; inner links need no fallible
// dispatch or per-node depth/result machinery.
fn (a &DatumArena) write_node(mut out strings.Builder, id NodeId) {
	n := a.stored(id)
	match n.kind {
		.empty_list { out.write_string('()') }
		.symbol { write_symbol(mut out, a.source, n) }
		.keyword {
			out.write_string('#:')
			write_symbol(mut out, a.source, a.stored(n.car))
		}
		.boolean {
			out.write_string(if a.source[n.start + 1] in [`t`, `T`] { '#t' } else { '#f' })
		}
		.number, .character, .string_literal {
			append_source(mut out, a.source, n.start, n.end)
		}
		.vector, .bytevector {
			out.write_string(if n.kind == .bytevector { '#u8(' } else { '#(' })
			for i := 0; i < int(n.cdr); i++ {
				if i > 0 { out.write_u8(` `) }
				a.write_node(mut out, a.element(int(n.car) + i))
			}
			out.write_u8(`)`)
		}
		.reference { a.write_node(mut out, n.car) }
		.pair {
			out.write_u8(`(`)
			mut current := id
			for {
				cell := a.stored(current)
				a.write_node(mut out, cell.car)
				tail := a.stored(cell.cdr)
				if tail.kind == .empty_list { break }
				if tail.kind != .pair {
					out.write_string(' . ')
					a.write_node(mut out, cell.cdr)
					break
				}
				out.write_u8(` `)
				current = cell.cdr
			}
			out.write_u8(`)`)
		}
	}
}
