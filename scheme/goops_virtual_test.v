module scheme

import arena

fn virtual_text(mut vm VM, source string) string {
	value := vm.eval(source) or { panic('${source}: ${err.msg()}') }
	return write(value) or { panic(err) }
}

fn test_goops_virtual_slots_compute_values_without_instance_fields() {
	mut vm := new()
	actual := virtual_text(mut vm, '(import (vile goops))
 (define-class <box> ()
  (real #:init-value 2)
  (double #:allocation #:virtual #:init-keyword #:double
   #:slot-ref (lambda (o) (* 2 (slot-ref o (quote real))))
   #:slot-set! (lambda (o v) (slot-set! o (quote real) (/ v 2)))))
 (define b (make <box> #:double 20))
 (define before (list (slot-ref b (quote real))
  (slot-ref b (quote double)) (slot-bound? b (quote double))))
 (slot-set! b (quote double) 8)
 (list before (slot-ref b (quote real)) (slot-ref b (quote double)))')
	if actual != '((10 20 #t) 4 8)' { panic(actual) }
	class := vm.lookup('<box>') or { panic(err) }
	if class.goops_class_pointer().instance_fields != 1 {
		panic('virtual slot reserved instance storage')
	}
}

fn test_goops_virtual_initializers_use_setter_once_per_instance() {
	mut vm := new()
	actual := virtual_text(mut vm, '(import (vile goops))
 (define calls 0)
 (define-class <base> ()
  (actual #:init-value 1)
  (virtual #:allocation #:virtual #:init-form 7
   #:slot-ref (lambda (o) (slot-ref o (quote actual)))
   #:slot-set! (lambda (o v)
     (set! calls (+ calls 1)) (slot-set! o (quote actual) v))))
 (define-class <child> (<base>))
 (define a (make <base>))
 (define b (make <child>))
 (list calls (slot-ref a (quote virtual)) (slot-ref b (quote virtual)))')
	if actual != '(2 7 7)' { panic(actual) }
}

fn test_goops_virtual_init_value_and_nonvirtual_callback_options() {
	mut vm := new()
	actual := virtual_text(mut vm, '(import (vile goops))
 (define writes 0)
 (define-class <mixed> ()
  (real #:init-value 1 #:slot-ref 3 #:slot-set! 4)
  (computed #:allocation #:virtual #:init-value 8
   #:slot-ref (lambda (o) (* 2 (slot-ref o (quote real))))
   #:slot-set! (lambda (o v)
     (set! writes (+ writes 1))
     (slot-set! o (quote real) (/ v 2)))))
 (define a (make <mixed>))
 (define b (make <mixed>))
 (list writes (slot-ref a (quote computed))
  (slot-ref b (quote real)))')
	if actual != '(2 8 4)' { panic(actual) }
}

fn test_goops_virtual_setter_result_matches_callback_result() {
	mut vm := new()
	actual := virtual_text(mut vm, '(import (vile goops))
 (define-class <result> ()
  (x #:allocation #:virtual
   #:slot-ref (lambda (o) 1)
   #:slot-set! (lambda (o v) (quote callback-result))))
 (slot-set! (make <result>) (quote x) 42)')
	if actual != 'callback-result' { panic(actual) }
}

fn test_goops_virtual_hot_calls_keep_bounded_arena_usage() {
	mut region := arena.new()
	defer { region.free() }
	region.push()
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 0 }) or { panic(err) }
	virtual_text(mut vm, '(import (vile goops))
 (define-class <hot> () (x #:init-value 1)
  (y #:allocation #:virtual
   #:slot-ref (lambda (o) (slot-ref o (quote x)))
   #:slot-set! (lambda (o v) (slot-set! o (quote x) v))))
 (define obj (make <hot>))
 (define (hot-read n acc)
  (if (= n 0) acc (hot-read (- n 1) (+ acc (slot-ref obj (quote y))))))
 (define (hot-write n)
  (if (= n 0) (slot-ref obj (quote x))
   (begin (slot-set! obj (quote y) n) (hot-write (- n 1)))))')
	vm.options = Options{ ...vm.options, max_frames: 4 }
	read_proc := vm.lookup('hot-read') or { panic(err) }
	write_proc := vm.lookup('hot-write') or { panic(err) }
	_ = vm.call(read_proc, [integer(100), integer(0)]) or { panic(err) }
	_ = vm.call(write_proc, [integer(100)]) or { panic(err) }
	before := region.used()
	read_result := vm.call(read_proc, [integer(50000), integer(0)]) or { panic(err) }
	write_result := vm.call(write_proc, [integer(50000)]) or { panic(err) }
	delta := region.used() - before
	region.pop()
	if read_result.whole() != 50000 || write_result.whole() != 1 || delta > 65536 {
		panic('virtual slot calls grew the arena by ${delta} bytes')
	}
}

fn test_goops_virtual_slot_bound_uses_current_machine_and_bounded_arena() {
	mut region := arena.new()
	defer { region.free() }
	region.push()
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 0 }) or { panic(err) }
	virtual_text(mut vm, '(import (vile goops))
 (define-class <bound-hot> () (x #:init-value 1)
  (y #:allocation #:virtual
   #:slot-ref (lambda (o) (slot-ref o (quote x)))
   #:slot-set! (lambda (o v) (slot-set! o (quote x) v))))
 (define bound-object (make <bound-hot>))
 (define (hot-bound n acc)
  (if (= n 0) acc
   (hot-bound (- n 1) (+ acc (if (slot-bound? bound-object (quote y)) 1 0)))))
 (define (tail-bound n)
  (if (= n 0) (slot-bound? bound-object (quote y)) (tail-bound (- n 1))))')
	vm.options = Options{ ...vm.options, max_frames: 6 }
	hot := vm.lookup('hot-bound') or { panic(err) }
	tail := vm.lookup('tail-bound') or { panic(err) }
	_ = vm.call(hot, [integer(100), integer(0)]) or { panic(err) }
	before := region.used()
	result := vm.call(hot, [integer(50000), integer(0)]) or { panic(err) }
	tail_result := vm.call(tail, [integer(50000)]) or { panic(err) }
	delta := region.used() - before
	region.pop()
	if result.whole() != 50000 || tail_result.tag != .boolean || !tail_result.is_true()
		|| delta > 65536 {
		panic('virtual slot-bound? grew the arena by ${delta} bytes')
	}
}

fn test_goops_virtual_slot_bound_continuation_reentry_finishes_bridge() {
	mut vm := new()
	first := virtual_text(mut vm, '(import (vile goops))
 (define saved #f)
 (define-class <bound-reentry> ()
  (x #:allocation #:virtual
   #:slot-ref (lambda (o) (call/cc (lambda (k) (set! saved k) 1)))
   #:slot-set! (lambda (o v) v)))
 (define bound-object (make <bound-reentry>))
 (slot-bound? bound-object (quote x))')
	if first != '#t' { panic(first) }
	saved := vm.lookup('saved') or { panic(err) }
	reentered := vm.call(saved, [integer(2)]) or { panic(err) }
	if reentered.tag != .boolean || !reentered.is_true() {
		panic('virtual slot-bound? continuation skipped its bridge')
	}
}

fn test_goops_virtual_slot_bound_callback_failure_recovers_machine() {
	mut vm := new()
	virtual_text(mut vm, '(import (vile goops))
 (define-class <bound-failure> ()
  (x #:allocation #:virtual
   #:slot-ref (lambda (o) (/ 1 0))
   #:slot-set! (lambda (o v) v)))
 (define bound-object (make <bound-failure>))')
	if _ := vm.eval('(slot-bound? bound-object (quote x))') {
		panic('accepted virtual slot-bound? getter failure')
	}
	if virtual_text(mut vm, '(+ 1 2)') != '3' { panic('VM did not recover after getter failure') }
}

fn test_goops_virtual_slot_direct_make_class_and_vile_frontend() {
	mut vm := new()
	actual := virtual_text(mut vm, '(import (vile goops))
 (define <direct> (make-class (list <object>)
  (list (list (quote x) #:init-value 4)
   (list (quote y) #:allocation #:virtual
    #:slot-ref (lambda (o) (+ 1 (slot-ref o (quote x))))
    #:slot-set! (lambda (o v) (slot-set! o (quote x) (- v 1)))))
  #:name (quote <direct>)))
 (define obj (make <direct>))
 (slot-ref obj (quote y))')
	if actual != '5' { panic(actual) }
	value := vm.eval_alt('slot-set!(obj, quote(y), 12)
 slot-ref(obj, quote(y))') or { panic(err) }
	if value.whole() != 12 { panic('Vile virtual slot failed') }
	bound := vm.eval_alt('slot-bound?(obj, quote(y))') or { panic(err) }
	if bound.tag != .boolean || !bound.is_true() {
		panic('Vile virtual slot-bound? failed')
	}
}

fn test_goops_virtual_procedure_slot_remains_callable() {
	mut vm := new()
	actual := virtual_text(mut vm, '(import (vile goops))
 (define-class <callable> (<applicable-struct>)
  (target #:init-value (lambda (x) (+ x 3)))
  (procedure #:allocation #:virtual
   #:slot-ref (lambda (o) (slot-ref o (quote target)))
   #:slot-set! (lambda (o v) (slot-set! o (quote target) v))))
 (define f (make <callable>))
 (list (f 4) (begin (slot-set! f (quote procedure) (lambda (x) (+ x 5))) (f 4)))')
	if actual != '(7 9)' { panic(actual) }
}

fn test_goops_virtual_callbacks_keep_continuation_and_reentry_semantics() {
	mut vm := new()
	actual := virtual_text(mut vm, '(import (vile goops))
 (define jump #f)
 (define-class <jumping> ()
  (x #:allocation #:virtual
   #:slot-ref (lambda (o) (jump 41))
   #:slot-set! (lambda (o v) (jump v))))
 (define obj (make <jumping>))
 (list (call/cc (lambda (k) (set! jump k)
         (slot-ref obj (quote x)) 0))
  (call/cc (lambda (k) (set! jump k)
         (slot-set! obj (quote x) 42) 0)))')
	if actual != '(41 42)' { panic(actual) }
}

fn test_goops_virtual_slot_rejects_missing_callbacks_and_recovers() {
	mut vm := new()
	virtual_text(mut vm, '(import (vile goops))')
	for source in [
		'(define-class <bad> () (x #:allocation #:virtual))',
		'(define-class <bad> () (x #:allocation #:virtual #:slot-ref (lambda (o) 1)))',
		'(define-class <bad> () (x #:allocation #:virtual #:slot-ref 1 #:slot-set! (lambda (o v) v)))',
		'(define-class <bad> () (x #:allocation #:virtual #:slot-ref (lambda (o) 1) #:slot-set! #f))',
		'(define-class <bad> () (x #:allocation #:virtual #:slot-ref (lambda (o) 1) #:slot-set! 42))',
		'(define-class <bad> () (x #:allocation #:virtual #:slot-ref (begin) #:slot-ref (lambda (o) 2) #:slot-set! (lambda (o v) v)))',
	] {
		if _ := vm.eval(source) { panic('accepted invalid virtual slot: ${source}') }
	}
	if virtual_text(mut vm, '(define-class <good> () (x #:init-value 3))
 (slot-ref (make <good>) (quote x))') != '3' {
		panic('VM did not recover')
	}
}
