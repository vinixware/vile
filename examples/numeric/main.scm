(define-values (s r) (exact-integer-sqrt 12345))
(display (vector s r)) (newline)
(display (call-with-values (lambda () (floor/ -5 2)) vector)) (newline)
(display (vector (finite? 42) (infinite? (string->number "+inf.0")))) (newline)
