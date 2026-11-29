module scheme

fn sequence_text(source string) string {
	mut vm := new()
	return write(vm.eval(source) or { panic('${source}: ${err}') }) or { panic(err) }
}

fn test_new_list_operations_copy_only_spines_and_retain_improper_tails() {
	for source, expected in {
		'(make-list 0)':                                                                                                                       '()'
		'(make-list 3 42)':                                                                                                                    '(42 42 42)'
		'(list-copy 42)':                                                                                                                      '42'
		'(list-copy (quote ()))':                                                                                                              '()'
		'(list-copy (quote (1 2 . 3)))':                                                                                                       '(1 2 . 3)'
		'(let ((x (list (cons 1 2) 3))) (let ((y (list-copy x)))
		  (list (eq? x y) (eq? (car x) (car y)) (begin (list-set! y 1 42) x) y)))': '(#f #t ((1 . 2) 3) ((1 . 2) 42))'
		'(let ((x (cons 1 2))) (let ((y (make-list 2 x))) (list (eq? (car y) x) (eq? (car y) (cadr y)))))':                                    '(#t #t)'
		'(let ((x (list-copy (quote (1 2 3))))) (list-set! x 1 42) x)':                                                                        '(1 42 3)'
	} {
		assert sequence_text(source) == expected, source
	}
	mut vm := new()
	for source in ['(make-list -1)', '(make-list 1.0)', '(make-list 9223372036854775807)',
		'(list-set! (list 1) 1 2)', '(list-set! (quote (1 2)) 0 3)',
		'(list-set! (cons 0 (quote (1 2))) 1 3)', '(let ((x (list 1))) (set-cdr! x x) (list-copy x))'] {
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err is EvalError
		}
	}
}

fn test_vector_range_copy_append_fill_and_conversion_are_fresh_and_shallow() {
	for source, expected in {
		'(vector-copy #(1 2 3) 1)':                                                                                      '#(2 3)'
		'(vector-copy #(1 2 3) 1 2)':                                                                                    '#(2)'
		'(vector-copy #(1 2 3) 3 3)':                                                                                    '#()'
		'(vector-append)':                                                                                               '#()'
		'(vector-append #(1 2) #() #(3))':                                                                               '#(1 2 3)'
		'(vector->list #(1 2 3) 1 2)':                                                                                   '(2)'
		'(let ((x (vector 1 2 3 4))) (vector-fill! x 42 1 3) x)':                                                        '#(1 42 42 4)'
		'(let ((x (vector 1 2 3 4 5))) (vector-copy! x 1 x 0 4) x)':                                                     '#(1 1 2 3 4)'
		'(let ((x (vector 1 2 3 4 5))) (vector-copy! x 0 x 1 5) x)':                                                     '#(2 3 4 5 5)'
		'(let ((x (vector 0 0 0))) (vector-copy! x 1 #(20 22)) x)':                                                      '#(0 20 22)'
		'(let ((x (cons 1 2))) (let ((a (vector x)))
		  (let ((b (vector-copy a))) (vector-set! b 0 42) (list a b))))': '(#((1 . 2)) #(42))'
	} {
		assert sequence_text(source) == expected, source
	}
	assert sequence_text('(let ((a (vector (cons 1 2))))
		(let ((b (vector-copy a))) (eq? (vector-ref a 0) (vector-ref b 0))))') == '#t'
	assert sequence_text('(let ((a (vector 1))) (let ((b (vector-append a)))
		(vector-set! b 0 42) (list a b)))') == '(#(1) #(42))'
}

fn test_string_ranges_count_unicode_characters_and_copies_own_their_buffers() {
	for source, expected in {
		'(string-copy "aλ😀z" 1 3)':                                                              '"λ😀"'
		'(string-copy "aλ😀z" 2)':                                                                '"😀z"'
		'(string-copy "aλ😀z" 4 4)':                                                              '""'
		'(string->list "aλ😀z" 1 3)':                                                             r'(#\λ #\😀)'
		'(string->vector "aλ😀z" 1 3)':                                                           r'#(#\λ #\😀)'
		'(vector->string (string->vector "aλ😀z") 1 3)':                                          '"λ😀"'
		r'(let ((s (string-copy "abcd" 1 3))) (string-set! s 0 #\x) s)':                          '"xc"'
		r'(let ((s (string-copy "aλ😀z"))) (string-fill! s #\x 1 3) (list s (string-length s)))': '("axxz" 4)'
		r'(let ((s (string-copy "abcd"))) (string-fill! s #\😀 1 3) (list s (string-length s)))': '("a😀😀d" 4)'
		r'(let ((s (string-copy "aλ😀z"))) (string-fill! s #\é 1 3) (list s (string-length s)))': '("aééz" 4)'
	} {
		assert sequence_text(source) == expected, source
	}
	assert sequence_text(r'(let ((a (string-copy "abcdef")))
		(let ((b (string-copy a 1 3))) (string-set! b 0 #\x) (string-set! a 2 #\z) (list a b)))') == '("abzdef" "xc")'
}

fn test_string_copy_into_handles_overlap_in_both_directions_and_changing_byte_widths() {
	for source, expected in {
		'(let ((s (string-copy "12345"))) (string-copy! s 1 s 0 4) s)':                          '"11234"'
		'(let ((s (string-copy "12345"))) (string-copy! s 0 s 1 5) s)':                          '"23455"'
		'(let ((s (string-copy "aλ😀z"))) (string-copy! s 1 s 0 3) (list s (string-length s)))': '("aaλ😀" 4)'
		'(let ((s (string-copy "aλ😀z"))) (string-copy! s 0 s 1 4) (list s (string-length s)))': '("λ😀zz" 4)'
		'(let ((s (string-copy "aλ😀z"))) (string-copy! s 1 "xy") (list s (string-length s)))':  '("axyz" 4)'
		'(let ((s (string-copy "abcd"))) (string-copy! s 1 "λ😀") (list s (string-length s)))':  '("aλ😀d" 4)'
		'(let ((s (string-copy "λxλx"))) (string-copy! s 1 s 0 2) s)':                           '"λλxx"'
		'(let ((s (string-copy "abc"))) (string-copy! s 3 "λ😀" 2 2) s)':                        '"abc"'
	} {
		assert sequence_text(source) == expected, source
	}
}

fn test_new_equality_predicates_and_variadic_character_string_comparisons_validate_all_inputs() {
	for source, expected in {
		'(boolean=? #t #t #t)':                                '#t'
		'(boolean=? #f #f)':                                   '#t'
		'(boolean=? #t #f #t)':                                '#f'
		'(symbol=? (quote a) (string->symbol "a") (quote a))': '#t'
		'(symbol=? (quote a) (quote b))':                      '#f'
		'(string<? "a" "b" "c")':                              '#t'
		'(string<? "b" "a" "c")':                              '#f'
		'(string-ci=? "ABC" "abc" "AbC")':                     '#t'
		r'(char<=? #\a #\b #\b #\z)':                          '#t'
		r'(char-ci=? #\A #\a #\A)':                            '#t'
	} {
		assert sequence_text(source) == expected, source
	}
	mut vm := new()
	for source in ['(boolean=?)', '(symbol=? (quote a))', '(boolean=? #t #f 1)',
		'(symbol=? (quote a) (quote b) 1)', '(string<? "b" "a" 1)', r'(char<? #\b #\a 1)'] {
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err is EvalError
		}
	}
}

fn test_sequence_ranges_mutability_types_and_arities_reject_bad_inputs_without_mutation() {
	mut vm := new()
	for source in ['(vector-copy 1)', '(vector-copy #(1 2) -1)', '(vector-copy #(1 2) 2 1)',
		'(vector-copy #(1 2) 0 3)', '(vector-copy #(1) 0 1 2)', '(vector-copy! #(1) 0 #(2))',
		'(vector-copy! (vector 1) 1 #(2))', '(vector-copy! (vector 1) -1 #())',
		'(vector-fill! #(1) 2 0 0)', '(vector-append #(1) 2)', '(vector->list #(1) 0 2)',
		'(vector->string #(1))', '(string->vector 1)', '(string-copy "ab" 0 3)',
		'(string-copy "ab" 2 1)', '(string-copy "ab" 0.0)', '(string-copy! "ab" 0 "cd")',
		'(string-copy! (string-copy "ab") 1 "λ😀")', r'(string-fill! (string-copy "ab") #\x 1 3)',
		r'(string-fill! "" #\x 0 0)'] {
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err is EvalError, '${source}: ${err}'
		}
		assert vm.active.len == 0
		assert vm.eval('42') or { panic(err) }.as_integer() or { panic(err) } == 42
	}
	vm.eval('(define s (string-copy "aλ😀z")) (define v (vector 1 2 3))') or { panic(err) }
	if _ := vm.eval('(string-copy! s 3 "ab")') {
		assert false
	}
	if _ := vm.eval('(vector-copy! v 2 #(4 5))') {
		assert false
	}
	assert write(vm.eval('(list s v)') or { panic(err) }) or { panic(err) } == '("aλ😀z" #(1 2 3))'
}

fn test_every_valid_self_copy_range_matches_an_independent_character_snapshot() {
	mut vm := new()
	length := vm.lookup('string-length') or { panic(err) }
	for source in ['abcd', 'aλ😀z', 'λxλx', '😀abλz'] {
		original := source.runes()
		for start in 0 .. original.len + 1 {
			for end in start .. original.len + 1 {
				count := end - start
				for at in 0 .. original.len - count + 1 {
					mut expected := original.clone()
					for i in 0 .. count { expected[at + i] = original[start + i] }
					actual := vm.eval('(let ((s (string-copy "${source}")))
					  (string-copy! s ${at} s ${start} ${end}) s)') or { panic(err) }
					assert actual.as_string() or { panic(err) } == expected.string(), '${source} ${at} ${start} ${end}'
					assert vm.call(length, [actual]) or { panic(err) }.as_integer() or { panic(err) } == original.len
				}
			}
		}
	}
}

fn test_every_valid_vector_self_copy_range_matches_a_snapshot_and_embedded_nuls_are_preserved() {
	mut vm := new()
	original := [0, 1, 2, 3, 4]
	for start in 0 .. original.len + 1 {
		for end in start .. original.len + 1 {
			count := end - start
			for at in 0 .. original.len - count + 1 {
				mut expected := original.clone()
				for i in 0 .. count { expected[at + i] = original[start + i] }
				actual := vm.eval('(let ((v (vector 0 1 2 3 4)))
				  (vector-copy! v ${at} v ${start} ${end}) v)') or { panic(err) }.vector_items() or { panic(err) }
				for i, value in actual {
					assert value.as_integer() or { panic(err) } == expected[i]
				}
			}
		}
	}
	vm.define('s', string_value('a\x00λb')) or { panic(err) }
	actual := vm.eval('(string-copy s 1 3)') or { panic(err) }
	assert actual.as_string() or { panic(err) } == '\x00λ'
	actual2 := vm.eval('(string-copy! s 0 s 1 4) s') or { panic(err) }
	assert actual2.as_string() or { panic(err) } == '\x00λbb'
}

fn test_sequence_procedures_work_through_the_vile_frontend_and_host_calls() {
	mut vm := new()
	for source, expected in {
		'make-list(2,42)':                                    '(42 42)'
		'list-copy(list(1,2))':                               '(1 2)'
		'v:=[1,2,3]\nvector-copy!(v,1,v,0,2)\nv':             '#(1 1 2)'
		'vector-append([1,2],vector-copy([3,4],1))':          '#(1 2 4)'
		'vector->string(string->vector("aλ😀"),1)':           '"λ😀"'
		'boolean=?(#t,#t,#t)':                                '#t'
		'symbol=?(quote(a),quote(a))':                        '#t'
		's:=string-copy("aλ😀z")\nstring-copy!(s,1,"xy")\ns': '"axyz"'
	} {
		assert write(vm.eval_alt(source) or { panic('${source}: ${err}') }) or { panic(err) } == expected, source
	}
	copy := vm.lookup('vector-copy') or { panic(err) }
	assert write(vm.call(copy, [vector([integer(1), integer(42)]), integer(1)]) or { panic(err) }) or { panic(err) } == '#(42)'
}
