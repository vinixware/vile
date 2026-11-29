(define (benchmark seed)
 (let loop ((n (+ 80 seed)) (acc 0))
  (if (= n 0) (modulo (+ (numerator acc) (denominator acc)) 1000000007)
   (loop (- n 1) (+ acc (/ 1 n))))))
(define (run-batch count)
  (let loop ((left count) (seed 0))
    (if (= left 0) 383109393
        (if (= (benchmark seed) (if (= seed 0) 383109393 (if (= seed 1) 711568230 (if (= seed 2) 484132627 533288448))))
            (loop (- left 1) (if (= seed 3) 0 (+ seed 1))) #f))))
