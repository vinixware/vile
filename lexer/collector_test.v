module lexer

fn test_collector_capacity_hint_handles_short_streams_and_huge_scalar_tokens() {
	for count in [0, 1, 30, 31, 32, 33, 100, 10000] {
		source := 'word '.repeat(count) + ';' + 'comment '.repeat(10000)
		tokens := tokenize(source) or { panic(err) }
		assert tokens.len == count + 1
		for i in 0 .. count {
			assert tokens[i].kind == .identifier
			assert tokens[i].lexeme == 'word'
			assert tokens[i].start == i * 5
		}
		assert tokens.last().kind == .eof
		assert tokens.last().start == source.len
	}
	for source in ['a'.repeat(100000), '"' + 'x'.repeat(100000) + '"'] {
		tokens := tokenize(source) or { panic(err) }
		assert tokens.len == 2
		assert tokens.cap <= 4
		assert tokens[0].lexeme == source
	}
}

fn test_published_collector_array_slices_survive_later_growth() {
	mut tokens := tokenize('word '.repeat(10000)) or { panic(err) }
	assert !tokens.flags.has(.noslices)
	// Request a view explicitly; V otherwise clones a slice of a mutable array.
	saved := unsafe { tokens[30..40] }
	length := tokens.len
	for _ in 0 .. length * 2 { tokens << Token{ kind: .eof } }
	gc_collect()
	assert saved.len == 10
	for index, token in saved {
		assert token.kind == .identifier
		assert token.lexeme == 'word'
		assert token.start == (index + 30) * 5
	}
}
