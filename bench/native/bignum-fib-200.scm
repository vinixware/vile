(define (benchmark seed)
 (let loop ((n (+ 200 seed)) (a 0) (b 1))
  (if (= n 0) (modulo a 1000000007)
   (loop (- n 1) b (+ a b)))))
(define (run-batch count)
  (let loop ((left count) (seed 0))
    (if (= left 0) 349361645
        (if (= (benchmark seed) (if (= seed 0) 349361645 (if (= seed 1) 529309711 (if (= seed 2) 878671356 407981060))))
            (loop (- left 1) (if (= seed 3) 0 (+ seed 1))) #f))))
