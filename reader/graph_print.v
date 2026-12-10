module reader

import arena
import strings
import unicode17

struct ReaderPrintMark {
mut:
	repeated bool
	label    int = -1
}

struct ReaderScanJob {
	id    NodeId
	index int = -1
}

struct ReaderPrintGraph {
mut:
	marks         map[NodeId]ReaderPrintMark
	pending       []ReaderScanJob
	preserve_case bool
	serial        int
}

// Only label targets can introduce identity sharing in the immutable parsed
// arena. The parser marks those targets in a spare Cell flag, so ordinary atoms
// do not require a graph-wide identity map even on this cold printing path.
fn (mut graph ReaderPrintGraph) scan(a &DatumArena, root NodeId) {
	unsafe { graph.pending.flags.set(.noslices) }
	graph.pending << ReaderScanJob{ id: root }
	for graph.pending.len > 0 {
		job := graph.pending.pop()
		if job.index >= 0 {
			n := a.stored(job.id)
			if job.index < int(n.cdr) {
				graph.pending << ReaderScanJob{ id: job.id, index: job.index + 1 }
				graph.pending << ReaderScanJob{ id: a.element(int(n.car) + job.index) }
			}
			continue
		}
		raw := a.stored(job.id)
		id := if raw.kind == .reference { raw.car } else { job.id }
		n := a.stored(id)
		if n.flags & 32 != 0 {
			if mark := graph.marks[id] {
				graph.marks[id] = ReaderPrintMark{ ...mark, repeated: true }
				continue
			}
			graph.marks[id] = ReaderPrintMark{}
		}
		if n.kind == .symbol && n.flags & 1 != 0 { graph.preserve_case = true }
		if n.kind == .keyword && a.stored(n.car).flags & 1 != 0 { graph.preserve_case = true }
		if n.kind == .pair {
			graph.pending << ReaderScanJob{ id: n.cdr }
			graph.pending << ReaderScanJob{ id: n.car }
		} else if n.kind in [.vector, .bytevector] && n.cdr > 0 {
			graph.pending << ReaderScanJob{ id: id, index: 1 }
			graph.pending << ReaderScanJob{ id: a.element(int(n.car)) }
		}
	}
}

fn (a &DatumArena) write_graph(id NodeId) !string {
	mut storage := arena.new(chunk_size: 4096)
	defer { storage.free() }
	mut graph := scan_print_graph(storage, a, id)
	mut out := strings.new_builder(64)
	defer { unsafe { out.free() } }
	if graph.preserve_case { out.write_string('#!no-fold-case ') }
	graph.write_node(a, mut out, id, 0)!
	return out.str()
}

fn scan_print_graph(storage arena.Arena, source &DatumArena, id NodeId) ReaderPrintGraph {
	storage.push()
	defer { storage.pop() }
	mut graph := ReaderPrintGraph{}
	graph.scan(source, id)
	return graph
}

fn write_decimal_label(mut out strings.Builder, value int) {
	mut place := 1
	for value / place >= 10 { place *= 10 }
	for place > 0 {
		out.write_u8(`0` + u8((value / place) % 10))
		place /= 10
	}
}

fn (mut graph ReaderPrintGraph) write_node(a &DatumArena, mut out strings.Builder, raw_id NodeId, depth int) ! {
	if depth > max_depth { return error('datum printing nesting limit exceeded') }
	raw := a.stored(raw_id)
	id := if raw.kind == .reference { raw.car } else { raw_id }
	n := a.stored(id)
	if n.flags & 32 != 0 {
		mark := graph.marks[id]
		if mark.repeated {
			out.write_u8(`#`)
			if mark.label >= 0 {
				write_decimal_label(mut out, mark.label)
				out.write_u8(`#`)
				return
			}
			graph.marks[id] = ReaderPrintMark{ ...mark, label: graph.serial }
			write_decimal_label(mut out, graph.serial)
			graph.serial++
			out.write_u8(`=`)
		}
	}
	match n.kind {
		.empty_list { out.write_string('()') }
		.symbol { write_decoded_symbol(mut out, a.source, n) }
		.keyword {
			out.write_string('#:')
			write_decoded_symbol(mut out, a.source, a.stored(n.car))
		}
		.boolean { out.write_string(if a.source[n.start + 1] in [`t`, `T`] { '#t' } else { '#f' }) }
		.number, .string_literal { append_source(mut out, a.source, n.start, n.end) }
		.character {
			out.write_string(r'#\x')
			write_hex_scalar(mut out, u32(a.character_value(id)!))
		}
		.vector, .bytevector {
			out.write_string(if n.kind == .vector { '#(' } else { '#u8(' })
			for i in 0 .. int(n.cdr) {
				if i > 0 { out.write_u8(` `) }
				graph.write_node(a, mut out, a.element(int(n.car) + i), depth + 1)!
			}
			out.write_u8(`)`)
		}
		.pair {
			out.write_u8(`(`)
			mut current := id
			for {
				pair := a.stored(current)
				graph.write_node(a, mut out, pair.car, depth + 1)!
				tail_raw := a.stored(pair.cdr)
				tail_id := if tail_raw.kind == .reference { tail_raw.car } else { pair.cdr }
				tail := a.stored(tail_id)
				if tail.kind == .empty_list && !(tail.flags & 32 != 0 && graph.marks[tail_id].repeated) {
					break
				}
				if tail.kind != .pair || (tail.flags & 32 != 0 && graph.marks[tail_id].repeated) {
					out.write_string(' . ')
					graph.write_node(a, mut out, pair.cdr, depth + 1)!
					break
				}
				out.write_u8(` `)
				current = tail_id
			}
			out.write_u8(`)`)
		}
		.reference { return error('uncompressed reader reference') }
	}
}

fn write_hex_scalar(mut out strings.Builder, value u32) {
	mut shift := 20
	for shift > 0 && (value >> shift) == 0 { shift -= 4 }
	for shift >= 0 {
		digit := u8((value >> shift) & 15)
		out.write_u8(if digit < 10 { `0` + digit } else { `a` + digit - 10 })
		shift -= 4
	}
}

fn write_decoded_symbol(mut out strings.Builder, source string, n Cell) {
	if n.abbreviation != .none {
		out.write_string(abbreviation_name(n.abbreviation))
		return
	}
	if n.flags & (2 | 4 | 16) == 0 {
		if n.flags & 1 != 0 {
			append_source(mut out, source, n.start, n.end)
		} else {
			write_symbol(mut out, source, n)
		}
		return
	}
	out.write_u8(`|`)
	mut cursor := identifier_cursor(source, n)
	for {
		cp := cursor.next()
		if cp == rune(-1) { break }
		if cp == `|` {
			out.write_string(r'\|')
		} else if cp == `\\` || cp < 32 || cp == 127 {
			out.write_string(r'\x')
			write_hex_scalar(mut out, u32(cp))
			out.write_u8(`;`)
		} else if cp < 128 {
			out.write_u8(u8(cp))
		} else {
			encoded, width := unicode17.encode(cp)
			for j in 0 .. width { out.write_u8(u8(encoded >> (j * 8))) }
		}
	}
	out.write_u8(`|`)
}
