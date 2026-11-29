module scheme

import arena

fn accessor_meta_text(mut vm VM, source string) string {
	value := vm.eval(source) or { panic('${source}: ${err.msg()}') }
	return write(value) or { panic(err) }
}

fn test_goops_accessor_identity_introspection_and_method_extension() {
	mut vm := new()
	actual := accessor_meta_text(mut vm, '(import (vile goops) (vile setters))
 (define-class <item> () (x #:init-value 3 #:accessor item-x))
 (define obj (make <item>))
 (define m (make <method> #:specializers (list <integer>) #:procedure (lambda (n) (+ n 2))))
 (add-method! item-x m)
 (define-method (item-x (x <string>)) (string-length x))
 (list (class-name (class-of item-x)) (is-a? item-x <generic-with-setter>)
  (is-a? item-x <generic>) (instance? item-x) (generic-function-name item-x)
  (length (generic-function-methods item-x)) (eq? (method-generic-function m) item-x)
  (item-x 3) (item-x "abc") (item-x obj)
  (set! (item-x obj) 9) (item-x obj))')
	assert actual == '(<accessor> #t #t #t item-x 3 #t 5 3 3 #<unspecified> 9)'
}

fn test_goops_make_accessor_has_independent_generic_setter() {
	mut vm := new()
	actual := accessor_meta_text(mut vm, '(import (vile goops) (vile setters))
 (define a (make-accessor (quote a)))
 (define b (make-accessor))
 (define gm (make <method> #:specializers (list <integer>) #:procedure (lambda (n) (+ n 1))))
 (define sm (make <method> #:specializers (list <integer> <integer>) #:procedure (lambda (n v) (+ n v))))
 (add-method! a gm)
 (add-method! (setter a) sm)
 (list (class-name (class-of a)) (generic-function-name a)
  (a 4) ((setter a) 4 5) (length (generic-function-methods b))
  (eq? (setter a) (setter b)) (eq? (method-generic-function gm) a))')
	assert actual == '(<accessor> a 5 9 0 #f #t)'
}

fn test_goops_make_generic_with_setter_and_accessor_classes() {
	mut vm := new()
	actual := accessor_meta_text(mut vm, '(import (vile goops) (vile setters))
 (define g (make <generic-with-setter> #:name (quote g) #:setter (lambda (x v) v)))
 (define a (make <accessor> #:name (quote a)))
 (add-method! g (make <method> #:specializers (list <integer>) #:procedure (lambda (n) n)))
 (list (class-name (class-of g)) (generic-function-name g) (g 4)
  ((setter g) 1 8) (class-name (class-of a)) (setter a)
  (is-a? a <applicable-struct-with-setter>))')
	assert actual == '(<generic-with-setter> g 4 8 <accessor> #f #t)'
	for source in [
		'(generic-function-methods (make-procedure-with-setter + -))',
		'(make-accessor 1 2)',
		'(make <generic-with-setter> #:setter 3)',
		'(make <accessor> #:setter)',
	] {
		if _ := vm.eval(source) { panic('accepted invalid accessor operation: ${source}') }
	}
	assert accessor_meta_text(mut vm, '(g 5)') == '5'
	// Guile permits extension keywords; malformed pairs and invalid known
	// values still fail above. Unknown well-formed options must not be rejected.
	assert accessor_meta_text(mut vm, '(class-name (class-of (make <accessor> #:unknown 1)))') == '<accessor>'
}

fn test_goops_accessor_metadata_in_vile_and_r7_libraries() {
	mut vm := new()
	actual := accessor_meta_text(mut vm, '(define-library (meta demo)
  (export <item> item-x) (import (scheme base) (vile goops))
  (begin (define-class <item> () (x #:init-value 8 #:accessor item-x))))
 (import (meta demo) (vile goops))
 (list (generic-function-name item-x) (class-name (class-of item-x)))')
	assert actual == '(item-x <accessor>)'
	vm.eval('(define method_class <method>) (define integer_class <integer>)') or { panic(err) }
	value := vm.eval_alt('import((vile,goops))
 a := make-accessor(quote(a))
 add-method!(a, make(method_class, #:specializers, list(integer_class), #:procedure, lambda((n,), n + 1)))
 a(41)') or { panic(err) }
	assert value.whole() == 42
}

fn test_goops_accessor_methods_preserve_next_method_and_shared_slot_identity() {
	mut vm := new()
	actual := accessor_meta_text(mut vm, '(import (vile goops) (vile setters))
 (define-class <base> () (x #:init-value 2 #:accessor ax))
 (define-class <child> (<base>))
 (define-method (ax (x <child>)) (+ 10 (next-method)))
 (define o (make <child>))
 (list (ax o) (set! (ax o) 8) (ax o)
  (eq? (method-generic-function (car (generic-function-methods ax))) ax))')
	assert actual == '(12 #<unspecified> 18 #t)'
}

fn test_goops_accessor_foreign_vm_rejection() {
	mut first := new()
	mut second := new()
	accessor_meta_text(mut first, '(define-class <item> () (x #:init-value 1 #:accessor ax))')
	accessor := first.lookup('ax') or { panic(err) }
	for name in ['generic-function-name', 'generic-function-methods', 'class-of', 'setter', 'instance?'] {
		operation := second.lookup(name) or { panic(err) }
		if _ := second.call(operation, [accessor]) { panic('accepted foreign accessor in ${name}') }
	}
	assert accessor_meta_text(mut first, '(ax (make <item>))') == '1'
}

fn test_goops_accessor_repeated_get_and_set_keep_bounded_arena_usage() {
	mut region := arena.new()
	defer { region.free() }
	region.push()
	// Scheme MOP construction is setup work for this steady-state allocation
	// test. Apply the original six-frame ceiling to every measured invocation.
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 0 }) or { panic(err) }
	accessor_meta_text(mut vm, '(define-class <hot> () (x #:init-value 1 #:accessor ax))
 (define obj (make <hot>))
 (define (loop n) (if (= n 0) (ax obj)
  (begin ((setter ax) obj n) (ax obj) (loop (- n 1)))))')
	vm.options = Options{ ...vm.options, max_frames: 6 }
	proc := vm.lookup('loop') or { panic(err) }
	_ = vm.call(proc, [integer(100)]) or { panic(err) }
	before := region.used()
	result := vm.call(proc, [integer(50000)]) or { panic(err) }
	delta := region.used() - before
	region.pop()
	assert result.whole() == 1
	assert delta <= 65536
}

fn test_accessor_upgrade_failure_does_not_publish_temporary_public_identity() {
	mut owner := arena.new()
	defer { owner.free() }
	owner.push()
	mut vm := new()
	accessor_meta_text(mut vm, '(define-generic ax)
 (define-method (ax (x <integer>)) (+ x 1))')
	generic := vm.lookup('ax') or { panic(err) }
	owner.pop()
	mut temporary := arena.new()
	temporary.push()
	if _ := vm.eval('(define-class <temporary> () (x #:accessor ax))') {
		panic('published accessor across arena boundary')
	}
	temporary.pop()
	temporary.free()
	owner.push()
	data := vm.checked_goops_generic(generic) or { panic(err) }
	assert data.public_value.pointer() == generic.pointer()
	assert accessor_meta_text(mut vm, '(ax 41)') == '42'
	owner.pop()
}
