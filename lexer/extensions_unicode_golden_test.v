module lexer

import strconv

fn test_official_unicode17_identifier_category_boundaries_through_scanner() {
	fixture := $embed_file('testdata/unicode17-category-boundaries.tsv').to_string()
	mut seen := 0
	for line in fixture.split_into_lines() {
		fields := line.split('\t')
		cp := strconv.parse_uint(fields[0], 16, 32) or { panic(err.msg()) }
		bits := fields[1].int()
		for initial in [true, false] {
			source := if initial { rune(cp).str() + 'q' } else { 'a' + rune(cp).str() + 'q' }
			mut s := new_scanner(source) or { panic(err.msg()) }
			accepted := if span := s.next() {
				span.kind == .identifier && span.start == 0 && span.end == source.len
			} else {
				false
			}
			assert accepted == (bits & (if initial { 1 } else { 2 }) != 0), 'U+${fields[0]},initial=${initial}'
			seen++
		}
	}
	assert seen > 3000
}
