module scheme

fn test_goops_mop_initializers_reject_multiple_values_for_every_allocation() {
	mut vm := new()
	vm.eval('(define writes 0)') or { panic(err) }
	for source in [
		'(make (make-class (quote ()) (list (list (quote x) #:init-thunk (lambda () (values 1 2))))))',
		'(make-class (quote ()) (list (list (quote x) #:allocation #:class #:init-thunk (lambda () (values)))))',
		'(make-class (quote ()) (list (list (quote x) #:allocation #:each-subclass #:init-thunk (lambda () (values 1 2)))))',
		'(make (make-class (quote ()) (list (list (quote x) #:allocation #:virtual
    #:init-thunk (lambda () (values 1 2)) #:slot-ref (lambda (o) 0)
    #:slot-set! (lambda (o value) (set! writes (+ writes 1)))))))',
	] {
		if _ := vm.eval(source) {
			panic('accepted multiple initializer values: ${source}')
		} else {
			assert err is EvalError
			assert err.msg().contains('one value')
		}
		assert vm.active.len == 0
	}
	assert (vm.eval('writes') or { panic(err) }).whole() == 0
	assert (vm.eval('(+ 20 22)') or { panic(err) }).whole() == 42
}

fn test_goops_slot_writers_reject_multiple_values_before_storage_or_callbacks() {
	mut vm := new()
	vm.eval('(define writes 0)
 (define-class <box> () (x #:init-value 1 #:accessor ax)
   (shared #:allocation #:class #:init-value 2)
   (per #:allocation #:each-subclass #:init-value 3)
   (virtual #:allocation #:virtual #:slot-ref (lambda (o) 4)
     #:slot-set! (lambda (o value) (set! writes (+ writes 1)))))
 (define object (make <box>))
 (define (ordinary value) (slot-set! object (quote x) value))
 (define (generated value) (set! (ax object) value))
 (define raw (slot-ref (class-slot-definition <box> (quote x)) (quote slot-set!)))
 (define (raw-write value) (raw object value))
 (define (shared value) (class-slot-set! <box> (quote shared) value))
 (define (per value) (slot-set! object (quote per) value))
 (define (virtual value) (slot-set! object (quote virtual) value))
 (define (metadata value) ((setter class-name) <box> value))') or { panic(err) }
	for name in ['ordinary', 'generated', 'raw-write', 'shared', 'per', 'virtual', 'metadata'] {
		writer := vm.lookup(name) or { panic(err) }
		for value in [values([]Value{}), values([integer(8), integer(9)])] {
			if _ := vm.call(writer, [value]) {
				panic('${name} accepted a multiple value')
			} else {
				assert err is EvalError
				assert err.msg().contains('one value')
			}
			assert vm.active.len == 0
		}
	}
	result := vm.eval('(list (ax object) (class-slot-ref <box> (quote shared))
   (slot-ref object (quote per)) writes (class-name <box>))') or { panic(err) }
	assert (write(result) or { panic(err) }) == '(1 2 3 0 <box>)'
	assert (vm.eval('(ordinary 42) (ax object)') or { panic(err) }).whole() == 42
}
