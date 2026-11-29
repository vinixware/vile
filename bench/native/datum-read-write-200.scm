(define datum-text "(1 2 (3 4) \"abc\" #(5 6))")
(define (benchmark seed)
 (let loop ((n (+ 200 seed)) (acc 0))
  (if (= n 0) acc
   (let* ((input (open-input-string datum-text)) (datum (read input)) (output (open-output-string)))
    (write datum output)
    (let ((text (get-output-string output)))
     (close-input-port input) (close-output-port output)
     (if (string=? text datum-text) (loop (- n 1) (+ acc (string-length text))) -1))))))
(define (run-batch count)
  (let loop ((left count) (seed 0))
    (if (= left 0) 4800
        (if (= (benchmark seed) (if (= seed 0) 4800 (if (= seed 1) 4824 (if (= seed 2) 4848 4872))))
            (loop (- left 1) (if (= seed 3) 0 (+ seed 1))) #f))))
