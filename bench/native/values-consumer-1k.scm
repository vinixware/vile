(define (benchmark seed)
 (let loop ((n (+ 1000 seed)) (acc 0))
  (if (= n 0) acc
   (loop (- n 1) (+ acc (call-with-values (lambda () (values n (+ n 1))) (lambda (a b) (+ a b))))))))
(define (run-batch count)
  (let loop ((left count) (seed 0))
    (if (= left 0) 1002000
        (if (= (benchmark seed) (if (= seed 0) 1002000 (if (= seed 1) 1004003 (if (= seed 2) 1006008 1008015))))
            (loop (- left 1) (if (= seed 3) 0 (+ seed 1))) #f))))
