(define a (make-record-type-descriptor 'a #f #f #f #f '#((immutable x))))
(define b (make-record-type-descriptor 'b a #f #f #f '#((immutable y))))
(define cb (record-constructor (make-record-constructor-descriptor b #f
 (lambda (n) (lambda (x y) ((n x) y))))))
(define value (cb 20 22))
(write (list ((record-accessor a 0) value) ((record-accessor b 0) value))) (newline)
