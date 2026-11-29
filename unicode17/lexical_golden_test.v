module unicode17

import strconv

// Golden classes generated independently from checksummed UnicodeData17 by
// tools/unicode/lexical_fixtures.py. Includes unassigned and surrogate slots.
fn test_lexical_scalar_classes_cover_all_unicode17_codepoints() {
	mut hash := u64(14695981039346656037)
	mut counts := [4]int{}
	for cp in 0 .. 0x110000 {
		ch := rune(cp)
		bits := u8(if identifier_initial(ch) { 1 } else { 0 }) | u8(if identifier_subsequent(ch) {
			2
		} else {
			0
		}) | u8(if whitespace(ch) { 4 } else { 0 }) | u8(if intraline_space(ch) { 8 } else { 0 })
		hash = (hash ^ u64(bits)) * u64(1099511628211)
		for bit in 0 .. 4 { if bits & (u8(1) << bit) != 0 { counts[bit]++ } }
	}
	golden := $embed_file('testdata/lexical17.txt').to_string().split_into_lines()
	assert hash == strconv.parse_uint(golden[0], 10, 64) or { panic(err.msg()) }
	for bit in 0 .. 4 {
		assert counts[bit] == golden[bit + 1].int()
	}
}
