(import (scheme base) (scheme write) (vile syntax-case))

(define-syntax identity
  (lambda (form)
    (syntax-case form ()
      ((_ expression) #'expression))))

(display (identity (+ 20 22)))
(newline)
