module lexer

// AltToken uses Scheme's token vocabulary, with separate flags for brackets
// and infix operators. Offsets always refer to the original source.
pub struct AltToken {
pub:
	span     TokenSpan
	bracket  bool
	brace    bool
	operator bool
}

pub fn (t AltToken) text(source string) string {
	if t.bracket || t.brace { return single_byte_spelling(source[t.span.start]) }
	return t.span.text(source)
}

// This scanner never adds branches to the ordinary Scheme scanner.
pub struct AltScanner {
mut:
	scanner          Scanner
	operand          bool = true
	groups           int
	bytevector_depth int
	// Parenthesis depth outside each block. At a block's own level, newlines
	// begin statements; inside its calls/parentheses they remain whitespace.
	block_groups []int
}

pub fn new_alt_scanner(source string, options ScannerOptions) !AltScanner {
	return AltScanner{ scanner: new_scanner(source, options)! }
}

pub fn (mut a AltScanner) next() !AltToken {
	token := a.scan()!
	if token.brace {
		if token.span.kind == .lparen {
			a.block_groups << a.groups
			a.groups = 0
		} else if a.block_groups.len > 0 {
			a.groups = a.block_groups.pop()
		}
	} else {
		match token.span.kind {
			.lparen, .vector_start, .bytevector_start {
				a.groups++
				if token.span.kind == .bytevector_start || a.bytevector_depth > 0 {
					a.bytevector_depth++
				}
			}
			.rparen {
				if a.groups > 0 { a.groups-- }
				if a.bytevector_depth > 0 { a.bytevector_depth-- }
			}
			else {}
		}
	}
	a.operand = token.operator || token.span.kind in [.lparen, .vector_start, .bytevector_start,
		.datum_comment, .keyword_prefix, .label_definition, .quote, .quasiquote, .unquote,
		.unquote_splicing, .syntax_quote, .syntax_quasiquote, .syntax_unquote,
		.syntax_unquote_splicing, .dot]
	return token
}

fn (mut a AltScanner) scan() !AltToken {
	previous_end := a.scanner.pos
	if a.scanner.skip_plain_atmosphere() { a.scanner.skip_atmosphere()! }
	a.scanner.flags = if a.scanner.no_fold { token_preserve_case } else { u8(0) }
	start := a.scanner.pos
	if a.groups == 0 {
		for i := previous_end; i < start; i++ {
			if line_ending_width(a.scanner.source, i) > 0 {
				a.operand = true
				break
			}
		}
	}
	line := a.scanner.line
	column := a.scanner.column
	if a.scanner.at_end() { return AltToken{ span: a.scanner.token(.eof, start, line, column) } }
	source := a.scanner.source
	c := source[start]
	if (c == `|` && (start + 1 >= source.len || source[start + 1] != `|`)) || (c == `#` && start + 1 < source.len && source[start + 1] in [
		`;`,
		`:`,
		`u`,
		`U`,
		`v`,
		`V`,
		`0`,
		`1`,
		`2`,
		`3`,
		`4`,
		`5`,
		`6`,
		`7`,
		`8`,
		`9`,
	]) {
		return AltToken{ span: a.scanner.next()! }
	}
	if c in [`[`, `]`] {
		a.scanner.skip_bytes(1)
		return AltToken{ span: a.scanner.token(if c == `[` { .lparen } else { .rparen }, start, line, column), bracket: true }
	}
	if c in [`{`, `}`] {
		a.scanner.skip_bytes(1)
		return AltToken{ span: a.scanner.token(if c == `{` { .lparen } else { .rparen }, start, line, column), brace: true }
	}
	if c in [`(`, `)`, `'`, 0x60, `,`, `"`] || (c == `#` && start + 1 < source.len && source[start + 1] in [
		`(`,
		`'`,
		0x60,
		`,`,
		`t`,
		`T`,
		`f`,
		`F`,
	]) {
		return AltToken{ span: a.scanner.next()! }
	}
	if c == `#` && start + 1 < source.len && source[start + 1] == `\\` {
		// Bound the existing character validator at alt punctuation, retaining
		// the first scalar even when it is itself a comma or bracket.
		mut end := start + 2
		if end < source.len {
			b := source[end]
			end += if b < 0x80 {
				1
			} else if b < 0xe0 {
				2
			} else if b < 0xf0 {
				3
			} else {
				4
			}
			for end < source.len && !alt_boundary(source[end]) && !source_boundary(source, end) && !alt_operator_at(source, end) {
				end++
			}
		}
		view := unsafe { (&char(source.str)).vstring_literal_with_len(end) }
		mut character := Scanner{ source: view, pos: start, line: line, column: column, no_fold: a.scanner.no_fold }
		character.scan_character(start, line, column)!
		a.scanner.pos = character.pos
		a.scanner.line = character.line
		a.scanner.column = character.column
		return AltToken{ span: a.scanner.token(.character, start, line, column) }
	}
	if (c >= `0` && c <= `9`) || c in [`.`, `#`] || ((a.operand || a.bytevector_depth > 0) && c in [
		`+`,
		`-`,
	] && start + 1 < source.len && ((source[start + 1] >= `0` && source[start + 1] <= `9`) || source[start + 1] in [
		`.`,
		`i`,
		`I`,
		`n`,
		`N`,
	])) {
		end := alt_number_end(source, start, a.bytevector_depth > 0)
		if end > start && (end == source.len || alt_boundary(source[end]) || source_boundary(source, end) || alt_operator_at(source, end)) {
			a.scanner.skip_bytes(end - start)
			return AltToken{ span: a.scanner.token(.number, start, line, column) }
		}
	}
	if alt_operator_at(source, start) {
		if c == `=` && start + 1 < source.len && source[start + 1] == `>` {
			a.scanner.skip_bytes(2)
			return AltToken{ span: a.scanner.token(.identifier, start, line, column) }
		}
		mut count := 1
		if start + 1 < source.len && ((c in [`:`, `<`, `>`, `=`, `!`] && source[start + 1] == `=`) || (c in [
			`&`,
			`|`,
		] && source[start + 1] == c)) {
			count = 2
		}
		if c in [`&`, `|`] && count == 1 {
			return LexError{ offset: start, line: line, column: column, message: 'expected a doubled logical operator' }
		}
		a.scanner.skip_bytes(count)
		return AltToken{ span: a.scanner.token(.identifier, start, line, column), operator: true }
	}
	mut end := start
	for end < source.len && !alt_boundary(source[end]) && !source_boundary(source, end) {
		if source[end] == `\\` && end + 1 < source.len && source[end + 1] in [`x`, `X`] {
			end += 2
			for end < source.len && source[end] != `;` { end++ }
			if end < source.len { end++ }
			continue
		}
		// Preserve Scheme hyphens, -> names and suffix !. Other operators
		// delimit identifiers, permitting a+b and a*b without spaces.
		if alt_operator_at(source, end) && !alt_name_punctuation(source, start, end) { break }
		end++
	}
	mut kind := TokenKind.identifier
	mut valid := end > start && is_initial(c)
	for i := start + 1; i < end && valid; i++ { valid = is_subsequent(source[i]) }
	if end - start == 1 && c == `.` {
		kind = .dot
		valid = true
	} else if end - start == 3 && source[start] == `.` && source[start + 1] == `.` && source[start + 2] == `.` {
		valid = true
	}
	if !valid && end > start && (c >= 128 || c in [`\\`, `.`] || is_initial(c)) {
		view := unsafe { (&char(source.str)).vstring_literal_with_len(end) }
		mut extended := Scanner{ source: view, pos: start, line: line, column: column, no_fold: a.scanner.no_fold, flags: a.scanner.flags }
		span := extended.extended_identifier(start, line, column)!
		a.scanner.pos = extended.pos
		a.scanner.column = extended.column
		a.scanner.flags = extended.flags
		return AltToken{ span: span }
	}
	if !valid {
		if end == start { end++ }
		return LexError{ offset: start, line: line, column: column, message: 'invalid alt token `${spelling_view(source, start, end)}`' }
	}
	a.scanner.skip_bytes(end - start)
	return AltToken{ span: a.scanner.token(kind, start, line, column) }
}

fn alt_boundary(c u8) bool {
	return is_delimiter(c) || c in [`[`, `]`, `{`, `}`, `,`, `'`, 0x60]
}

fn alt_operator(c u8) bool {
	return c in [`+`, `-`, `*`, `/`, `%`, `<`, `>`, `=`, `!`, `&`, `|`]
}

fn alt_operator_at(source string, at int) bool {
	return alt_operator(source[at]) || (source[at] == `:` && at + 1 < source.len && source[at + 1] == `=`)
}

fn alt_name_punctuation(source string, start int, at int) bool {
	if at == start { return false }
	c := source[at]
	if c == `-` || (c == `>` && source[at - 1] == `-`) { return true }
	if c == `!` && (at + 1 == source.len || source[at + 1] != `=`) { return true }
	if c in [`<`, `>`, `=`] {
		if at + 1 < source.len && source[at + 1] == `?` { return true }
		if at + 2 < source.len && source[at + 1] == `=` && source[at + 2] == `?` { return true }
	}
	// These standard names would otherwise conflict with arithmetic tokens.
	if c == `*` && ((at - start == 3 && matches_ascii_name(source, start, at, 'let'))
		|| (at - start == 6 && matches_ascii_name(source, start, at, 'letrec'))) {
		return true
	}
	if c == `/` && at - start == 4 && matches_ascii_name(source, start, at, 'call') {
		end := at + 3
		return end <= source.len && matches_ascii_name(source, at + 1, end, 'cc')
			&& (end == source.len || alt_boundary(source[end]) || extended_source_boundary(source, end))
	}
	return false
}

// Probe at most two real components using the existing numeric grammar. A long
// chain such as 1+2+3 must not rescan its remaining suffix at every token.
fn alt_number_end(source string, start int, literal bool) int {
	mut pos := start
	mut radix := 10
	mut seen_radix := false
	mut seen_exactness := false
	for pos + 1 < source.len && source[pos] == `#` {
		prefix := ascii_lower(source[pos + 1])
		match prefix {
			`b`, `o`, `d`, `x` {
				if seen_radix { return start }
				seen_radix = true
				radix = match prefix {
					`b` { 2 }
					`o` { 8 }
					`x` { 16 }
					else { 10 }
				}
			}
			`e`, `i` {
				if seen_exactness { return start }
				seen_exactness = true
			}
			else { return start }
		}
		pos += 2
	}
	mut n := NumberScanner{ text: source, radix: radix, pos: pos, end: source.len }
	has_sign := n.take(`+`) || n.take(`-`)
	if has_sign && alt_unit_imaginary(source, n.pos) { return n.pos + 1 }
	if !n.unsigned_real() { return start }
	real_end := n.pos
	if has_sign && n.take(`i`) { return n.pos }
	if n.take(`@`) {
		if n.real() { return n.pos }
		return start
	}
	if n.take(`+`) || n.take(`-`) {
		if alt_unit_imaginary(source, n.pos) { return n.pos + 1 }
		if n.unsigned_real() && n.take(`i`) { return n.pos }
	}
	// Real division is infix unless a # prefix explicitly introduces a
	// Scheme number. Complex fractional components remain one number.
	if !literal && source[start] != `#` {
		for i := pos; i < real_end; i++ { if source[i] == `/` { return i } }
	}
	return real_end
}

pub fn (a &AltScanner) token_flags() u8 { return a.scanner.token_flags() }

pub fn (a &AltScanner) fold_case() bool { return a.scanner.fold_case() }

fn alt_unit_imaginary(source string, pos int) bool {
	if pos >= source.len || ascii_lower(source[pos]) != `i` { return false }
	next := pos + 1
	return next == source.len || alt_boundary(source[next]) || source_boundary(source, next) || alt_operator_at(source, next)
}
