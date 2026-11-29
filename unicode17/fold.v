module unicode17

import encoding.utf8

// Source is already validated UTF8. Compares the full-fold scalar stream to an
// ASCII spelling without materializing either a rune array or a folded string.
pub fn matches_ascii(source string, start int, end int, expected string, folding bool) bool {
	mut pos := start
	mut index := 0
	for pos < end {
		cp, width := utf8.decode_rune_at(source, pos)
		pos += width
		if cp < 128 || !folding {
			value := if folding && cp >= `A` && cp <= `Z` { cp + 32 } else { cp }
			if index >= expected.len || value != rune(expected[index]) { return false }
			index++
			continue
		}
		a, b, c, count := fold(cp)
		for i in 0 .. count {
			if index >= expected.len || (if i == 0 {
				a
			} else if i == 1 {
				b
			} else {
				c
			}) != i32(expected[index]) {
				return false
			}
			index++
		}
	}
	return index == expected.len
}
