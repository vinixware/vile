(define-values (top . rest) (values 1 2 3))
(define simultaneous
  (let ((a 10) (b 20))
    (let-values (((a b) (values b a)) ((c) a))
      (list a b c))))
(define sequential
  (let*-values (((x) 20) ((get) (lambda () x)) ((x y) (values 21 22)))
    (list x y (get))))
(define empty (let-values ((() (values))) 42))
(define collected (let-values ((all (values 4 5))) all))
(define local
  (let ()
    (define (get) (+ a b))
    0
    (define-values (a b) (values 20 22))
    (get)))
(define (sum n acc)
  (if (= n 0) acc
      (let-values (((next total) (values (- n 1) (+ n acc))))
        (sum next total))))
(list top rest simultaneous sequential empty collected local (sum 10000 0))
