(define (build n xs) (if (= n 0) xs (build (- n 1) (cons n xs)))) (define (walk n xs acc) (if (= n 0) acc (walk (- n 1) (cdr xs) (+ acc (car xs))))) (define (benchmark seed) (walk (+ 3000 seed) (build (+ 3000 seed) '()) 0))
(define (run-batch count)
  (let loop ((left count) (seed 0))
    (if (= left 0) 4501500
        (if (= (benchmark seed) (if (= seed 0) 4501500 (if (= seed 1) 4504501 (if (= seed 2) 4507503 4510506))))
            (loop (- left 1) (if (= seed 3) 0 (+ seed 1))) #f))))
