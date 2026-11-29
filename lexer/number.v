module lexer

// Recognize section 7.1.1's numeric grammar without converting to V numbers.
// Exactness, overflow, division by zero and numeric representation are reader
// or runtime decisions. This accepts arbitrarily long numeric spellings.
struct NumberScanner {
	text  string
	radix int
	end   int
mut:
	pos int
}

fn is_number(text string, start int, end int) bool {
	// scan_atom only passes nonempty, in-bounds token spans.
	mut pos := start
	mut radix := 10
	mut seen_radix := false
	mut seen_exactness := false
	for pos + 1 < end && text[pos] == `#` {
		prefix := ascii_lower(text[pos + 1])
		match prefix {
			`b`, `o`, `d`, `x` {
				if seen_radix {
					return false
				}
				seen_radix = true
				radix = match prefix {
					`b` { 2 }
					`o` { 8 }
					`x` { 16 }
					else { 10 }
				}
			}
			`e`, `i` {
				if seen_exactness {
					return false
				}
				seen_exactness = true
			}
			else {
				return false
			}
		}
		pos += 2
	}
	if pos == end {
		return false
	}
	// The sign distinguishes a pure imaginary number (+2i) from the invalid
	// bare spelling 2i. Parse its magnitude only once, just like a real number.
	has_sign := text[pos] in [`+`, `-`]
	if has_sign && pos + 2 == end && ascii_lower(text[pos + 1]) == `i` {
		return true
	}
	mut n := NumberScanner{
		text:  text
		radix: radix
		end:   end
		pos:   if has_sign { pos + 1 } else { pos }
	}
	// The first sign was classified above; only later polar components need
	// real() to check for another optional sign.
	if !has_sign && n.pos + 5 <= end && (matches_ascii_name(text, n.pos, n.pos + 5, 'inf.0') || matches_ascii_name(text, n.pos, n.pos + 5, 'nan.0')) {
		return false
	}
	if !n.unsigned_real() {
		return false
	}
	if n.done() {
		return true
	}
	if has_sign && n.take(`i`) {
		return n.done()
	}
	if n.take(`@`) {
		return n.real() && n.done()
	}
	if n.take(`+`) || n.take(`-`) {
		if n.pos + 1 == n.end && n.take(`i`) {
			return n.done()
		}
		return n.unsigned_real() && n.take(`i`) && n.done()
	}
	return false
}

fn (n &NumberScanner) done() bool {
	return n.pos == n.end
}

fn (mut n NumberScanner) take(c u8) bool {
	if n.pos < n.end && (n.text[n.pos] == c || (c == `i` && n.text[n.pos] == `I`)) {
		n.pos++
		return true
	}
	return false
}

fn (mut n NumberScanner) real() bool {
	if !n.take(`+`) {
		n.take(`-`)
	}
	return n.unsigned_real()
}

fn (mut n NumberScanner) digits() bool {
	start := n.pos
	for n.pos < n.end {
		c := ascii_lower(n.text[n.pos])
		value := if c >= `0` && c <= `9` {
			int(c - `0`)
		} else if c >= `a` && c <= `f` {
			int(c - `a`) + 10
		} else {
			16
		}
		if value >= n.radix {
			break
		}
		n.pos++
	}
	return n.pos > start
}

fn (mut n NumberScanner) hashes() bool {
	start := n.pos
	for n.take(`#`) {
	}
	return n.pos > start
}

fn (mut n NumberScanner) unsigned_real() bool {
	if n.radix == 10 && n.pos + 5 <= n.end {
		if matches_ascii_name(n.text, n.pos, n.pos + 5, 'inf.0') || matches_ascii_name(n.text, n.pos, n.pos + 5, 'nan.0') {
			n.pos += 5
			return true
		}
	}
	if n.radix == 10 && n.take(`.`) {
		if !n.digits() {
			return false
		}
		n.hashes()
		return n.suffix()
	}
	if !n.digits() {
		return false
	}
	had_hashes := n.hashes()
	if n.take(`/`) {
		if !n.digits() {
			return false
		}
		n.hashes()
		return true
	}
	if n.radix != 10 {
		return true
	}
	if n.take(`.`) {
		// Unknown digits may only be followed by more unknown digits.
		if !had_hashes {
			n.digits()
		}
		n.hashes()
	}
	return n.suffix()
}

fn (mut n NumberScanner) suffix() bool {
	if n.pos < n.end && ascii_lower(n.text[n.pos]) in [`e`, `s`, `f`, `d`, `l`] {
		n.pos++
		if !n.take(`+`) {
			n.take(`-`)
		}
		start := n.pos
		for n.pos < n.end && n.text[n.pos] >= `0` && n.text[n.pos] <= `9` {
			n.pos++
		}
		return n.pos > start
	}
	return true
}

// Numeric literal validation for a span already covered by a validated source.
// No conversion, copied substring or additional UTF8/source scan is performed.
pub fn number_spelling(source string, start int, end int) bool {
	return start >= 0 && end > start && end <= source.len && is_number(source, start, end)
}
