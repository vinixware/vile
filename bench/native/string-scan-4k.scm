(define ascii-input (make-string 4099 #\a))
(define (benchmark seed)
 (let ((limit (+ 4096 seed)))
 (let loop ((n 0) (acc 0))
  (if (= n limit) acc
   (loop (+ n 1) (+ acc (char->integer (string-ref ascii-input n))))))))
(define (run-batch count)
  (let loop ((left count) (seed 0))
    (if (= left 0) 397312
        (if (= (benchmark seed) (if (= seed 0) 397312 (if (= seed 1) 397409 (if (= seed 2) 397506 397603))))
            (loop (- left 1) (if (= seed 3) 0 (+ seed 1))) #f))))
