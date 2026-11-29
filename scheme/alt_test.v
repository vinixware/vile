module scheme

import reader

fn alt_evaluated(source string) string {
	mut vm := new_with_options(Options{ max_steps: 0 }) or { panic(err) }
	value := vm.eval_alt(source) or { panic('${source}: ${err}') }
	return write(value) or { panic(err) }
}

fn test_alt_conditional_infix_operator_uses_the_selected_procedure() {
	mut vm := new()
	vm.eval_alt('x:=1\ny:=2\nfoobar:=#f') or { panic(err) }
	assert vm.eval_alt('x if foobar { + } else { - } y') or { panic(err) }.as_integer() or { panic(err) } == -1
	vm.eval_alt('foobar=#t') or { panic(err) }
	assert vm.eval_alt('x if foobar { + } else { - } y') or { panic(err) }.as_integer() or { panic(err) } == 3
}

fn test_alt_conditional_infix_precedence_and_procedure_values() {
	for source, expected in {
		'1 if #f {missing} else {-} (2)':                       '-1'
		'1 if(#t,+,missing) 2':                                 '3'
		'1+2 if #t {*} else {/} 3*4':                           '36'
		'10 if #t {-} else {+} 3 if #f {*} else {-} 2':         '5'
		'20 if #t {fn(a,b){a+b[0]}} else {missing} [22]':       '42'
		'1 if #f {missing} else if #t {+} else {missing} 2':    '3'
		'x:=1\ny:=2\nx\nif #f {values(+)} else {values(-)}\ny': '2'
	} {
		assert alt_evaluated(source) == expected, source
	}
}

fn test_alt_conditional_infix_evaluates_selector_then_operands_once() {
	assert alt_evaluated('trace:=0\ntick(n,v):={trace=trace*10+n\nvalues(v)}\nresult:=tick(2,1) if tick(1,#f) {missing} else {tick(4,-)} tick(3,2)\n[result,trace]') == '#(-1 1423)'
}

fn test_alt_familiar_control_flow_indexing_and_anonymous_functions() {
	assert alt_evaluated('fn(x . rest){rest}(1,2,3)') == '(2 3)'
	for source, expected in {
		'if 0 {42} else {0}':                                                                                          '42'
		'if #f {missing} else {42}':                                                                                   '42'
		'sign(n):={if n < 0 {-1} else if n == 0 {0} else {1}}\n[sign(-2),sign(0),sign(2)]':                            '#(-1 0 1)'
		'fn(x,y){x+y}(20,22)':                                                                                         '42'
		'map(fn(x){x*x},list(1,2,3))':                                                                                 '(1 4 9)'
		'make-counter(start):={n:=start\nfn(){n=n+1\nn}}\nc:=make-counter(10)\n[c(),c()]':                             '#(11 12)'
		'xs:=[10,20,30]\nxs[1]':                                                                                       '20'
		'xs:=[10,20,30]\n(xs[1])=42\nxs':                                                                              '#(10 42 30)'
		'xs:=[[1,2],[3,4]]\nxs[1][0]=42\nxs':                                                                          '#(#(1 2) #(42 4))'
		'i:=0\nloop:=123\nwhile i < 100000 {i=i+1}\n[i,loop]':                                                         '#(100000 123)'
		'not:=fn(x){#t}\ni:=0\nwhile (i < 3) {i=i+1}\ni':                                                              '3'
		'i:=0\nb:=0\nnext():={i=i+1\ni <= 3}\nwhile next() {b=b+1}\n[i,b]':                                            '#(4 3)'
		'list-of-squares(n):={res:=list()\ni:=n\nwhile i >= 0 {res=cons(i*i,res)\ni=i - 1}\nres}\nlist-of-squares(4)': '(0 1 4 9 16)'
	} {
		assert alt_evaluated(source) == expected, source
	}
	mut vm := new()
	assert alt_evaluated('x:=7\nr:=if #t {x:=42\nx} else {0}\n[x,r]') == '#(7 42)'
	assert alt_evaluated('fs:=list()\ni:=0\nwhile i < 3 {x:=i\nfs=cons(fn(){x},fs)\ni=i+1}\nmap(fn(f){f()},fs)') == '(2 1 0)'
	assert vm.eval_alt('fn(){}()') or { panic(err) }.kind() == .unspecified
	assert vm.eval_alt('if #t {}') or { panic(err) }.kind() == .unspecified
	assert vm.eval_alt('while #f {missing}') or { panic(err) }.kind() == .unspecified
	assert vm.eval_alt('if #f {missing}') or { panic(err) }.kind() == .unspecified
	for source in ['[1][9]', '[1][-1]', '[1]["x"]', 'xs:=[1]\nxs[9]=42', 'fn(x,x){x}', 'fn(1){42}'] {
		if _ := vm.eval_alt(source) {
			assert false, source
		} else {
			assert err is EvalError, '${source}: ${err}'
		}
	}
}

fn test_alt_index_assignment_evaluates_each_argument_once_in_order() {
	assert alt_evaluated('v:=[0,0,0]\ncalls:=list()\nbase():={calls=cons(1,calls)\nv}\nkey():={calls=cons(2,calls)\n1}\nvalue():={calls=cons(3,calls)\n42}\nbase()[key()]=value()\n[v,calls]') == '#(#(0 42 0) (3 2 1))'
	assert alt_evaluated('v:=[1]\nvector-ref:=fn(v,i){missing}\nv[0]=42\nvector->list(v)') == '(42)'
}

fn test_alt_blocks_multistep_functions_closures_branches_and_tail_calls() {
	for source, expected in {
		'hypotenuse(a,b):={aa:=a*a\nbb:=b*b\nsqrt(aa+bb)}\nhypotenuse(3,4)':                                          '5'
		'make-counter(start):={count:=start\nlambda((),{count=count+1\ncount})}\nc:=make-counter(10)\n[c(),c(),c()]': '#(11 12 13)'
		'sum-loop(n,acc):={if(n == 0,acc,sum-loop(n - 1,acc+n))}\nsum-loop(100000,0)':                                '5000050000'
		'x:=0\nif(#t,{x=20\nx+22},{missing})':                                                                        '42'
		'if(#f,{missing},{42})':                                                                                      '42'
		'list({1\n2},3)':                                                                                             '(2 3)'
		'{{1}\n{2}}':                                                                                                 '2'
		'{x:=41}\nx+1':                                                                                               '42'
		'let((x(1),),{x=2\nx})':                                                                                      '2'
		'list({-1\n-2},3)':                                                                                           '(-2 3)'
		'({lambda((x,),x+1)})(41)':                                                                                   '42'
	} {
		assert alt_evaluated(source) == expected, source
	}
	mut vm := new()
	assert vm.eval_alt('{}') or { panic(err) }.kind() == .unspecified
}

fn test_alt_definition_and_assignment_have_scheme_binding_semantics() {
	for source, expected in {
		'x:=20+22\nx':                                                                     '42'
		'x:=1\nx=42\nx':                                                                   '42'
		'square(x):=x*x\n[square(3), square(4)]':                                          '#(9 16)'
		'sum-loop(n,acc):=if(n == 0, acc, sum-loop(n - 1,acc+n))\nsum-loop(100000,0)':     '5000050000'
		'collect(x . rest):=rest\ncollect(1,2,3)':                                         '(2 3)'
		'make(x):=lambda((y,),x+y)\nmake(20)(22)':                                         '42'
		'answer():=begin(x:=20,y:=22,x+y)\nanswer()':                                      '42'
		'same(x,y):=x == y\nsame(42,42)':                                                  '#t'
		'same:=20 == 22 || 1 < 2 && !#f\nsame':                                            '#t'
		'x:=#f\nx=20 == 22 || 1 < 2\nx':                                                   '#t'
		'let((x(1),), x=42, x)':                                                           '42'
		'x:=99\nlist(let((x(1),), x=42, x),x)':                                            '(42 99)'
		'counter():=begin(x:=0, lambda((), begin(x=x+1,x)))\nf:=counter()\nlist(f(),f())': '(1 2)'
		'f(x):=x+1\nf=lambda((x,),x*2)\nf(21)':                                            '42'
		'+ := *\n20+2':                                                                    '40'
		'+ = *\n20+2':                                                                     '40'
		'=(42,42)':                                                                        '#t'
	} {
		assert alt_evaluated(source) == expected, source
	}
	mut vm := new()
	vm.eval_alt('answer:=42') or { panic(err) }
	assert vm.eval('answer') or { panic(err) }.as_integer() or { panic(err) } == 42
	vm.eval_alt('answer=43') or { panic(err) }
	assert vm.eval('answer') or { panic(err) }.as_integer() or { panic(err) } == 43
	assert vm.eval('(= 1 1)') or { panic(err) }.as_boolean() or { panic(err) }
	if _ := vm.eval_alt('untouched:=1\na+b=2') {
		assert false
	}
	if _ := vm.lookup('untouched') {
		assert false
	}
	if _ := vm.eval_alt('undefined-name=42') {
		assert false
	} else {
		assert err is EvalError
	}
	if _ := vm.lookup('undefined-name') {
		assert false
	}
	for source in ['f(1):=42', 'f(x,x):=42'] {
		if _ := vm.eval_alt(source) {
			assert false, source
		} else {
			assert err is EvalError
		}
	}
}

fn test_alt_runtime_arithmetic_vectors_and_binding_forms() {
	for source, expected in {
		'3+2*4':                                                                                 '11'
		'(3+2)*4':                                                                               '20'
		'8/4/2':                                                                                 '1'
		'1 / 2':                                                                                 '1/2'
		'-7 % 3':                                                                                '-1'
		'if(2+3*4 == 14 && 2 != 3, 42, 0)':                                                      '42'
		'if(#t || missing, 42, 0)':                                                              '42'
		'if(#f && missing, 0, 42)':                                                              '42'
		'+(3, *(2, 4))':                                                                         '11'
		'lambda((x,), x*x)(7)':                                                                  '49'
		'let((x(20), y(22)), x+y)':                                                              '42'
		'let*((x(20), y(x+2)), x+y)':                                                            '42'
		'letrec((fact(lambda((n,), if(n == 0, 1, n*fact(n - 1)))),), fact(5))':                  '120'
		'define(sum-loop(n, acc), if(n == 0, acc, sum-loop(n - 1, acc+n))) sum-loop(100000, 0)': '5000050000'
		'[]':                                                                                    '#()'
		'[1, 2+3, [4, 5]]':                                                                      '#(1 5 #(4 5))'
		'define(v, [1,2]) vector-set!(v, 0, 42) v':                                              '#(42 2)'
		"'[a,b]":                                                                                '#(a b)'
		'quote([a,b])':                                                                          '#(a b)'
		'define(x, 3) `[1, ,x, ,@list(4,5)]':                                                    '#(1 3 4 5)'
		'define(x, 0)\n[begin(set!(x, x+1), x), begin(set!(x, x+1), x)]':                        '#(1 2)'
		'char=?(#\\a, #\\a)':                                                                    '#t'
		'string-ci<=?("a", "B")':                                                                '#t'
		'list->vector(list(1, 2))':                                                              '#(1 2)'
		'call/cc(lambda((escape,), escape(42)))':                                                '42'
		'call/cc\u2000(lambda((escape,), escape(42)))':                                          '42'
		'call/cc#| comment |#(lambda((escape,), escape(42)))':                                   '42'
		'define(collect(x . rest), rest) collect(1,2,3)':                                        '(2 3)'
		'define(make(x), lambda((y,), x+y)) make(20)(22)':                                       '42'
		'define-syntax(when, syntax-rules((), (_(test, body), if(test, body)))) when(#t, 42)':   '42'
	} {
		assert alt_evaluated(source) == expected, source
	}
}

fn test_alt_arithmetic_matches_integer_oracle_with_signed_operands() {
	assert alt_evaluated('1\n-3') == '-3'
	assert alt_evaluated('list(1\n-2)') == '(-1)'
	mut vm := new()
	for a in -4 .. 5 {
		for b in -4 .. 5 {
			for c in [-3, 0, 2] {
				source := '${a}+${b}*${c}'
				value := vm.eval_alt(source) or { panic('${source}: ${err}') }
				assert value.as_integer() or { panic(err) } == a + b * c, source
			}
		}
	}
}

fn test_alt_and_scheme_entries_share_globals_closures_and_owned_source() {
	mut vm := new()
	vm.eval('(define base 20)') or { panic(err) }
	mut source := 'define(add(x), base+x)'.clone()
	vm.eval_alt(source) or { panic(err) }
	unsafe { source.free() }
	assert vm.eval('(add 22)') or { panic(err) }.as_integer() or { panic(err) } == 42
	vm.eval('(set! base 19)') or { panic(err) }
	assert vm.eval_alt('add(23)') or { panic(err) }.as_integer() or { panic(err) } == 42
	assert vm.call(vm.lookup('add') or { panic(err) }, [integer(23)]) or { panic(err) }.as_integer() or { panic(err) } == 42
	assert vm.eval_alt('eval(quote(+(20,22)), interaction-environment())') or { panic(err) }.as_integer() or { panic(err) } == 42
	// The sugar obeys ordinary lexical/global bindings rather than bypassing
	// Scheme calls with a new instruction or a hard-coded arithmetic result.
	assert alt_evaluated('define(+, *) 20+2') == '40'
	assert alt_evaluated('define(vector, list)\n[1,2]') == '(1 2)'
}

fn test_alt_runtime_diagnostics_limits_and_parse_before_effects() {
	mut vm := new()
	// Complex literals are shared by both frontends; real-only operations
	// still report the original Vile source position for a domain error.
	assert alt_evaluated('+i') == '0+1i'
	if _ := vm.eval_alt('1\nabs(+i)') {
		assert false
	} else {
		assert err is EvalError
		if err is EvalError {
			assert err.line == 2 && err.column == 1
		}
	}
	if _ := vm.eval_alt('define(changed, 1) f(]') {
		assert false
	}
	if _ := vm.lookup('changed') {
		assert false
	}
	vm.eval_alt('define(saved(),\n  1 + "bad")') or { panic(err) }
	if _ := vm.eval('\n\n(saved)') {
		assert false
	} else {
		assert err is EvalError
		if err is EvalError {
			assert err.line == 2 && err.column == 3, '${err}'
		}
	}
	if _ := vm.eval_alt('define(fail(), missing)\nfail()') {
		assert false
	} else {
		assert err is EvalError
		if err is EvalError {
			assert err.line == 1 && err.column == 16, '${err}'
		}
	}
	mut limited := new_with_options(Options{ max_steps: 100 }) or { panic(err) }
	if _ := limited.eval_alt('define(loop(), loop()) loop()') {
		assert false
	} else {
		assert err is EvalError
	}
	assert limited.eval_alt('20+22') or { panic(err) }.as_integer() or { panic(err) } == 42
}

fn compare_alt_functions(a &Function, b &Function) {
	assert a.params == b.params && a.rest == b.rest
	assert a.slot_count == b.slot_count && a.capture_depth == b.capture_depth
	assert a.names == b.names
	assert a.failures.len == b.failures.len
	for i, cause in a.failures {
		assert cause.msg() == b.failures[i].msg()
	}
	assert a.instructions.len == b.instructions.len
	for i, instruction in a.instructions {
		other := b.instructions[i]
		assert instruction.op == other.op && instruction.a == other.a && instruction.b == other.b, '${i}: ${instruction} / ${other}'
	}
	assert a.constants.len == b.constants.len
	for i, constant in a.constants {
		assert write(constant) or { panic(err) } == write(b.constants[i]) or { panic(err) }
	}
	assert a.children.len == b.children.len
	for i, child in a.children { compare_alt_functions(child, b.children[i]) }
}

fn test_alt_reader_feeds_identical_existing_codegen() {
	for alt, standard in {
		'x if foobar {+} else {-} y':                                         '((if foobar (let () (begin +)) (let () (begin -))) x y)'
		'if x {1} else {2}':                                                  '(if x (let () (begin 1)) (let () (begin 2)))'
		'fn(x){x*x}':                                                         '(lambda (x) (begin (* x x)))'
		'xs[1]=42':                                                           '(vector-set! xs 1 42)'
		'while i < n {i=i+1}':                                                '(do () ((if (< i n) (or) (and))) (let () (begin (set! i (+ i 1)))))'
		'for(i:=0,i<n,i=i+1){f(i)}':                                          '(let () (begin (define i 0) (do ((() (set! i (+ i 1)))) ((if (< i n) (or) (and))) (let () (begin (f i))))))'
		'for({},#f,{}){}':                                                    '(let () (begin (begin) (do ((() (begin))) ((if #f (or) (and))) (let () (begin)))))'
		'for(x,y,z)':                                                         '(for x y z)'
		'f(x):={y:=x*x\ny+1}\nf(3)':                                          '(define (f x) (begin (define y (* x x)) (+ y 1))) (f 3)'
		'lambda((x,), begin(x=x+1,x))':                                       '(lambda (x) (begin (set! x (+ x 1)) x))'
		'square(x):=x*x\nsquare(7)':                                          '(define (square x) (* x x)) (square 7)'
		'3+2*4':                                                              '(+ 3 (* 2 4))'
		'8/4/2':                                                              '(/ (/ 8 4) 2)'
		'[1,2+3]':                                                            '(vector 1 (+ 2 3))'
		'define(sum(n, acc), if(n == 0, acc, sum(n - 1, acc+n))) sum(100,0)': '(define (sum n acc) (if (= n 0) acc (sum (- n 1) (+ acc n)))) (sum 100 0)'
		'lambda((x,), lambda((y,), x+y))':                                    '(lambda (x) (lambda (y) (+ x y)))'
		'if(a != b && !c, [1,2], [])':                                        '(if (and (not (= a b)) (not c)) (vector 1 2) (vector))'
	} {
		code_a := &Code{ doc: reader.read_alt(alt) or { panic(err) } }
		code_b := &Code{ doc: reader.read_all(standard) or { panic(err) } }
		compare_alt_functions(compile_program(code_a, code_a.doc.forms), compile_program(code_b, code_b.doc.forms))
	}
}
