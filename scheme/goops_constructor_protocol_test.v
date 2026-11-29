module scheme

fn constructor_protocol_text(mut vm VM, source string) string {
	return write(vm.eval(source) or { panic('${source}: ${err.msg()}') }) or { panic(err) }
}

fn test_goops_constructor_defaults_and_extension_keywords_match_guile() {
	mut vm := new()
	assert constructor_protocol_text(mut vm, '(define empty (make <method>))
 (list (generic-function-name (make <generic>))
       (generic-function-name (make <generic> #:name #f))
       (generic-function-name (make <generic> #:name (quote first) #:name (quote second)))
       (class-name (class-of (make <accessor> #:extension 42)))
       (generic-function-name (make <generic> #:extension 42))
       (method-procedure empty) (method-specializers empty)
       (method-generic-function empty))') == '(cache-miss cache-miss first <accessor> cache-miss #f () #f)'
}

fn test_goops_replaced_methods_keep_metadata_without_stale_class_dependents() {
	mut vm := new()
	assert constructor_protocol_text(mut vm, '(define g (make-generic))
 (define first (make <method> #:specializers (list <integer>) #:procedure (lambda (x) 1)))
 (define second (make <method> #:specializers (list <integer>) #:procedure (lambda (x) 2)))
 (add-method! g first)
 (define before (if (memq first (class-direct-methods <integer>)) #t #f))
 (add-method! g second)
 (list before (eq? (method-generic-function first) g)
       (if (memq first (class-direct-methods <integer>)) #t #f)
       (if (memq second (class-direct-methods <integer>)) #t #f)
       (g 42))') == '(#t #t #f #t 2)'
}

fn test_goops_protocol_constructors_validate_pairs_and_known_callbacks() {
	mut vm := new()
	for source in ['(make <generic> #:name)', '(make <accessor> #:setter)',
		'(make <method> #:procedure)', '(make <generic> (quote name) 1)',
		'(make <accessor> #:setter 42)', '(make <method> #:procedure 42)'] {
		if _ := vm.eval(source) { panic('accepted malformed constructor: ${source}') }
	}
	assert constructor_protocol_text(mut vm, '(generic-function-name (make <generic> #:name (quote valid)))') == 'valid'
}

fn test_goops_constructor_protocols_obey_host_frame_limits_with_typed_failure() {
	mut vm := new_with_options(Options{ max_frames: 0 }) or { panic(err) }
	vm.eval('(define-class <limited> ())
 (define (constructor-depth n)
   (if (= n 0) 0 (+ 1 (constructor-depth (- n 1)))))
 (define-method (initialize (object <limited>) args)
   (constructor-depth 4)
   (next-method))') or { panic(err) }
	vm.options = Options{ ...vm.options, max_frames: 2 }
	if _ := vm.eval('(make <limited>)') {
		panic('constructor protocol bypassed the host frame limit')
	} else {
		assert err is EvalError
		assert err.msg().contains('continuation frame limit exceeded'), err.msg()
	}
	assert vm.active.len == 0
	assert vm.options.max_frames == 2
	assert (vm.eval('42') or { panic(err) }).whole() == 42
}
