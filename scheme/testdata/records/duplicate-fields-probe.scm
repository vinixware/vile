(define-record-type (double make-double double?) (fields (immutable x first-x) (immutable x second-x)))
(define r (make-double 20 22))
(write (list (first-x r) (second-x r) (record-type-field-names (record-type-descriptor double)))) (newline)
