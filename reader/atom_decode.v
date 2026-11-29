module reader

import encoding.utf8
import unicode17

// IdentifierCursor owns only scalar progress. Its source belongs to the arena;
// it never publishes a byte view or allocates a per-character container.
struct IdentifierCursor {
	source  string
	end     int
	folding bool
mut:
	position     int
	pending0     i32
	pending1     i32
	pending2     i32
	used         int
	next_pending int
}

fn identifier_cursor(source string, n Cell) IdentifierCursor {
	barred := n.flags & 4 != 0
	return IdentifierCursor{
		source:   source
		end:      n.end - if barred { 1 } else { 0 }
		position: n.start + if barred {
			1
		} else {
			0
		}
		folding:  n.flags & 1 == 0
	}
}

fn escaped_scalar(source string, start int) (rune, int) {
	if source[start] !in [`x`, `X`] {
		value := match source[start] {
			`a` { rune(7) }
			`b` { rune(8) }
			`t` { rune(9) }
			`n` { rune(10) }
			`v` { rune(11) }
			`f` { rune(12) }
			`r` { rune(13) }
			else { rune(source[start]) }
		}
		return value, start + 1
	}
	mut value := u32(0)
	mut pos := start + 1
	for source[pos] != `;` {
		c := source[pos]
		value = value * 16 + u32(if c <= `9` { c - `0` } else { (c | 32) - `a` + 10 })
		pos++
	}
	return rune(value), pos + 1
}

fn (mut cursor IdentifierCursor) next() rune {
	if cursor.next_pending < cursor.used {
		value := if cursor.next_pending == 1 { cursor.pending1 } else { cursor.pending2 }
		cursor.next_pending++
		return rune(value)
	}
	if cursor.position >= cursor.end { return rune(-1) }
	mut cp := rune(0)
	if cursor.source[cursor.position] == `\\` {
		value, end := escaped_scalar(cursor.source, cursor.position + 1)
		cp = value
		cursor.position = end
	} else {
		value, width := utf8.decode_rune_at(cursor.source, cursor.position)
		cp = value
		cursor.position += width
	}
	if !cursor.folding { return cp }
	if cp < 128 { return if cp >= `A` && cp <= `Z` { cp + 32 } else { cp } }
	a, b, c, count := unicode17.fold(cp)
	cursor.pending0 = a
	cursor.pending1 = b
	cursor.pending2 = c
	cursor.used = count
	cursor.next_pending = 1
	return rune(a)
}

fn decoded_identifier(source string, n Cell) string {
	mut cursor := identifier_cursor(source, n)
	mut bytes := 0
	for {
		cp := cursor.next()
		if cp == rune(-1) { break }
		bytes += if cp < 0x80 {
			1
		} else if cp < 0x800 {
			2
		} else if cp < 0x10000 {
			3
		} else {
			4
		}
	}
	data := unsafe { malloc_noscan(bytes + 1) }
	cursor = identifier_cursor(source, n)
	mut offset := 0
	for {
		cp := cursor.next()
		if cp == rune(-1) { break }
		if cp < 128 {
			unsafe { data[offset] = u8(cp) }
			offset++
			continue
		}
		encoded, width := unicode17.encode(cp)
		for j in 0 .. width {
			unsafe { data[offset + j] = u8(encoded >> (j * 8)) }
		}
		offset += width
	}
	unsafe {
		data[offset] = 0
		return tos(data, offset)
	}
}

// The lexer has validated all escapes. Result bytes never exceed the original
// payload, so one owned upper-bound allocation handles every extension.
fn decoded_extended_string(source string, start int, end int) string {
	data := unsafe { malloc_noscan(end - start + 1) }
	mut pos := start
	mut out := 0
	for pos < end {
		if source[pos] == `\\` {
			pos++
			if source[pos] in [`x`, `X`] || source[pos] in [`a`, `b`, `t`, `n`, `v`, `f`, `r`,
				`"`, `\\`, `|`] {
				cp, next := escaped_scalar(source, pos)
				pos = next
				if cp < 128 {
					unsafe { data[out] = u8(cp) }
					out++
				} else {
					encoded, width := unicode17.encode(cp)
					for j in 0 .. width {
						unsafe { data[out + j] = u8(encoded >> (j * 8)) }
					}
					out += width
				}
				continue
			}
			// Continuation: skip validated indentation and one logical ending.
			for pos < end {
				cp, width := utf8.decode_rune_at(source, pos)
				if !unicode17.intraline_space(cp) { break }
				pos += width
			}
			pos += string_line_width(source, pos, end)
			for pos < end {
				cp, width := utf8.decode_rune_at(source, pos)
				if !unicode17.intraline_space(cp) { break }
				pos += width
			}
			continue
		}
		width := string_line_width(source, pos, end)
		if width > 0 {
			unsafe { data[out] = `\n` }
			out++
			pos += width
			continue
		}
		unsafe { data[out] = source[pos] }
		out++
		pos++
	}
	unsafe {
		data[out] = 0
		return tos(data, out)
	}
}

fn string_line_width(source string, pos int, end int) int {
	if pos >= end { return 0 }
	if source[pos] == `\n` { return 1 }
	if source[pos] == `\r` {
		if pos + 1 < end && source[pos + 1] == `\n` { return 2 }
		if pos + 2 < end && source[pos + 1] == 0xc2 && source[pos + 2] == 0x85 { return 3 }
		return 1
	}
	if pos + 1 < end && source[pos] == 0xc2 && source[pos + 1] == 0x85 { return 2 }
	if pos + 2 < end && source[pos] == 0xe2 && source[pos + 1] == 0x80 && source[pos + 2] == 0xa8 {
		return 3
	}
	return 0
}
