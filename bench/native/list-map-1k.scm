(define map-input
 (let loop ((n 1003) (xs '())) (if (= n 0) xs (loop (- n 1) (cons n xs)))))
(define (benchmark seed) (apply + (map (lambda (x) (* x x)) (list-tail map-input seed))))
(define (run-batch count)
  (let loop ((left count) (seed 0))
    (if (= left 0) 333833500
        (if (= (benchmark seed) (if (= seed 0) 336845514 (if (= seed 1) 336845513 (if (= seed 2) 336845509 336845500))))
            (loop (- left 1) (if (= seed 3) 0 (+ seed 1))) #f))))
