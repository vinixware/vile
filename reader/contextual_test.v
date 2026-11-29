module reader

fn contextual_written(source string) string {
	doc := read_alt(source) or { panic('${source}: ${err}') }
	assert doc.forms.len == 1, source
	return doc.arena.write(doc.forms[0]) or { panic(err) }
}

fn test_contextual_keywords_allow_ordinary_calls_and_definition_signatures() {
	for source, expected in {
		'apply-fn(fn,x):={fn(x)}':      '(define (apply-fn fn x) (begin (fn x)))'
		'fn(x)':                        '(fn x)'
		'fn(x):=x+1':                   '(define (fn x) (+ x 1))'
		'if(x)':                        '(if x)'
		'while(x)':                     '(while x)'
		'if(x)+1':                      '(+ (if x) 1)'
		'1*if(x)+2':                    '(+ (* 1 (if x)) 2)'
		'if(x)+y*z':                    '(+ (if x) (* y z))'
		'while(x)!=y':                  '(not (= (while x) y))'
		'if(x) if flag {+} else {-} y': '((if flag (let () (begin +)) (let () (begin -))) (if x) y)'
		'if(x)>0 {1} else {2}':         '(if (> x 0) (let () (begin 1)) (let () (begin 2)))'
		'while(x)<n {x=x+1}':           '(do () ((if (< x n) (or) (and))) (let () (begin (set! x (+ x 1)))))'
	} {
		assert contextual_written(source) == expected, source
	}
}

fn test_contextual_bare_names_newlines_quotes_and_function_parameter_lists() {
	assert contextual_written('if+1') == '(+ if 1)'
	assert contextual_written('while-1') == '(vile:statement while-1)'
	assert contextual_written('while - 1') == '(- while 1)'
	assert contextual_written('if !flag {1}') == '(if (not flag) (let () (begin 1)))'
	for source, expected in {
		'if':                            '(vile:statement if)'
		'while':                         '(vile:statement while)'
		'fn':                            '(vile:statement fn)'
		'fn(fn,if,while){fn(if,while)}': '(lambda (fn if while) (begin (fn if while)))'
		'fn(x . rest){rest}':            '(lambda (x . rest) (begin (vile:statement rest)))'
		'if(x,y):=x+y':                  '(define (if x y) (+ x y))'
		'while(x):=x+1':                 '(define (while x) (+ x 1))'
		'quote(fn(x))':                  '(quote (fn x))'
		'quote(if(x)+y)':                '(quote (+ (if x) y))'
		'fn(42)+1':                      '(+ (fn 42) 1)'
		'if(x)+fn(y){y}(1)':             '(+ (if x) ((lambda (y) (begin (vile:statement y))) 1))'
		'if(x)>f(if(y)+1) {a} else {b}': '(if (> x (f (+ (if y) 1))) (let () (begin (vile:statement a))) (let () (begin (vile:statement b))))'
	} {
		assert contextual_written(source) == expected, source
	}
	for keyword in ['fn', 'if', 'while'] {
		doc := read_alt('${keyword}\n(x)') or { panic(err) }
		assert doc.forms.len == 2
		assert doc.arena.write(doc.forms[0]) or { panic(err) } == '(vile:statement ${keyword})'
	}
}

fn test_contextual_header_height_tracks_the_actual_critical_branch() {
	for source in [
		'if(x)' + '+1'.repeat(max_depth - 1),
		'if(x)' + '+1'.repeat(max_depth - 1) + '{0}',
		'if(x)+' + 'f('.repeat(max_depth - 1) + '0' + ')'.repeat(max_depth - 1),
		'if(x)+' + 'f('.repeat(max_depth - 2) + '0' + ')'.repeat(max_depth - 2) + '{0}',
	] {
		doc := read_alt(source) or { panic('${source}: ${err}') }
		assert doc.forms.len == 1
	}
	for source in ['if(x)' + '+1'.repeat(max_depth), 'if(x)' + '+1'.repeat(max_depth) + '{0}'] {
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

fn test_keyword_calls_and_values_have_the_same_precedence_as_ordinary_names() {
	for template in ['@', '@[0]', '@ [0]', '@(x)[0]', '@(x)(y)', '@(x)+1', '1*@(x)+2', '@(x)-y',
		'@(x)!=y', '@(x)<y && !#f', '!@(x)||#f', '@(x)+g(y,z)*3', 'g(@(x)+1,@(y))',
		'let((@(+),),@(1,2))', '@[0]=42', '@:=fn(x){x}', '@(x):=x', '@ + 1', '@ * 2', '@ > 1',
		'@ && #t', '@ || #f', '@ - 1'] {
		ordinary := contextual_written(template.replace('@', 'ordinary'))
		for name in ['fn', 'if', 'while', 'for'] {
			source := template.replace('@', name)
			assert contextual_written(source) == ordinary.replace('ordinary', name), source
		}
	}
}
