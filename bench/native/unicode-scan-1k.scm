(define unicode-input (make-string 1027 #\λ))
(define (benchmark seed)
 (let ((limit (+ 1024 seed)))
 (let loop ((n 0) (acc 0))
  (if (= n limit) acc
   (loop (+ n 1) (+ acc (char->integer (string-ref unicode-input n))))))))
(define (run-batch count)
  (let loop ((left count) (seed 0))
    (if (= left 0) 977920
        (if (= (benchmark seed) (if (= seed 0) 977920 (if (= seed 1) 978875 (if (= seed 2) 979830 980785))))
            (loop (- left 1) (if (= seed 3) 0 (+ seed 1))) #f))))
