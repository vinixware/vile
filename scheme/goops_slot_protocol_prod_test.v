module scheme

fn slot_protocol_expect(mut vm VM, source string, expected string) {
	value := vm.eval(source) or { panic('${source}: ${err}') }
	actual := write(value) or { panic(err) }
	if actual != expected { panic('expected ${expected}, got ${actual}: ${source}') }
}

fn test_goops_slot_init_function_uses_class_and_slot_name() {
	mut vm := new()
	slot_protocol_expect(mut vm, '(define c (let ((offset 40))
 (class () (x #:init-form (+ offset 2)) (y #:init-value 9) (z))))
 (define thunk (slot-init-function c (quote x)))
 (list (thunk) ((slot-init-function c (quote y)))
  (slot-init-function c (quote z))
  (eq? thunk (slot-definition-init-thunk (class-slot-definition c (quote x))))
  (eq? thunk (slot-init-function c (quote x))))', '(42 9 #f #t #t)')
	for source in ['(slot-init-function c (quote absent))', '(slot-init-function c 1)',
		'(slot-init-function c)', '(slot-init-function (class-slot-definition c (quote x)))'] {
		if _ := vm.eval(source) { panic('accepted invalid slot-init-function: ${source}') }
	}
	result := vm.eval_alt('slot-init-function(c, quote(y))()') or { panic(err) }
	if result.whole() != 9 { panic('wrong Vile initializer result') }
}

fn test_goops_raw_slot_getter_does_not_call_checked_unbound_hook() {
	mut vm := new()
	slot_protocol_expect(mut vm, '(define-class c () (s #:allocation #:class))
 (define o (make c)) (define calls 0)
 (define d (class-slot-definition c (quote s)))
 (define raw (slot-ref d (quote slot-ref/raw)))
 (define checked (slot-ref d (quote slot-ref)))
 (define-method (slot-unbound (c <class>) (o <object>) name)
  (set! calls (+ calls 1)) (quote shared))
 (define-method (slot-unbound (c <class>) name)
  (set! calls (+ calls 10)) (quote class))
 (list (eq? raw checked)
  (eq? (raw o) (slot-definition-init-value d)) calls
  (checked o) calls (class-slot-ref c (quote s)) calls)',
		'(#f #t 0 shared 1 class 11)')
}

fn test_goops_raw_and_checked_slot_getter_fields_are_independently_mutable() {
	mut vm := new()
	slot_protocol_expect(mut vm, '(define-class c () (s #:allocation #:class #:init-value 1))
 (define d (class-slot-definition c (quote s)))
 (define checked (slot-ref d (quote slot-ref)))
 (slot-set! d (quote slot-ref/raw) (lambda (o) (if o 90 42)))
 (define raw (slot-ref d (quote slot-ref/raw)))
 (define read (class-slot-ref c (quote s)))
 (slot-set! d (quote slot-ref) (lambda (o) 7))
 (slot-set! d (quote slot-set!) (lambda (o v) (if o 0 (set! read v))))
 (class-slot-set! c (quote s) 9)
 (list read (eq? raw (slot-ref d (quote slot-ref/raw)))
  (checked (make c)) ((slot-ref d (quote slot-ref)) (make c)))', '(9 #t 1 7)')
}

fn test_goops_class_unbound_hook_resumes_the_current_continuation() {
	mut vm := new()
	slot_protocol_expect(mut vm, '(define-class c () (s #:allocation #:class))
 (define saved #f)
 (define-method (slot-unbound (c <class>) name)
  (call/cc (lambda (k) (set! saved k) 41)))
 (+ 1 (class-slot-ref c (quote s)))', '42')
	saved := vm.lookup('saved') or { panic(err) }
	for n in [10, 20] {
		value := vm.call(saved, [integer(n)]) or { panic(err) }
		if value.whole() != n + 1 { panic('class-slot-ref skipped its continuation') }
	}
}

fn test_goops_raw_class_slot_metadata_preserves_permissive_options() {
	mut vm := new()
	slot_protocol_expect(mut vm, '(define c
 (make-class (quote ()) (quote ((x #:init-keyword 3 #:unknown 7)))))
 (define repeated (make-class (quote ()) (quote ((x #:init-form 1 #:init-form 2)))))
 (define-class repeated-allocation ()
  (x #:allocation #:class #:allocation #:instance #:init-value 3))
 (define-class repeated-getter ()
  (x #:allocation #:virtual #:slot-ref (lambda (o) 1) #:slot-ref (lambda (o) 2)
   #:slot-set! (lambda (o v) v)))
 (list (slot-definition-init-keyword (class-slot-definition c (quote x)))
  (get-keyword #:unknown (slot-definition-options (class-slot-definition c (quote x))))
  (slot-definition-init-form (class-slot-definition repeated (quote x)))
  (slot-definition-allocation (class-slot-definition repeated-allocation (quote x)))
  (class-slot-ref repeated-allocation (quote x)) (slot-ref (make repeated-getter) (quote x)))',
		'(3 7 1 #:class 3 1)')
}
