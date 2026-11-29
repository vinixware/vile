(define reverse-input
 (let loop ((n 2003) (xs '())) (if (= n 0) xs (loop (- n 1) (cons n xs)))))
(define (benchmark seed)
 (let loop ((xs (reverse (list-tail reverse-input seed))) (i 1) (acc 0))
  (if (null? xs) acc (loop (cdr xs) (+ i 1) (+ acc (* i (car xs)))))))
(define (run-batch count)
  (let loop ((left count) (seed 0))
    (if (= left 0) 1335334000
        (if (= (benchmark seed) (if (= seed 0) 1341349010 (if (= seed 1) 1341347007 (if (= seed 2) 1341343003 1341337000))))
            (loop (- left 1) (if (= seed 3) 0 (+ seed 1))) #f))))
