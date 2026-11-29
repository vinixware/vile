(define (fib n) (if (< n 2) n (+ (fib (- n 1)) (fib (- n 2))))) (define (benchmark seed) (fib (+ 20 seed)))
(define (run-batch count)
  (let loop ((left count) (seed 0))
    (if (= left 0) 6765
        (if (= (benchmark seed) (if (= seed 0) 6765 (if (= seed 1) 10946 (if (= seed 2) 17711 28657))))
            (loop (- left 1) (if (= seed 3) 0 (+ seed 1))) #f))))
