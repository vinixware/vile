module scheme

import arena

// V removes assert expressions in -prod builds. Keep setup and checks outside
// assertions so this test exercises the production runtime too.
fn test_goops_production_generic_dispatch_and_tail_calls() {
	mut region := arena.new()
	defer { region.free() }
	region.push()
	mut vm := new()
	vm.eval('(import (vile goops))
 (define-method (sum (n <number>) acc)
  (if (= n 0) acc (sum (- n 1) (+ acc n))))
 (define-method (sum (n <string>) acc) (+ acc (string-length n)))
 (define-method (bounded-non-tail (n <number>))
  (if (= n 0) 0 (+ 1 (bounded-non-tail (- n 1)))))') or { panic(err) }
	// Constrain the actual generic tail calls, rather than one-time MOP class
	// construction. A non-tail generic control proves the limit is active.
	setup_options := vm.options
	limited_options := Options{ ...setup_options, max_frames: 4 }
	vm.options = limited_options
	result := vm.eval('(list (sum 10000 0) (sum "hi" 40))') or { panic(err) }
	actual := write(result) or { panic(err) }
	if actual != '(50005000 42)' { panic('wrong generic result: ${actual}') }
	if vm.options.max_frames != 4 { panic('generic tail check lost its frame limit') }
	if _ := vm.eval('(bounded-non-tail 20)') {
		panic('non-tail generic recursion ignored the four-frame limit')
	} else {
		if err !is EvalError || !err.msg().contains('frame limit') { panic(err) }
	}
	if vm.active.len != 0 { panic('frame rejection retained an evaluator') }
	vm.options = setup_options
	next_result := vm.eval('(define-class <base> ())
 (define-class <child> (<base>))
 (define-method (describe (x <base>)) (list (quote base)))
 (define-method (describe (x <child>)) (cons (quote child) (next-method)))
 (describe (make <child>))') or { panic(err) }
	next_text := write(next_result) or { panic(err) }
	if next_text != '(child base)' { panic('wrong next-method result: ${next_text}') }
	shared_result := vm.eval('(define-class <shared-base> ()
  (x #:allocation #:class #:init-value 1 #:init-keyword #:x))
 (define-class <shared-child> (<shared-base>))
 (define a (make <shared-base>))
 (define b (make <shared-child> #:x 42))
 (list (slot-ref a (quote x)) (slot-ref b (quote x)))') or { panic(err) }
	shared_text := write(shared_result) or { panic(err) }
	if shared_text != '(42 42)' { panic('wrong shared slot result: ${shared_text}') }
	keyword_result := vm.eval('(define-method* (kw (x <number>) #:key (y 2)) (+ x y))
 (define-method* (kw (x <integer>) #:key (y 2)) (+ 1 (next-method)))
 (kw 40 #:y 1)') or { panic(err) }
	if keyword_result.whole() != 42 { panic('wrong keyword method result') }
	region.pop()
	mut temporary := arena.new()
	temporary.push()
	if _ := vm.eval('(define-method (sum (n <number>) acc) 0)') {
		panic('published a method from a temporary arena')
	}
	temporary.pop()
	temporary.free()
	region.push()
	vm.options = limited_options
	replayed := vm.eval('(sum 10000 0)') or { panic(err) }
	if replayed.whole() != 50005000 { panic('temporary method changed the generic') }
	region.pop()
}
