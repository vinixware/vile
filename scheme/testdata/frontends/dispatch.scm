(import (scheme base) (vile goops))
(define-class box () (value #:init-keyword #:value #:getter contents))
(define b (make box #:value 42))
(define old-abs abs)
(define-method (abs (arg box)) (contents arg))
(define gf (primitive-generic-generic abs))
(define effective
  (compute-effective-method gf (compute-applicable-methods gf (list b)) (vector box)))
(list (old-abs -7) (old-abs b) (effective b) (class-name (class-of old-abs)))
