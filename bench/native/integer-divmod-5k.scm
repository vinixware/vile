(define (benchmark seed)
 (let loop ((n (+ 5000 seed)) (acc 0))
  (if (= n 0) acc
   (loop (- n 1) (+ acc (quotient n 7) (modulo n 7))))))
(define (run-batch count)
  (let loop ((left count) (seed 0))
    (if (= left 0) 1798926
        (if (= (benchmark seed) (if (= seed 0) 1798926 (if (= seed 1) 1799643 (if (= seed 2) 1800361 1801080))))
            (loop (- left 1) (if (= seed 3) 0 (+ seed 1))) #f))))
