module scheme

import reader

struct QQPending {
	id    reader.NodeId
	depth int
}

struct QQPart {
	pair   reader.NodeId
	car    reader.NodeId
	splice bool
	active bool
}

struct QQSegment {
	op       Op
	constant int
	origin   reader.NodeId
}

// Recognize the complete long-form notation, including reader abbreviations.
fn (mut b Builder) qq_marker(id reader.NodeId) !(string, reader.NodeId) {
	n := b.code.node(id)!
	if n.kind != .pair { return '', reader.no_node }
	head := b.code.node(n.car)!
	if head.kind != .symbol { return '', reader.no_node }
	name := b.keyword_name(n.car)!
	if name !in ['quasiquote', 'unquote', 'unquote-splicing'] { return '', reader.no_node }
	parts := b.code.nodes(id)!
	if parts.len != 2 { return failure('${name} needs one template or expression') }
	return name, parts[1]
}

// A static template is a single constant instruction. The scan is iterative so
// a long flat list never consumes the V call stack. Nesting levels, rather than
// the spelling of a comma alone, determine whether evaluation is required.
fn (mut b Builder) qq_active(id reader.NodeId, depth int) !bool {
	if !isnil(b.code.graphs) { return b.qq_graph_active(id, depth) }
	mut pending := [QQPending{id, depth}]
	for pending.len > 0 {
		item := pending.pop()
		n := b.code.node(item.id)!
		if n.kind == .pair {
			name, argument := b.qq_marker(item.id)!
			if name != '' {
				if name != 'quasiquote' && item.depth == 1 { return true }
				pending << QQPending{argument, item.depth + if name == 'quasiquote' {
					1
				} else {
					-1
				}}
			} else {
				pending << QQPending{n.cdr, item.depth}
				pending << QQPending{n.car, item.depth}
			}
		} else if n.kind == .vector {
			for i in 0 .. n.count {
				pending << QQPending{b.code.vector_at(item.id, i)!, item.depth}
			}
		}
	}
	return false
}

fn (mut b Builder) quasiquote(id reader.NodeId, depth int) ! {
	if !b.qq_active(id, depth)! {
		b.constant(b.code.datum(id)!, id)
		return
	}
	name, argument := b.qq_marker(id)!
	if name != '' {
		if depth == 1 && name == 'unquote' {
			b.expression(argument, false)
			return
		}
		if depth == 1 && name == 'unquote-splicing' {
			return failure('unquote-splicing needs a list or vector element position')
		}
		n := b.code.node(id)!
		b.constant(b.code.datum(n.car)!, id)
		b.quasiquote(argument, depth + if name == 'quasiquote' { 1 } else { -1 })!
		b.constant(nil_value(), id)
		b.emit(.qq_cons, 0, 0, id)
		b.emit(.qq_cons, 0, 0, id)
		return
	}
	n := b.code.node(id)!
	if n.kind == .vector {
		mut flags := []u8{len: n.count}
		mut splices := 0
		for i in 0 .. n.count {
			item := b.code.vector_at(id, i)!
			marker, expression := b.qq_marker(item)!
			if depth == 1 && marker == 'unquote-splicing' {
				b.expression(expression, false)
				flags[i] = 1
				splices++
			} else {
				b.quasiquote(item, depth)!
			}
		}
		constant := b.function.constants.len
		b.function.constants << literal_value(owned_string(flags.bytestr(), flags.len))
		b.emit(.qq_vector, constant, splices, id)
		return
	}
	// The active template must be a pair here. Plan its cdr chain once and keep
	// a static suffix as one literal, instead of allocating every suffix pair.
	mut parts := []QQPart{}
	mut current := id
	mut last_active := -1
	for {
		node := b.code.node(current)!
		if node.kind != .pair { break }
		marker, _ := b.qq_marker(current)!
		if marker != '' { break }
		active := b.qq_active(node.car, depth)!
		if active { last_active = parts.len }
		head_marker, _ := b.qq_marker(node.car)!
		parts << QQPart{current, node.car, depth == 1 && head_marker == 'unquote-splicing', active}
		current = node.cdr
	}
	tail_active := b.qq_active(current, depth)!
	count := if tail_active { parts.len } else { last_active + 1 }
	mut segments := []QQSegment{}
	for i := 0; i < count; {
		if parts[i].active {
			if parts[i].splice {
				_, expression := b.qq_marker(parts[i].car)!
				b.expression(expression, false)
			} else {
				b.quasiquote(parts[i].car, depth)!
			}
			segments << QQSegment{if parts[i].splice { Op.qq_splice } else { Op.qq_cons }, 0, parts[i].pair}
			i++
		} else {
			start := i
			for i < count && !parts[i].active { i++ }
			if i - start == 1 {
				b.constant(b.code.datum(parts[start].car)!, parts[start].car)
				segments << QQSegment{Op.qq_cons, 0, parts[start].pair}
			} else {
				mut items := []Value{len: i - start}
				for j in start .. i { items[j - start] = b.code.datum(parts[j].car)! }
				constant := b.function.constants.len
				b.function.constants << literal_value(vector(items))
				segments << QQSegment{Op.qq_prefix, constant, parts[start].pair}
			}
		}
	}
	if tail_active {
		b.quasiquote(current, depth)!
	} else {
		suffix := if count < parts.len { parts[count].pair } else { current }
		b.constant(b.code.datum(suffix)!, id)
	}
	for i := segments.len - 1; i >= 0; i-- {
		b.emit(segments[i].op, segments[i].constant, 0, segments[i].origin)
	}
}

fn splice_onto(prefix Value, tail Value) !Value {
	count := prefix.list_length()!
	mut current := prefix
	mut builder := ListBuilder{}
	for _ in 0 .. count {
		pair := current.pair_pointer()
		builder.push(pair.car)
		current = pair.cdr
	}
	return builder.finish(tail)
}

fn splice_vector(values []Value, flags string) !Value {
	mut count := values.len
	for i, flag in flags {
		if flag == 1 {
			extra := values[i].list_length()!
			if extra > max_int - count { return failure('vector length exceeds supported range') }
			count += extra - 1
		}
	}
	mut items := value_storage(count)
	mut offset := 0
	for i, value in values {
		if flags[i] == 0 {
			container_store_validated(mut items, offset, value)
			offset++
		} else {
			mut current := value
			for current.tag == .pair {
				pair := current.pair_pointer()
				container_store_validated(mut items, offset, pair.car)
				offset++
				current = pair.cdr
			}
		}
	}
	return payload_value(.vector, &Vector{ items: items })
}
