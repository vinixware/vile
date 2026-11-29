(define-syntax pack
  (syntax-rules ::: () ((_ _ x ::: last) (quote ((x :::) last)))))
(define-syntax vector-last
  (syntax-rules () ((_ #(x ... last)) (quote ((x ...) last)))))
(define-syntax dotted
  (syntax-rules () ((_ x ... last . tail) (quote ((x ...) last tail)))))
(define-syntax with-values
  (syntax-rules () ((_ a b) (let-values (((x y) (values a b))) (+ x y)))))
(define-syntax finish
  (syntax-rules () ((_ ignored ... last) last)))
(list (pack ignored 42) (pack ignored a b 42)
      (vector-last #(42)) (vector-last #(a b 42))
      (dotted 1 2 3 . end)
      (let ((x 100) (y 200) (let-values #f))
        (list (with-values 20 22) x y))
      (finish missing (/ 1 0) 42))
