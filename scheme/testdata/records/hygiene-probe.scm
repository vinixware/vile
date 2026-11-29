(define-syntax public-record
 (syntax-rules () ((_ name) (define-record-type name (fields (mutable v))))))
(public-record public)
(write (public-v (make-public 42))) (newline)
(define-syntax private-reader
 (syntax-rules () ((_ output)
  (begin (define-record-type hidden (fields (mutable x)))
         (define (output n) (hidden-x (make-hidden n)))))))
(private-reader first-reader)
(private-reader second-reader)
(write (list (first-reader 20) (second-reader 22))) (newline)
(define-syntax private-descriptor
 (syntax-rules () ((_ getter)
  (begin (define-record-type hidden (fields x))
         (define (getter) (record-type-descriptor hidden))))))
(private-descriptor first-type)
(private-descriptor second-type)
(write (eq? (first-type) (second-type))) (newline)
