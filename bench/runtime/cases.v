module main

struct RuntimeCase {
	name        string
	definitions string
	expected    i64
}

// Identical integer-only source, accepted by Scheme and Blip without a prelude.
fn runtime_cases() []RuntimeCase {
	return [
		RuntimeCase{
			name:        'tail-sum-10k'
			definitions: '(define (sum-loop n acc) (if (= n 0) acc (sum-loop (- n 1) (+ acc n)))) (define (benchmark) (sum-loop 10000 0))'
			expected:    50005000
		},
		RuntimeCase{
			name:        'fib-20'
			definitions: '(define (fib n) (if (< n 2) n (+ (fib (- n 1)) (fib (- n 2))))) (define (benchmark) (fib 20))'
			expected:    6765
		},
		RuntimeCase{
			name:        'closure-5k'
			definitions: '(define (make-adder x) (lambda (y) (+ x y))) (define add7 (make-adder 7)) (define (closure-loop n acc) (if (= n 0) acc (closure-loop (- n 1) (add7 acc)))) (define (benchmark) (closure-loop 5000 0))'
			expected:    35000
		},
		RuntimeCase{
			name:        'list-3k'
			definitions: "(define (build n xs) (if (= n 0) xs (build (- n 1) (cons n xs)))) (define (walk n xs acc) (if (= n 0) acc (walk (- n 1) (cdr xs) (+ acc (car xs))))) (define (benchmark) (walk 3000 (build 3000 '()) 0))"
			expected:    4501500
		},
	]
}
