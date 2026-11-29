module scheme

fn data_text(source string) string {
	mut vm := new_with_options(Options{ max_steps: 10000000 }) or { panic(err) }
	value := vm.eval(source) or { panic('${source}: ${err}') }
	return write(value) or { panic(err) }
}

fn test_mutable_pairs_share_locations_and_constants_reject_writes() {
	for source, expected in {
		'(let ((x (cons 1 2))) (let ((y x)) (set-car! y 42) (list (car x) (eq? x y))))': '(42 #t)'
		"(let ((x (list 'a 'b))) (set-cdr! x (list 'c 'd)) x)":                          '(a c d)'
		"(append '(1 2) '(3) 4)":                                                        '(1 2 3 . 4)'
		"(let ((tail (list 3 4))) (eq? (cddr (append '(1 2) tail)) tail))":              '#t'
		"(reverse '(1 (2 3) 4))":                                                        '(4 (2 3) 1)'
		"(list-tail '(1 2 . 3) 2)":                                                      '3'
		"(list-tail 'end 0)":                                                            'end'
		"(list-ref '(7 8 9) 1)":                                                         '8'
		"(caar '((42)))":                                                                '42'
		"(cadr '(1 42 3))":                                                              '42'
		"(cdar '((1 . 42)))":                                                            '42'
		"(caddr '(1 2 42 4))":                                                           '42'
		"(cadddr '(1 2 3 42))":                                                          '42'
		"(memq 'b '(a b c))":                                                            '(b c)'
		"(memv 2 '(1 2 3))":                                                             '(2 3)'
		"(member '(b) '((a) (b) (c)))":                                                  '((b) (c))'
		"(memq 'x '(a b c))":                                                            '#f'
		"(assq 'b '((a . 1) (b . 42)))":                                                 '(b . 42)'
		"(assv 2 '((1 . a) (2 . b)))":                                                   '(2 . b)'
		"(assoc '(b) '(((a) . 1) ((b) . 42)))":                                          '((b) . 42)'
	} {
		assert data_text(source) == expected, source
	}
	for source in ["(set-car! '(1 2) 0)", "(set-cdr! (cdr '(1 2)) '())",
		"(set-car! (vector-ref '#((1 2)) 0) 0)"] {
		mut vm := new()
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err is EvalError, source
		}
	}
	assert sizeof(Value) == 16
	assert sizeof(Kind) == 1
}

fn test_mutable_vectors_conversions_and_literal_protection() {
	for source, expected in {
		'(let ((v (vector 1 2 3))) (vector-set! v 1 42) v)':                                            '#(1 42 3)'
		"(let ((v (make-vector 3 'a))) (vector-fill! v 'b) (vector->list v))":                          '(b b b)'
		"(let ((v (list->vector '(1 2 3)))) (vector-set! v 0 42) v)":                                   '#(42 2 3)'
		'(let ((v (vector 1 2))) (let ((copy (vector->list v))) (set-car! copy 99) (vector-ref v 0)))': '1'
		"(let ((xs (vector->list '#(1 2)))) (set-car! xs 42) xs)":                                      '(42 2)'
	} {
		assert data_text(source) == expected, source
	}
	for source in ["(vector-set! '#(1 2) 0 99)", "(vector-fill! '#(1 2) 0)",
		'(vector-set! (vector 1) 1 0)', '(vector-set! (vector 1) -1 0)'] {
		mut vm := new()
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err is EvalError, source
		}
	}
}

fn test_strings_are_mutable_by_character_and_preserve_owned_copies() {
	for source, expected in {
		r'(make-string 3 #\x)':                                                                                    '"xxx"'
		r'(string #\a #\λ #\😀)':                                                                                  '"aλ😀"'
		r'(string-ref "aλ😀" 1)':                                                                                  r'#\λ'
		'(substring "aλ😀z" 1 3)':                                                                                 '"λ😀"'
		r'(let ((s (string-copy "abc"))) (string-set! s 1 #\λ) (list s (string-length s) (string-ref s 2)))':      r'("aλc" 3 #\c)'
		r'(let ((s (string-copy "λ😀"))) (string-set! s 0 #\x) (string-set! s 1 #\y) (list s (string-length s)))': '("xy" 2)'
		r'(let ((s (make-string 2 #\x))) (string-fill! s #\😀) (list s (string-length s)))':                       '("😀😀" 2)'
		r'(list->string (list #\a #\λ #\😀))':                                                                     '"aλ😀"'
		'(string->list "λ😀")':                                                                                    r'(#\λ #\😀)'
		'(string)':                                                                                                '""'
		'(substring "a" 1 1)':                                                                                     '""'
		'(symbol->string (string->symbol "MiXeD words"))':                                                         '"MiXeD words"'
		'(eq? \'mixed (string->symbol "MiXeD"))':                                                                  '#f'
		"(eq? 'mixed (string->symbol (symbol->string 'MIXED)))":                                                   '#t'
		r'(let ((a (string-copy "abc"))) (let ((b (string-copy a))) (string-set! a 0 #\z) (list a b)))':           '("zbc" "abc")'
	} {
		assert data_text(source) == expected, source
	}
	for source in [r'(string-set! "abc" 0 #\x)', r"(string-fill! (symbol->string 'abc) #\x)",
		r'(string-set! (string-copy "abc") 3 #\x)', r'(string-set! (string-copy "") 0 #\x)',
		'(substring "abc" 2 1)', '(substring "λ" 0 2)', '(string-ref "λ" -1)', '(string-ref "λ" 1)',
		r'(make-string -1 #\a)', r'(make-string 9223372036854775807 #\😀)'] {
		mut vm := new()
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err is EvalError, source
		}
	}
}

fn test_character_and_string_relations_unicode_and_case() {
	for source, expected in {
		'(string=? "same" (string-copy "same"))': '#t'
		'(string-ci=? "λAbC" "ΛaBc")':            '#t'
		'(string<? "ab" "abc")':                  '#t'
		'(string>? "abc" "ab")':                  '#t'
		'(string<=? "same" "same")':              '#t'
		'(string>=? "same" "same")':              '#t'
		'(string-ci<? "AB" "abc")':               '#t'
		'(string-ci>? "Z" "a")':                  '#t'
		'(string-ci<=? "A" "a")':                 '#t'
		'(string-ci>=? "A" "a")':                 '#t'
		r'(char=? #\a #\a)':                      '#t'
		r'(char-ci=? #\λ #\Λ)':                   '#t'
		r'(char<? #\a #\b)':                      '#t'
		r'(char>? #\b #\a)':                      '#t'
		r'(char<=? #\a #\a)':                     '#t'
		r'(char>=? #\a #\a)':                     '#t'
		r'(char-ci<? #\A #\b)':                   '#t'
		r'(char-ci>? #\B #\a)':                   '#t'
		r'(char-ci<=? #\A #\a)':                  '#t'
		r'(char-ci>=? #\A #\a)':                  '#t'
		r'(char-alphabetic? #\λ)':                '#t'
		r'(char-numeric? #\8)':                   '#t'
		r'(char-whitespace? #\newline)':          '#t'
		r'(char-upper-case? #\Λ)':                '#t'
		r'(char-lower-case? #\λ)':                '#t'
		r'(char-upcase #\λ)':                     r'#\Λ'
		r'(char-downcase #\Λ)':                   r'#\λ'
		r'(integer->char (char->integer #\😀))':  r'#\😀'
	} {
		assert data_text(source) == expected, source
	}
}

fn test_mutable_cycles_terminate_in_list_predicates_equality_and_printing() {
	for source, expected in {
		'(let ((x (list 1 2))) (set-cdr! (cdr x) x) (list? x))':                                                '#f'
		'(let ((a (cons 1 0)) (b (cons 1 0))) (set-cdr! a a) (set-cdr! b b) (equal? a b))':                     '#t'
		'(let ((a (cons 1 0)) (b (cons 2 0))) (set-cdr! a a) (set-cdr! b b) (equal? a b))':                     '#f'
		'(let ((a (make-vector 1)) (b (make-vector 1))) (vector-set! a 0 a) (vector-set! b 0 b) (equal? a b))': '#t'
		'(let ((a (list 1)) (b (list 1 1))) (set-cdr! a a) (set-cdr! (cdr b) b) (equal? a b))':                 '#t'
		'(let ((a (list 1 1)) (b (list 1 1 1))) (set-cdr! (cdr a) a) (set-cdr! (cddr b) b) (equal? a b))':      '#t'
		'(let ((tail (list 2 3))) (list tail tail))':                                                           '((2 3) (2 3))'
	} {
		assert data_text(source) == expected, source
	}
	mut vm := new()
	for source in ['(let ((a (list 1))) (set-cdr! a a) a)',
		'(let ((a (make-vector 1))) (vector-set! a 0 a) a)', '(let ((a (cons 1 0))) (set-car! a a) a)'] {
		value := vm.eval(source) or { panic(err) }
		if _ := write_simple(value) {
			assert false, source
		} else {
			assert err is EvalError, source
		}
	}
	for source in ['(let ((a (list 1))) (set-cdr! a a) (length a))',
		'(let ((a (list 1))) (set-cdr! a a) (reverse a))',
		'(let ((a (list 1))) (set-cdr! a a) (list->vector a))'] {
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err is EvalError, source
		}
	}
}

fn test_random_unicode_character_replacement_preserves_length_and_host_ownership() {
	mut vm := new()
	setter := vm.lookup('string-set!') or { panic(err) }
	getter := vm.lookup('string-ref') or { panic(err) }
	length := vm.lookup('string-length') or { panic(err) }
	mut expected := [rune(`a`)].repeat(24)
	value := string_value(expected.map(it.str()).join(''))
	before := value.as_string() or { panic(err) }
	choices := [`a`, `λ`, `😀`, `\0`, `Z`, `é`]
	mut seed := u32(0x52465335)
	for _ in 0 .. 500 {
		seed = seed * 1664525 + 1013904223
		index := int(seed % 24)
		seed = seed * 1664525 + 1013904223
		ch := choices[int(seed % u32(choices.len))]
		vm.call(setter, [value, integer(index), character(ch) or { panic(err) }]) or { panic(err) }
		expected[index] = ch
		assert value.as_string() or { panic(err) } == expected.map(it.str()).join('')
		assert vm.call(length, [value]) or { panic(err) }.as_integer() or { panic(err) } == 24
		assert vm.call(getter, [value, integer(index)]) or { panic(err) }.as_character() or { panic(err) } == ch
	}
	gc_collect()
	assert before == 'a'.repeat(24)
}

fn test_every_standard_composed_pair_accessor() {
	mut vm := new()
	for depth in 2 .. 5 {
		for mask in 0 .. (1 << depth) {
			mut name := 'c'
			mut argument := integer(42)
			for bit in 0 .. depth {
				if mask & (1 << bit) == 0 {
					name += 'a'
					argument = cons(argument, nil_value())
				} else {
					name += 'd'
					argument = cons(integer(0), argument)
				}
			}
			name += 'r'
			accessor := vm.lookup(name) or { panic(err) }
			assert vm.call(accessor, [argument]) or { panic(err) }.as_integer() or { panic(err) } == 42, name
		}
	}
}
