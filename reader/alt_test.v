module reader

fn alt_written(source string) string {
	doc := read_alt(source) or { panic('${source}: ${err}') }
	assert doc.forms.len == 1, source
	assert doc.arena.source_text() == source
	return doc.arena.write(doc.forms[0]) or { panic(err) }
}

fn test_alt_conditional_infix_operator_is_one_application() {
	assert alt_written('x if foobar { + } else { - } y') == '((if foobar (let () (begin +)) (let () (begin -))) x y)'
	for source, expected in {
		'x if(foobar,+,-) y':                           '((if foobar + -) x y)'
		'x if (foobar) {+} else {-} (y)':               '((if foobar (let () (begin +)) (let () (begin -))) x y)'
		'x IF foobar {+} ELSE {-} [y]':                 '((if foobar (let () (begin +)) (let () (begin -))) x (vector y))'
		'1+2 if foobar {*} else {/} 3*4':               '((if foobar (let () (begin *)) (let () (begin /))) (+ 1 2) (* 3 4))'
		'10 if #t {-} else {+} 3 if #f {*} else {-} 2': '((if #f (let () (begin *)) (let () (begin -))) ((if #t (let () (begin -)) (let () (begin +))) 10 3) 2)'
		'(x\nif foobar {+} else {-}\ny)':               '((if foobar (let () (begin +)) (let () (begin -))) x y)'
		"'(x, if(foobar,+,-), y)":                      '(quote (x (if foobar + -) y))'
	} {
		assert alt_written(source) == expected, source
	}
	doc := read_alt('x\nif foobar {+} else {-}\ny') or { panic(err) }
	assert doc.forms.len == 3
	assert doc.arena.write(doc.forms[0]) or { panic(err) } == '(vile:statement x)'
	assert doc.arena.write(doc.forms[2]) or { panic(err) } == '(vile:statement y)'
}

fn test_alt_conditional_infix_operator_requires_rhs_and_bounds_depth() {
	for source in ['x if foobar {+} else {-}', 'x if(foobar,+,-)'] {
		if _ := read_alt(source) {
			assert false, source
		} else {
			assert err is ReadError
			if err is ReadError {
				assert err.incomplete
			}
		}
	}
	for source in ['list(x if foobar {+} else {-})',
		'0' + ' if #t {+} else {-} 1'.repeat(max_depth + 1),
		'0 if #t {'.repeat(max_depth + 1) + '+' + '} else {-} 1'.repeat(max_depth + 1)] {
		if _ := read_alt(source) {
			assert false, source
		} else {
			assert err is ReadError
			if err is ReadError {
				assert !err.incomplete
			}
		}
	}
}

fn test_alt_control_flow_function_literals_and_index_lowering() {
	for source, expected in {
		'if x > 0 {1} else {2}':               '(if (> x 0) (let () (begin 1)) (let () (begin 2)))'
		'if (x) > 0 {1} else {2}':             '(if (> x 0) (let () (begin 1)) (let () (begin 2)))'
		'if (x > 0) {1}':                      '(if (> x 0) (let () (begin 1)))'
		'if x {1}\nelse if y {2}\nelse {3}':   '(if x (let () (begin 1)) (if y (let () (begin 2)) (let () (begin 3))))'
		'while i < n {i=i+1}':                 '(do () ((if (< i n) (or) (and))) (let () (begin (set! i (+ i 1)))))'
		'fn(x) {x*x}':                         '(lambda (x) (begin (* x x)))'
		'fn() {42}':                           '(lambda () (begin 42))'
		'fn(x,y){x+y}(20,22)':                 '((lambda (x y) (begin (+ x y))) 20 22)'
		'fn(a, #:optional, (b, 5)){a+b}':      '(lambda* (a #:optional (b 5)) (begin (+ a b)))'
		'fn(a, #:key, b){b}':                  '(lambda* (a #:key b) (begin (vile:statement b)))'
		'fn(x . rest){rest}':                  '(lambda (x . rest) (begin (vile:statement rest)))'
		'FN(X){X+1}':                          '(lambda (x) (begin (+ x 1)))'
		'xs[i]':                               '(vector-ref xs i)'
		'xs[i+1]*2':                           '(* (vector-ref xs (+ i 1)) 2)'
		'matrix[row()][col()] = make-value()': '(vector-set! (vector-ref matrix (row)) (col) (make-value))'
		'(xs[i]) = value':                     '(vector-set! xs i value)'
		'if(#t,1,2)':                          '(if #t 1 2)'
		'{if(#t,1,2)}':                        '(begin (if #t 1 2))'
		'quote(if(x))':                        '(quote (if x))'
		'quote(fn(x))':                        '(quote (fn x))'
	} {
		assert alt_written(source) == expected, source
	}
	for source in ['if x', 'while x', 'fn(', 'fn(x){', 'xs[', 'xs[1', 'if x {1} else'] {
		if _ := read_alt(source) {
			assert false, source
		} else {
			assert err is ReadError, '${source}: ${err}'
			if err is ReadError {
				assert err.incomplete, source
			}
		}
	}
	for source in ['if x 42', 'while x 42', 'if(x,y) {1}', 'xs[]', 'xs[1,2]', 'xs[1}', 'xs[i]:=1'] {
		if _ := read_alt(source) {
			assert false, source
		} else {
			assert err is ReadError, '${source}: ${err}'
			if err is ReadError {
				assert !err.incomplete, source
			}
		}
	}
}

fn test_alt_new_forms_bound_generated_and_recursive_nesting() {
	for source in [
		'fn(){'.repeat(max_depth + 1) + '0' + '}'.repeat(max_depth + 1),
		'xs' + '[0]'.repeat(max_depth + 1),
		'if #t {1} else '.repeat(max_depth + 1) + '{0}',
	] {
		if _ := read_alt(source) {
			assert false
		} else {
			assert err is ReadError
			if err is ReadError {
				assert !err.incomplete
			}
		}
	}
}

fn test_alt_blocks_lower_to_begin_with_newlines_and_commas() {
	for source, expected in {
		'{}':                           '(begin)'
		'{1\n2}':                       '(begin 1 2)'
		'{1,2,}':                       '(begin 1 2)'
		'{{1}\n{2}}':                   '(begin (begin 1) (begin 2))'
		'square(x):={x*x}':             '(define (square x) (begin (* x x)))'
		'lambda((), {x:=1\nx=x+1\nx})': '(lambda () (begin (define x 1) (set! x (+ x 1)) (vile:statement x)))'
		'if(ok, {x:=1\nx+1}, {0})':     '(if ok (begin (define x 1) (+ x 1)) (begin 0))'
		'f({1\n+(2,3)\n(4+5)},4)':      '(f (begin 1 (+ 2 3) (+ 4 5)) 4)'
		'{1+\n2}':                      '(begin (+ 1 2))'
		'{(1\n+2)}':                    '(begin (+ 1 2))'
		'list({-1\n-2},3)':             '(list (begin -1 -2) 3)'
		'quote({[a,b]})':               '(quote (begin #(a b)))'
		'{maker()}(42)':                '((begin (maker)) 42)'
	} {
		assert alt_written(source) == expected, source
	}
	source := '; header\n  {1\n   2}'
	doc := read_alt(source) or { panic(err) }
	root := doc.arena.node(doc.forms[0]) or { panic(err) }
	assert root.line == 2 && root.column == 3
	assert doc.arena.raw_text(doc.forms[0]) or { panic(err) } == '{1\n   2}'
	assert doc.arena.symbol_name(root.car) or { panic(err) } == 'begin'
	assert doc.arena.raw_text(root.car) or { panic(err) } == '{'
}

fn test_alt_blocks_reject_bad_delimiters_and_bound_nesting() {
	for source in ['{', '{1', 'f({1', '{f(', '{[1,', '{x:=1\nx='] {
		if _ := read_alt(source) {
			assert false, source
		} else {
			assert err is ReadError, '${source}: ${err}'
			if err is ReadError {
				assert err.incomplete
			}
		}
	}
	for source in ['{1 2}', '{1)', '[1}', 'f({1])', '{f(1}', '}', '{. x}'] {
		if _ := read_alt(source) {
			assert false, source
		} else {
			assert err is ReadError, '${source}: ${err}'
			if err is ReadError {
				assert !err.incomplete
			}
		}
	}
	if _ := read_alt('{'.repeat(max_depth + 2) + '0' + '}'.repeat(max_depth + 2)) {
		assert false
	} else {
		assert err is ReadError
	}
	doc := read_alt('{' + '1\n'.repeat(20000) + '}') or { panic(err) }
	mut cursor := doc.forms[0]
	mut count := 0
	for cursor != nil_node {
		node := doc.arena.node(cursor) or { panic(err) }
		assert node.kind == .pair
		cursor = node.cdr
		count++
	}
	assert count == 20001
}

fn test_alt_definition_and_assignment_shortcuts() {
	for source, expected in {
		'x := 1+2*3':                    '(define x (+ 1 (* 2 3)))'
		'x := a == b || c && !d':        '(define x (or (= a b) (and c (not d))))'
		'square(x) := x*x':              '(define (square x) (* x x))'
		'f(a, #:optional, b) := a+b':    '(define* (f a #:optional b) (+ a b))'
		'answer() := 42':                '(define (answer) 42)'
		'collect(first . rest) := rest': '(define (collect first . rest) rest)'
		'(x) := 42':                     '(define x 42)'
		'(square(x)) := x*x':            '(define (square x) (* x x))'
		'x :=\n  [1, 2+3]':              '(define x (vector 1 (+ 2 3)))'
		'begin(x:=1, x=2, x)':           '(begin (define x 1) (set! x 2) x)'
		'quote(x:=1)':                   '(quote (define x 1))'
		'quote(x=1)':                    '(quote (set! x 1))'
		'x = 1+2*3':                     '(set! x (+ 1 (* 2 3)))'
		'x = a == b || !c':              '(set! x (or (= a b) (not c)))'
		'f(x) = 3':                      '(set! (f x) 3)'
		'make()(x) = 3':                 '(set! ((make) x) 3)'
		'f() = 3':                       '(set! (f) 3)'
		'(x) = 42':                      '(set! x 42)'
		'+ := *':                        '(define + *)'
		'+ = *':                         '(set! + *)'
		'=(1,1)':                        '(= 1 1)'
		'map(=, xs, ys)':                '(map = xs ys)'
	} {
		assert alt_written(source) == expected, source
	}
	for source in ['1:=2', 'a+b:=3', '[a,b]:=3', '(a,b):=3', 'make()(x):=3', 'a:=b:=3', '1=2',
		'a+b=3', '[a,b]=3', 'a=b=3', 'a:=b=3', 'a=b:=3'] {
		if _ := read_alt(source) {
			assert false, source
		} else {
			assert err is ReadError, '${source}: ${err}'
			if err is ReadError {
				assert !err.incomplete
			}
		}
	}
	for source in ['x :=', 'x ='] {
		if _ := read_alt(source) {
			assert false
		} else {
			assert err is ReadError
			if err is ReadError {
				assert err.incomplete
			}
		}
	}
	for operator, name in {
		':=': 'define'
		'=':  'set!'
	} {
		source := '; header\n  result ' + operator + ' 20+22'
		doc := read_alt(source) or { panic(err) }
		root := doc.arena.node(doc.forms[0]) or { panic(err) }
		assert root.line == 2 && root.column == 3
		assert doc.arena.symbol_name(root.car) or { panic(err) } == name
		assert doc.arena.raw_text(root.car) or { panic(err) } == operator
	}
}

fn test_alt_reader_lowers_calls_grouping_and_lists_to_scheme() {
	for source, expected in {
		'f(a, b)':                                                 '(f a b)'
		'f()':                                                     '(f)'
		'f(g(1), h(2, 3),)':                                       '(f (g 1) (h 2 3))'
		'maker()(42)':                                             '((maker) 42)'
		'if(#t, f, g)(42)':                                        '((if #t f g) 42)'
		'(1+2)*3':                                                 '(* (+ 1 2) 3)'
		'(f(42))':                                                 '(f 42)'
		'()':                                                      '()'
		'(x,)':                                                    '(x)'
		'(x, y)':                                                  '(x y)'
		'(x . rest)':                                              '(x . rest)'
		'f(x . rest)':                                             '(f x . rest)'
		'define(sum(n, acc), if(n == 0, acc, sum(n - 1, acc+n)))': '(define (sum n acc) (if (= n 0) acc (sum (- n 1) (+ acc n))))'
		'lambda((x,), x*x)(7)':                                    '((lambda (x) (* x x)) 7)'
		'let((x(2), y(3)), x+y)':                                  '(let ((x 2) (y 3)) (+ x y))'
	} {
		assert alt_written(source) == expected, source
	}
}

fn test_alt_reader_infix_precedence_associativity_unary_and_prefix_operators() {
	for source, expected in {
		'1+2*3-4':               '(- (+ 1 (* 2 3)) 4)'
		'20 - 5 - 3':            '(- (- 20 5) 3)'
		'8/4/2':                 '(/ (/ 8 4) 2)'
		'-(a+b)*c':              '(* (- (+ a b)) c)'
		'-x*y':                  '(* (- x) y)'
		'2*-3':                  '(* 2 -3)'
		'+x':                    '(+ x)'
		'!x':                    '(not x)'
		'a % b':                 '(remainder a b)'
		'a == b':                '(= a b)'
		'a != b':                '(not (= a b))'
		'!=(a,b)':               '(not (= a b))'
		'a < b && c >= d || !e': '(or (and (< a b) (>= c d)) (not e))'
		'+(3, *(2, 4))':         '(+ 3 (* 2 4))'
		'map(+, xs, ys)':        '(map + xs ys)'
		'a-b':                   '(vile:statement a-b)'
		'a - b':                 '(- a b)'
	} {
		assert alt_written(source) == expected, source
	}
}

fn test_alt_reader_vectors_quoting_and_quasiquoting() {
	for source, expected in {
		'[]':                           '(vector)'
		'[1, 2+3, [4,5],]':             '(vector 1 (+ 2 3) (vector 4 5))'
		"'[a,b]":                       '(quote #(a b))'
		'quote([a,b])':                 '(quote #(a b))'
		"'(a)":                         '(quote (a))'
		"'(a,b . c)":                   '(quote (a b . c))'
		"'f(a,b)":                      '(quote (f a b))'
		'#(1,2)':                       '#(1 2)'
		'`[1, ,x, ,@xs]':               '(quasiquote #(1 (unquote x) (unquote-splicing xs)))'
		'quasiquote([unquote([1,2])])': '(quasiquote #((unquote (vector 1 2))))'
	} {
		assert alt_written(source) == expected, source
	}
}

fn test_alt_reader_retains_original_locations_and_generated_symbol_spans() {
	source := '; header\r\ndefine(x, [1,\n  2+3])\n% (7, 2)'
	doc := read_alt(source) or { panic(err) }
	assert doc.forms.len == 2
	first := doc.arena.node(doc.forms[0]) or { panic(err) }
	assert first.line == 2 && first.column == 1
	assert doc.arena.raw_text(doc.forms[0]) or { panic(err) } == 'define(x, [1,\n  2+3])'
	second := doc.arena.node(doc.forms[1]) or { panic(err) }
	assert second.line == 4 && second.column == 1
	name := doc.arena.node(second.car) or { panic(err) }
	assert name.abbreviation == .alt_remainder
	assert doc.arena.raw_text(second.car) or { panic(err) } == '%'
	assert doc.arena.symbol_name(second.car) or { panic(err) } == 'remainder'
	assert name.line == 4 && name.column == 1
	assert sizeof(Cell) == 32
}

fn test_alt_reader_malformed_and_incomplete_sequences() {
	for source in ['f(', '[1,', '(x,', '1 +', 'f(1 +', "'", 'f(x .', 'f(x . y'] {
		if _ := read_alt(source) {
			assert false, source
		} else {
			assert err is ReadError, '${source}: ${err}'
			if err is ReadError {
				assert err.incomplete, '${source}: ${err}'
			}
		}
	}
	for source in ['f(1 2)', '[1 2]', 'f(]', '[1)', ')', ']', '( . x)', '[1 . x]', 'f(x . y, z)',
		'f(,)', 'f(x, .)', '1 + )'] {
		if _ := read_alt(source) {
			assert false, source
		} else {
			assert err is ReadError, '${source}: ${err}'
			if err is ReadError {
				assert !err.incomplete, '${source}: ${err}'
			}
		}
	}
	if _ := read_alt('f(1,\n  ]') {
		assert false
	} else {
		assert err is ReadError
		if err is ReadError {
			assert err.line == 2 && err.column == 3 && err.offset == 7
		}
	}
}

fn test_alt_reader_flat_growth_and_generated_nesting_limits() {
	source := 'f(' + '1,'.repeat(20000) + ')'
	doc := read_alt(source) or { panic(err) }
	mut cursor := doc.forms[0]
	mut count := 0
	for cursor != nil_node {
		node := doc.arena.node(cursor) or { panic(err) }
		assert node.kind == .pair
		cursor = node.cdr
		count++
	}
	assert count == 20001
	for source2 in ['f('.repeat(max_depth + 2) + '0' + ')'.repeat(max_depth + 2),
		'1+'.repeat(max_depth + 2) + '1', 'f()' + '()'.repeat(max_depth + 2)] {
		if _ := read_alt(source2) {
			assert false
		} else {
			assert err is ReadError
			if err is ReadError {
				assert !err.incomplete
			}
		}
	}
	assert read_alt('; empty\n') or { panic(err) }.forms.len == 0
}

fn test_alt_top_level_lines_end_forms_and_nested_expressions_continue() {
	doc := read_alt('define(x, 1)\n+(x, 2)\n*(3,4)') or { panic(err) }
	assert doc.forms.len == 3
	assert doc.arena.write(doc.forms[1]) or { panic(err) } == '(+ x 2)'
	assert alt_written('f(1\n + 2\n * 3)') == '(f (+ 1 (* 2 3)))'
	assert alt_written('1 +\n2 * 3') == '(+ 1 (* 2 3))'
	assert alt_written('f(1, ; next argument\n2)') == '(f 1 2)'
	grouped := read_alt('list()\n(1+2)') or { panic(err) }
	assert grouped.forms.len == 2
	assert grouped.arena.write(grouped.forms[1]) or { panic(err) } == '(+ 1 2)'
	assert alt_written('(1\n+2)*3') == '(* (+ 1 2) 3)'
	assert alt_written('(maker\n())(42)') == '((maker) 42)'
}
