(define-class <bench-item> () (x #:init-keyword #:x))
(define (benchmark seed)
 (let loop ((n (+ 200 seed)) (acc 0))
  (if (= n 0) acc
   (let ((item (make <bench-item> #:x n)))
    (loop (- n 1) (+ acc (slot-ref item 'x)))))))
(define (run-batch count)
  (let loop ((left count) (seed 0))
    (if (= left 0) 20100
        (if (= (benchmark seed) (if (= seed 0) 20100 (if (= seed 1) 20301 (if (= seed 2) 20503 20706))))
            (loop (- left 1) (if (= seed 3) 0 (+ seed 1))) #f))))
