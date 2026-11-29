module reader

fn for_written(source string) string {
	doc := read_alt(source) or { panic('${source}: ${err.msg()}') }
	assert doc.forms.len == 1
	return doc.arena.write(doc.forms[0]) or { panic(err.msg()) }
}

fn test_for_header_lowers_to_scoped_initialization_and_existing_do() {
	assert for_written('for(i:=0,i<3,i=i+1){use(i)}') == '(let () (begin (define i 0) (do ((() (set! i (+ i 1)))) ((if (< i 3) (or) (and))) (let () (begin (use i))))))'
	assert for_written('for({},#f,{}){}') == '(let () (begin (begin) (do ((() (begin))) ((if #f (or) (and))) (let () (begin)))))'
	assert for_written('FOR(i:=0,i<1,i=i+1){}') == for_written('for(i:=0,i<1,i=i+1){}')
	assert for_written('for(1,2,3 . ()){}') == for_written('for(1,2,3){}')
}

fn test_for_remains_an_ordinary_identifier_without_a_following_body() {
	for source, expected in {
		'for':               '(vile:statement for)'
		'for+1':             '(+ for 1)'
		'for - 1':           '(- for 1)'
		'for(x)':            '(for x)'
		'for(x,y,z)':        '(for x y z)'
		'for(x . rest)':     '(for x . rest)'
		'for(x):=x':         '(define (for x) x)'
		'for(x,y,z):=x+y+z': '(define (for x y z) (+ (+ x y) z))'
		'for:=fn(x){x}':     '(define for (lambda (x) (begin (vile:statement x))))'
		'quote(for(1,2,3))': '(quote (for 1 2 3))'
		'fn(for){for(42)}':  '(lambda (for) (begin (for 42)))'
	} {
		assert for_written(source) == expected, source
	}
	doc := read_alt('for\n(x)') or { panic(err.msg()) }
	assert doc.forms.len == 2
}

fn test_for_header_comments_line_breaks_and_case_directives() {
	assert for_written('for( #;ignored i:=0, #| nested #| comment |# |# i<3,\n i=i+1 #;discarded)\n{use(i)}') == for_written('for(i:=0,i<3,i=i+1){use(i)}')
	assert for_written('#!no-fold-case FOR(1,2,3)') == '#!no-fold-case (FOR 1 2 3)'
	assert for_written('#!no-fold-case for(i:=0,i<1,i=i+1){}') == '#!no-fold-case ' + for_written('for(i:=0,i<1,i=i+1){}')
}

fn test_for_headers_reject_bad_arity_dotted_tails_and_delimiters() {
	for source in ['for(){}', 'for(1){}', 'for(1,2){}', 'for(1,2,3,4){}', 'for(1,2,3 . tail){}',
		'for(1,2,3]{}', 'for(1 2,3){}'] {
		if _ := read_alt('\n  ' + source) {
			assert false, source
		} else {
			assert err is ReadError
			if err is ReadError {
				assert !err.incomplete && err.line == 2, '${source}: ${err.msg()}'
			}
		}
	}
	for source in ['for(', 'for(1,', 'for(1,2,', 'for(1,2,3){'] {
		if _ := read_alt(source) {
			assert false, source
		} else {
			assert err is ReadError
			if err is ReadError {
				assert err.incomplete, '${source}: ${err.msg()}'
			}
		}
	}
}

fn test_for_generated_height_tracks_each_header_argument_independently() {
	// Generated wrappers put these positions at different depths. A tall step
	// must not be mistaken for a tall condition and rejected three levels early.
	for position, overhead in [2, 5, 5, 5] {
		for excess in 0 .. 2 {
			deep := 'g('.repeat(max_depth - overhead + excess) + '0' + ')'.repeat(max_depth - overhead + excess)
			initial := if position == 0 { deep } else { '0' }
			condition := if position == 1 { deep } else { '#f' }
			step := if position == 2 { deep } else { '0' }
			body := if position == 3 { deep } else { '0' }
			source := 'for(${initial},${condition},${step}){${body}}'
			if _ := read_alt(source) {
				assert excess == 0, '${position}, ${excess}'
			} else {
				assert excess == 1, '${position}, ${excess}: ${err.msg()}'
				assert err is ReadError
				if err is ReadError {
					assert !err.incomplete
				}
			}
		}
	}
}
