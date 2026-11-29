module scheme

import arena

fn primitive_expect(mut vm VM, source string, expected string) {
	result := vm.eval(source) or { panic(err) }
	actual := write(result) or { panic(err) }
	if actual != expected { panic('expected ${expected}, got ${actual}') }
}

fn test_primitive_generic_aliases_native_domains_and_replacement() {
	mut vm := new()
	primitive_expect(mut vm, "(import (vile goops))
 (define original +)
 (define (early x y) (original x y))
 (define before (class-name (class-of +)))
 (define g (primitive-generic-generic +))
 (define-method (+ (x <symbol>) (y <number>)) (+ 10 y))
 (define-method (+ (x <number>) (y <symbol>)) (+ 20 x))
 (define-method (+ (x <number>) (y <number>)) 'generic-only)
 (define-method (< (x <symbol>) (y <number>)) #t)
 (list before (class-name (class-of original)) (eq? original +)
       (is-a? + <procedure>) (is-a? + <generic>) (eq? + (ensure-generic +))
       (eq? (method-generic-function (car (generic-function-methods g))) g)
       (early 'a 3) (+ 2 3) (g 2 3) (+ 'a 1 2 'b 3)
       (< 'a 2 1 'b) (+ \"a\" \"b\"))",
		'(<procedure> <primitive-generic> #t #t #f #t #t 13 5 generic-only 36 #f "ab")')
	primitive_expect(mut vm, "(enable-primitive-generic! + abs)
 (list (eq? g (primitive-generic-generic +))
       (null? (generic-function-methods (primitive-generic-generic +)))
       (g 1 2) (abs -4))", '(#f #t generic-only 4)')
	for invalid in ['(primitive-generic-generic car)', '(enable-primitive-generic! abs car)',
		'(primitive-generic-generic (lambda (x) x))', "(original 'a 2)"] {
		if _ := vm.eval(invalid) { panic('unexpected success: ${invalid}') }
	}
	value := vm.eval_alt('import((vile,goops))\n class-name(class-of(abs))') or { panic(err) }
	if value.text() != '<primitive-generic>' { panic('Vile lost primitive identity') }
}

fn test_primitive_equality_cycles_escaped_continuation_and_printers() {
	mut vm := new()
	primitive_expect(mut vm, "(define-class <item> () (x #:init-keyword #:x #:accessor item-x))
 (define a (make <item> #:x 2)) (define b (make <item> #:x 2))
 (define k #f)
 (define-method (equal? (x <item>) (y <item>))
   (call/cc (lambda (c) (set! k c) (= (item-x x) (item-x y)))))
 (define left (list a)) (set-cdr! left left)
 (define right (list b)) (set-cdr! right right)
 (equal? (vector left left) (vector right right))", '#t')
	primitive_expect(mut vm, '(k #f)', '#f')
	primitive_expect(mut vm, "(define-method (write (x <item>) port)
   (write-string \"item\" port))
 (define out (open-output-string))
 (parameterize ((current-output-port out)) (write a) (write 42))
 (list (equal? a a) (equal? 'a a) (get-output-string out))", '(#t #f "item42")')
}

fn test_primitive_setter_and_arena_publication() {
	mut owner := arena.new()
	defer { owner.free() }
	owner.push()
	mut vm := new()
	primitive_expect(mut vm, "(define-class <lens> (<applicable-struct>))
 (define lens (make <lens>)) (define data 0)
 (define-method (setter (x <lens>)) (lambda (key value) (set! data (+ key value))))
 (set! (lens 2) 40) data", '42')
	enable := vm.lookup('enable-primitive-generic!') or { panic(err) }
	op := vm.lookup('*') or { panic(err) }
	owner.pop()
	mut short := arena.new()
	short.push()
	if _ := vm.call(enable, [op]) { panic('published generic in temporary arena') }
	short.pop()
	short.free()
	owner.push()
	primitive_expect(mut vm, '(class-name (class-of *))', '<procedure>')
	owner.pop()
}

fn test_numeric_extensions_use_the_builtin_operand_domains() {
	mut vm := new()
	primitive_expect(mut vm, "(define-method (abs (x <complex>)) 55)
(define-method (gcd (x <real>) (y <real>)) 66)
(list (abs -3) (abs 2+i) (gcd 2.5 3) (gcd 20 8) (gcd 2.5 3 12))",
		'(3 55 66 4 6)')
	primitive_expect(mut vm, "(define-method (= (x <symbol>) (y <number>)) (list x y))
(define-method (< (x <symbol>) (y <number>)) (list x y))
(define-method (< (x <number>) (y <symbol>)) #t)
(list (= 7 'a) (= 'a 7) (= 'a 7 'b) (< 7 2 'unreached) (< 1 2 'b 9))",
		'((a 7) (a 7) (b 7) #f (b 9))')
	primitive_expect(mut vm, "(define-method (abs (x <symbol>)) 'absolute)
(define-method (gcd (x <symbol>)) 'unary-gcd)
(list (gcd 'x) (lcm 'x) (gcd -2.5) (lcm -7) ((primitive-generic-generic gcd) 'x))",
		'(absolute absolute 2.5 7 unary-gcd)')
	if _ := vm.eval('(quotient 2 0)') { panic('division by zero accepted') }
}

fn test_extended_equal_reads_mutations_and_restores_the_walk_after_continuation_reentry() {
	mut vm := new()
	primitive_expect(mut vm, "(define-class <a> ()) (define-class <b> (<a>))
(define x (make <a>)) (define y (make <a>)) (define k #f)
(define l (vector x 0)) (define r (vector y 42))
(define-method (equal? (x <a>) (y <a>))
  (call/cc (lambda (c) (set! k c) (vector-set! l 1 42) #t)))
(list (equal? x (make <b>)) (equal? (vector x) (vector (make <b>))) (equal? l r))",
		'(#f #f #t)')
	primitive_expect(mut vm, '(vector-set! l 1 11) (k #t)', '(#f #f #f)')
	primitive_expect(mut vm, '(vector-set! l 1 42) (k #t)', '(#f #f #t)')
}
