module scheme

import arena
import reader

fn slot_metadata_text(mut vm VM, source string) string {
	value := vm.eval(source) or { panic('${source}: ${err.msg()}') }
	return write(value) or { panic(err) }
}

fn slot_metadata_expect(actual string, expected string) {
	if actual != expected { panic('expected ${expected}, got ${actual}') }
}

fn test_goops_slot_definitions_identity_inheritance_and_order() {
	mut vm := new()
	actual := slot_metadata_text(mut vm, '(import (vile goops))
 (define-class <a> () (x #:init-value 1) (s #:allocation #:class #:init-value 2))
 (define-class <b> (<a>) (y #:init-form (+ 1 2)))
 (define dx (car (class-direct-slots <a>)))
 (define ax (class-slot-definition <a> (quote x)))
 (define bx (class-slot-definition <b> (quote x)))
 (list (map slot-definition-name (class-direct-slots <b>))
  (map slot-definition-name (class-slots <b>))
  (eq? dx ax) (eq? ax bx) (eq? ax (class-slot-definition <a> (quote x)))
  (eq? dx (car (class-direct-slots <a>)))
  (class-name (class-of ax)) (instance? ax) (is-a? ax <slot>)
  (class-slot-definition <a> (quote missing))
  (slot-definition-init-value bx) (slot-ref (make <b>) (quote y)))')
	slot_metadata_expect(actual, '((y) (x s y) #f #f #t #t <slot> #t #t #f 1 3)')
	inherited := slot_metadata_text(mut vm, '(define-class <c> (<a>) (x #:init-value 9))
  (list (map slot-definition-name (class-slots <c>))
   (slot-definition-init-value (class-slot-definition <c> (quote x)))
   (slot-definition-init-value ax))')
	slot_metadata_expect(inherited, '((x s) 9 1)')
	slot_metadata_expect(slot_metadata_text(mut vm, 'ax'), '#<slot x>')
}

fn test_goops_slot_initializer_forms_thunks_and_lexical_scope() {
	mut vm := new()
	actual := slot_metadata_text(mut vm, '(define hits 0)
 (define <box> (let ((offset 40))
  (define-class <local> ()
   (x #:init-form (begin (set! hits (+ hits 1)) (+ offset hits)))
   (y #:init-value (begin (set! hits (+ hits 10)) (list offset)))) <local>))
 (define x (class-slot-definition <box> (quote x)))
 (define y (class-slot-definition <box> (quote y)))
 (define before hits)
 (define xt (slot-definition-init-thunk x))
 (define yt (slot-init-function <box> (quote y)))
 (list before (slot-definition-init-form x) (xt) hits
  (slot-ref (make <box>) (quote x)) hits
  (eq? xt (slot-init-function <box> (quote x)))
  (eq? (yt) (slot-definition-init-value y))
  (eq? (slot-definition-init-value x) (slot-definition-init-form y)))')
	slot_metadata_expect(actual, '(10 (begin (set! hits (+ hits 1)) (+ offset hits)) 51 11 52 12 #t #t #t)')
}

fn test_goops_slot_options_accessors_allocations_and_defaults() {
	mut vm := new()
	actual := slot_metadata_text(mut vm, '(define-generic read-x) (define-generic write-x)
 (define-class <box> ()
  (x #:init-keyword #:x #:init-value 7 #:getter read-x #:setter write-x #:accessor box-x)
  (s #:allocation #:class) (e #:allocation #:each-subclass)
  (v #:allocation #:virtual #:slot-ref (lambda (o) 1) #:slot-set! (lambda (o v) v)) (z))
 (define x (class-slot-definition <box> (quote x)))
 (define z (class-slot-definition <box> (quote z)))
 (list (eq? (slot-definition-getter x) read-x)
  (eq? (slot-definition-setter x) write-x) (eq? (slot-definition-accessor x) box-x)
  (slot-definition-init-keyword x)
  (map slot-definition-allocation (class-slots <box>))
  (slot-definition-getter z) (slot-definition-setter z) (slot-definition-accessor z)
  (slot-definition-init-keyword z) (slot-definition-init-thunk z)
  (slot-init-function <box> (quote z))
  (car (slot-definition-options x)) (cadr (slot-definition-options x))
  (eq? (slot-definition-options x) (slot-definition-options x)))')
	slot_metadata_expect(actual, '(#t #t #t #:x (#:instance #:class #:each-subclass #:virtual #:instance) #f #f #f #f #f #f #:name x #t)')
}

fn test_goops_slot_options_snapshot_spine_and_keep_initializer_alias() {
	mut vm := new()
	actual := slot_metadata_text(mut vm, '(define data (list 1))
 (define spec (list (quote x) #:init-value data))
 (define c (make-class (list <object>) (list spec)))
 (define d (class-slot-definition c (quote x)))
 (set-car! (cddr spec) 99)
 (set-car! data 42)
 (list (slot-definition-name d) (slot-definition-init-value d)
  ((slot-definition-init-thunk d))
  (eq? (slot-definition-init-value d) data)
  (cadr (memq #:init-value (slot-definition-options d))))')
	slot_metadata_expect(actual, '(x (42) (42) #t (42))')
}

fn test_goops_public_unbound_marker_is_data_and_unbinds_slots() {
	mut vm := new()
	actual := slot_metadata_text(mut vm, '(define-class <box> () (x) (s #:allocation #:class)
  (v #:allocation #:virtual #:slot-ref (lambda (o) marker) #:slot-set! (lambda (o v) v)))
 (define d (class-slot-definition <box> (quote x)))
 (define marker (slot-definition-init-value d))
 (define obj (make <box>))
 (define-method (slot-unbound (o <object>)) (quote instance))
 (define-method (slot-unbound (c <class>) (o <object>) n) n)
 (define-method (slot-unbound (c <class>) n) n)
 (define-method (slot-missing (c <class>) (o <object>) n) marker)
 (slot-set! obj (quote x) marker) (slot-set! obj (quote s) marker)
 (list marker (eq? marker (slot-definition-init-form d))
  (eq? marker (class-name (make-class (quote ()) (quote ()))))
  (slot-bound? obj (quote x)) (slot-ref obj (quote x))
  (slot-bound? obj (quote s)) (slot-ref obj (quote s))
  (class-slot-ref <box> (quote s))
  (slot-bound? obj (quote v)) (slot-ref obj (quote v))
  (slot-bound? obj (quote missing)) (slot-ref obj (quote missing))
  (begin (slot-set! obj (quote x) (list (quote unbound))) (slot-bound? obj (quote x))))')
	slot_metadata_expect(actual, '((unbound) #t #t #f instance #f s s #f v #f missing #t)')
	if _ := vm.eval('(set-car! marker 1)') { panic('mutated public unbound marker') }
}

fn test_goops_slot_definition_errors_and_cyclic_spec_recovery() {
	mut vm := new()
	slot_metadata_text(mut vm, '(define-class <box> () (x))')
	for source in [
		'(class-slots 1)',
		'(class-direct-slots <box> 1)',
		'(class-slot-definition <box> 1)',
		'(slot-init-function <box> (quote absent))',
		'(slot-definition-name <box>)',
		'(slot-definition-options 1)',
		'(slot-definition-init-value)',
		'(slot-definition-init-thunk 1 2)',
		'(make-class (list <object>) (quote ((x #:init-thunk 42))))',
		'(let ((s (list (quote x) #:init-value 1))) (set-cdr! (cddr s) s) (make-class (list <object>) (list s)))',
	] {
		if _ := vm.eval(source) { panic('accepted invalid slot metadata: ${source}') }
	}
	slot_metadata_expect(slot_metadata_text(mut vm, '(slot-definition-name (car (class-slots <box>)))'), 'x')
}

fn test_goops_slot_definition_foreign_vm_rejection() {
	mut first := new()
	mut second := new()
	definition := first.eval('(define-class <box> () (x)) (car (class-slots <box>))') or { panic(err) }
	for name in ['class-of', 'instance?', 'slot-definition-name', 'slot-definition-options',
		'slot-definition-allocation', 'slot-definition-getter', 'slot-definition-setter',
		'slot-definition-accessor', 'slot-definition-init-value', 'slot-definition-init-form',
		'slot-definition-init-thunk', 'slot-definition-init-keyword'] {
		operation := second.lookup(name) or { panic(err) }
		if _ := second.call(operation, [definition]) { panic('accepted foreign slot in ${name}') }
	}
}

fn test_goops_slot_metadata_exports_and_both_frontends() {
	mut vm := new()
	actual := slot_metadata_text(mut vm, '(define-library (meta slots)
  (export c) (import (scheme base) (vile goops))
  (begin (define-class c () (x #:init-value 42))))
 (import (meta slots) (vile goops))
 (slot-definition-init-value (class-slot-definition c (quote x)))')
	slot_metadata_expect(actual, '42')
	result := vm.eval_alt('import((vile,goops))
  slot-definition-init-value(class-slot-definition(c, quote(x)))') or { panic(err) }
	if result.whole() != 42 { panic('unexpected slot result') }
}

fn test_goops_slot_handle_retains_anonymous_class_and_initializer() {
	mut vm := new()
	slot_metadata_text(mut vm, '(define d (let ((v (list 41)))
  (define-class <ephemeral> () (x #:init-form (+ 1 (car v))))
  (class-slot-definition <ephemeral> (quote x))))')
	for _ in 0 .. 100 {
		gc_collect()
		slot_metadata_expect(slot_metadata_text(mut vm, '((slot-definition-init-thunk d))'), '42')
		slot_metadata_expect(slot_metadata_text(mut vm, '(slot-definition-name d)'), 'x')
	}
}

fn test_goops_slot_property_queries_keep_bounded_arena_usage() {
	mut region := arena.new()
	defer { region.free() }
	region.push()
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 0 }) or { panic(err) }
	slot_metadata_text(mut vm, '(define-class <box> () (x #:init-value 42 #:init-keyword #:x))
 (define d (class-slot-definition <box> (quote x)))
 (define (loop n) (if (= n 0) (slot-definition-init-value d)
  (begin (slot-definition-name d) (slot-definition-options d)
   (slot-definition-allocation d) (slot-definition-init-keyword d)
   (slot-definition-init-thunk d) (class-slot-definition <box> (quote x))
   (loop (- n 1)))))')
	vm.options = Options{ ...vm.options, max_frames: 8 }
	proc := vm.lookup('loop') or { panic(err) }
	_ = vm.call(proc, [integer(100)]) or { panic(err) }
	before := region.used()
	result := vm.call(proc, [integer(50000)]) or { panic(err) }
	delta := region.used() - before
	region.pop()
	if result.whole() != 42 { panic('unexpected slot result') }
	if delta > 65536 { panic('slot queries allocated ${delta} arena bytes') }
}

fn test_goops_slot_options_have_separate_direct_effective_and_inherited_spines() {
	mut vm := new()
	actual := slot_metadata_text(mut vm, '(define-class <a> () (x #:init-value (list 1)))
 (define-class <b> (<a>))
 (define d (car (class-direct-slots <a>)))
 (define a (class-slot-definition <a> (quote x)))
 (define b (class-slot-definition <b> (quote x)))
 (define before (list (eq? (slot-definition-options d) (slot-definition-options a))
  (eq? (slot-definition-options a) (slot-definition-options b))
  (eq? (slot-definition-init-thunk a) (slot-definition-init-thunk b))))
 (set-car! (cdr (slot-definition-options a)) (quote changed))
 (list before (cadr (slot-definition-options d)) (cadr (slot-definition-options a))
  (cadr (slot-definition-options b)) (slot-definition-name a)
  (eq? (slot-definition-init-value d) (slot-definition-init-value b)))')
	slot_metadata_expect(actual, '((#f #f #t) x changed x x #t)')
}

fn test_goops_slot_queries_in_borrowed_arena_do_not_publish_temporary_metadata() {
	mut owner := arena.new()
	defer { owner.free() }
	owner.push()
	mut vm := new()
	slot_metadata_text(mut vm, '(define-class <box> () (x #:init-value 42))')
	class := vm.lookup('<box>') or { panic(err) }
	lookup := vm.lookup('class-slot-definition') or { panic(err) }
	name := symbol('x', reader.ReadOptions{}) or { panic(err) }
	property := vm.lookup('slot-definition-init-value') or { panic(err) }
	owner.pop()
	mut temporary := arena.new()
	temporary.push()
	definition := vm.call(lookup, [class, name]) or { panic(err) }
	if !owner.owns(definition.pointer()) || temporary.owns(definition.pointer()) {
		panic('metadata lookup created a temporary slot handle')
	}
	temporary.pop()
	temporary.free()
	owner.push()
	result := vm.call(property, [definition]) or { panic(err) }
	owner.pop()
	if result.whole() != 42 { panic('slot metadata did not survive borrowed arena') }
}

fn test_goops_bootstrap_slot_metadata_and_empty_class_lists() {
	mut vm := new()
	actual := slot_metadata_text(mut vm, '(define d (car (class-direct-slots <applicable-struct>)))
  (define e (car (class-slots <applicable-struct>)))
  (list (class-direct-slots <object>) (class-slots <top>)
   (slot-definition-name d) (slot-definition-name e) (eq? d e)
   (slot-definition-allocation d) (slot-definition-init-keyword d)
   (slot-definition-init-thunk d) (slot-definition-init-value d))')
	slot_metadata_expect(actual, '(() () procedure procedure #f #:instance #:procedure #f (unbound))')
}
