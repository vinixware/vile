(define (sum-loop n acc) (if (= n 0) acc (sum-loop (- n 1) (+ acc n)))) (define (benchmark seed) (sum-loop (+ 10000 seed) 0))
(define (run-batch count)
  (let loop ((left count) (seed 0))
    (if (= left 0) 50005000
        (if (= (benchmark seed) (if (= seed 0) 50005000 (if (= seed 1) 50015001 (if (= seed 2) 50025003 50035006))))
            (loop (- left 1) (if (= seed 3) 0 (+ seed 1))) #f))))
