(define (make-adder x) (lambda (y) (+ x y))) (define add7 (make-adder 7)) (define (closure-loop n acc) (if (= n 0) acc (closure-loop (- n 1) (add7 acc)))) (define (benchmark seed) (closure-loop (+ 5000 seed) 0))
(define (run-batch count)
  (let loop ((left count) (seed 0))
    (if (= left 0) 35000
        (if (= (benchmark seed) (if (= seed 0) 35000 (if (= seed 1) 35007 (if (= seed 2) 35014 35021))))
            (loop (- left 1) (if (= seed 3) 0 (+ seed 1))) #f))))
