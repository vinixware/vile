(define (benchmark seed)
 (let loop ((n (+ 128 seed)) (s ""))
  (if (= n 0) (+ (string-length s) (char->integer (string-ref s 0)))
   (loop (- n 1) (string-append s "abcdefgh")))))
(define (run-batch count)
  (let loop ((left count) (seed 0))
    (if (= left 0) 1121
        (if (= (benchmark seed) (if (= seed 0) 1121 (if (= seed 1) 1129 (if (= seed 2) 1137 1145))))
            (loop (- left 1) (if (= seed 3) 0 (+ seed 1))) #f))))
