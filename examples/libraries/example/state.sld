(define-library (example state)
  (export next! current)
  (import (scheme base))
  (begin
    (define value 40)
    (define (next!)
      (set! value (+ value 1))
      value)
    (define (current) value)))
