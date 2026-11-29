(define (benchmark seed)
 (call/cc (lambda (done)
  (let loop ((n (+ 1000 seed)) (acc 0))
   (if (= n 0) (done acc) (loop (- n 1) (+ acc n)))))))
(define (run-batch count)
  (let loop ((left count) (seed 0))
    (if (= left 0) 500500
        (if (= (benchmark seed) (if (= seed 0) 500500 (if (= seed 1) 501501 (if (= seed 2) 502503 503506))))
            (loop (- left 1) (if (= seed 3) 0 (+ seed 1))) #f))))
