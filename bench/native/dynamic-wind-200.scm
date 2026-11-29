(define (benchmark seed)
 (let ((state 0))
  (let loop ((n (+ 200 seed)))
   (if (= n 0) state
    (begin
     (dynamic-wind (lambda () (set! state (+ state 1)))
                   (lambda () (set! state (+ state 2)))
                   (lambda () (set! state (+ state 4))))
     (loop (- n 1)))))))
(define (run-batch count)
  (let loop ((left count) (seed 0))
    (if (= left 0) 1400
        (if (= (benchmark seed) (if (= seed 0) 1400 (if (= seed 1) 1407 (if (= seed 2) 1414 1421))))
            (loop (- left 1) (if (= seed 3) 0 (+ seed 1))) #f))))
