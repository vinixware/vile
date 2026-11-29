module scheme

import arena

fn slot_hook_text(mut vm VM, source string) string {
	value := vm.eval(source) or { panic('${source}: ${err.msg()}') }
	return write(value) or { panic(err) }
}

fn test_goops_slot_missing_read_write_bound_and_exists() {
	mut vm := new()
	actual := slot_hook_text(mut vm, '(import (vile goops))
 (define-class <box> () (x #:init-value 1))
 (define obj (make <box>))
 (define calls 0)
 (define-method (slot-missing (c <class>) (o <object>) name)
  (set! calls (+ calls 1))
  (list (eq? c <box>) (eq? o obj) name))
 (define before (list (slot-ref obj (quote absent))
  (slot-set! obj (quote absent) 9)
  (slot-bound? obj (quote absent)) (slot-exists? obj (quote absent)) calls))
 (define-method (slot-missing (c <class>) (o <object>) name value)
  (list name value))
 (list before (slot-set! obj (quote absent) 7) (slot-ref obj (quote x)))')
	assert actual == '(((#t #t absent) (#t #t absent) #t #f 3) (absent 7) 1)'
}

fn test_goops_slot_unbound_instance_shared_accessor_and_class_signatures() {
	mut vm := new()
	actual := slot_hook_text(mut vm, '(import (vile goops))
 (define-class <box> () (x #:accessor box-x) (s #:allocation #:class #:accessor box-s))
 (define obj (make <box>))
 (define-method (slot-unbound (o <object>)) (quote instance))
 (define-method (slot-unbound (c <class>) (o <object>) name) (list (quote shared) name))
 (define-method (slot-unbound (c <class>) name) (list (quote class) name))
 (list (slot-ref obj (quote x)) (box-x obj) (box-s obj)
  (class-slot-ref <box> (quote s)) (slot-bound? obj (quote x)) (slot-bound? obj (quote s)))')
	assert actual == '(instance instance (shared s) (class s) #f #f)'
}

fn test_goops_class_slot_missing_hook_and_non_object_slot_requests() {
	mut vm := new()
	actual := slot_hook_text(mut vm, '(import (vile goops))
 (define-class <box> () (x #:init-value 1))
 (define-method (slot-missing (c <class>) name) (list (class-name c) name))
 (define-method (slot-missing (c <class>) (o <integer>) name) (+ o 1))
 (list (class-slot-ref <box> (quote absent))
  (class-slot-set! <box> (quote absent) 9)
  (class-slot-ref <box> (quote x))
  (slot-ref 41 (quote absent)) (slot-bound? 41 (quote absent))
  (slot-exists? 41 (quote absent)))')
	assert actual == '((<box> absent) (<box> absent) (<box> x) 42 #t #f)'
}

fn test_goops_missing_bound_converts_false_hook_result_to_true() {
	mut vm := new()
	actual := slot_hook_text(mut vm, '(define-class <box> ())
 (define obj (make <box>))
 (define-method (slot-missing (c <class>) (o <object>) name) #f)
 (list (slot-ref obj (quote missing)) (slot-bound? obj (quote missing)))')
	assert actual == '(#f #t)'
}

fn test_goops_slot_hooks_continuation_exit_and_replay() {
	mut vm := new()
	actual := slot_hook_text(mut vm, '(define-class <box> ())
 (define obj (make <box>)) (define saved #f)
 (define-method (slot-missing (c <class>) (o <object>) name)
  (call/cc (lambda (k) (set! saved k) 1)))
 (slot-bound? obj (quote missing))')
	assert actual == '#t'
	saved := vm.lookup('saved') or { panic(err) }
	for _ in 0 .. 3 {
		result := vm.call(saved, [boolean(false)]) or { panic(err) }
		assert result.tag == .boolean && result.is_true()
	}
	actual_exit := slot_hook_text(mut vm, '(define escape #f)
 (define-method (slot-missing (c <class>) (o <object>) name) (escape 42))
 (call/cc (lambda (k) (set! escape k) (slot-ref obj (quote missing)) 0))')
	assert actual_exit == '42'
}

fn test_goops_slot_hooks_defaults_errors_and_recovery() {
	mut vm := new()
	slot_hook_text(mut vm, '(define-class <box> () (x)) (define obj (make <box>))')
	for source in [
		'(slot-ref obj (quote missing))',
		'(slot-ref obj (quote x))',
		'(slot-set! obj (quote missing) 1)',
		'(slot-bound? obj (quote missing))',
		'(slot-ref obj 1)',
		'(slot-bound? obj 1)',
		'(class-slot-ref <box> 1)',
		'(slot-ref)',
		'(class-slot-set! <box> (quote x))',
	] {
		if _ := vm.eval(source) { panic('accepted invalid slot access: ${source}') }
	}
	assert slot_hook_text(mut vm, '(slot-set! obj (quote x) 42) (slot-ref obj (quote x))') == '42'
}

fn test_goops_slot_hooks_r7_library_and_vile_exports() {
	mut vm := new()
	actual := slot_hook_text(mut vm, '(define-library (slots demo)
  (export slot-missing slot-unbound) (import (scheme base) (vile goops)))
 (import (slots demo) (vile goops))
 (define-class <box> () (x)) (define obj (make <box>))
 (define-method (slot-unbound (o <object>)) 42)
 (slot-ref obj (quote x))')
	assert actual == '42'
	value := vm.eval_alt('import((vile,goops))
 slot-ref(obj, quote(x))') or { panic(err) }
	assert value.whole() == 42
}

fn test_goops_slot_hook_unbound_marker_from_host_and_virtual_getter() {
	mut vm := new()
	vm.register('host-unbound', fn (mut _vm VM, _args []Value) !Value {
		return Value{ tag: .uninitialized }
	}) or { panic(err) }
	actual := slot_hook_text(mut vm, '(define-class <box> ()
  (v #:allocation #:virtual #:accessor virtual-value
   #:slot-ref (lambda (o) (host-unbound)) #:slot-set! (lambda (o v) v)))
 (define obj (make <box>))
 (define-method (slot-unbound (c <class>) (o <object>) name) (list (quote unbound) name))
 (define-method (slot-missing (c <class>) (o <object>) name) (host-unbound))
 (list (slot-ref obj (quote v)) (virtual-value obj) (slot-bound? obj (quote v))
  (slot-ref obj (quote missing)) (slot-bound? obj (quote missing)))')
	assert actual == '((unbound v) (unbound v) #f (unbound missing) #f)'
}

fn test_goops_handled_missing_slots_keep_bounded_arena_usage() {
	mut region := arena.new()
	defer { region.free() }
	region.push()
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 0 }) or { panic(err) }
	slot_hook_text(mut vm, '(define-class <box> () (x) (s #:allocation #:class)) (define obj (make <box>))
 (define-method (slot-missing (c <class>) (o <object>) name) 1)
 (define-method (slot-unbound (o <object>)) 1)
 (define-method (slot-unbound (c <class>) name) 1)
 (define (loop n acc) (if (= n 0) acc
  (loop (- n 1) (+ acc (slot-ref obj (quote absent)) (slot-ref obj (quote x)) (class-slot-ref <box> (quote s))))))')
	vm.options = Options{ ...vm.options, max_frames: 8 }
	proc := vm.lookup('loop') or { panic(err) }
	_ = vm.call(proc, [integer(100), integer(0)]) or { panic(err) }
	before := region.used()
	result := vm.call(proc, [integer(50000), integer(0)]) or { panic(err) }
	delta := region.used() - before
	region.pop()
	assert result.whole() == 150000
	assert delta <= 65536
}
