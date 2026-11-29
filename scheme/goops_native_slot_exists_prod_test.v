module scheme

import arena

fn native_exists_expect(mut vm VM, source string, expected string) {
	value := vm.eval(source) or { panic(err) }
	actual := write(value) or { panic(err) }
	if actual != expected { panic('expected ${expected}, got ${actual}') }
}

fn test_slot_exists_checks_native_and_ordinary_public_layouts() {
	mut vm := new()
	native_exists_expect(mut vm, '(define c (make-class (quote ()) (quote ((x #:init-value 1)))))
 (define object (make c))
 (define m (make <method> #:specializers (list <integer>) #:procedure (lambda (v) v)))
 (define s (make <slot> #:name (quote value))) (define g (make-generic (quote g)))
 (list (slot-exists? c (quote name)) (slot-exists? c (quote missing))
  (slot-exists? m (quote specializers)) (slot-exists? s (quote name))
  (slot-exists? g (quote methods)) (slot-exists? object (quote x))
  (slot-exists? 42 (quote missing)))', '(#t #f #t #t #t #t #f)')
}

fn test_slot_exists_vile_frontend_checks_generic_and_metaclass_fields() {
	mut vm := new()
	value := vm.eval_alt('g := make-generic(quote(g))
 list(slot-exists?(g, quote(procedure)), slot-exists?(g, quote(extended-by)),
      slot-exists?(g, quote(extends)), slot-exists?(class-of(42), quote(name)),
      slot-exists?(42, quote(name)))') or { panic(err) }
	actual := write(value) or { panic(err) }
	if actual != '(#t #t #f #t #f)' { panic('wrong Vile native slot existence: ${actual}') }
}

fn test_slot_exists_validates_names_and_vm_owners_while_borrowed_values_are_live() {
	mut vm := new()
	predicate := vm.lookup('slot-exists?') or { panic(err) }
	mut child := arena.new()
	child.push()
	method := vm.eval('(make <method> #:specializers (list <integer>) #:procedure (lambda (v) v))') or { panic(err) }
	child.pop()
	name := symbol('specializers') or { panic(err) }
	if !(vm.call(predicate, [method, name]) or { panic(err) }).is_true() {
		panic('native layout could not be read while its borrowed owner was live')
	}
	if _ := vm.call(predicate, [method, integer(0)]) {
		panic('slot-exists? accepted a non-symbol name')
	} else {
		if !err.msg().contains('symbol') { panic(err) }
	}
	mut other := new()
	other_predicate := other.lookup('slot-exists?') or { panic(err) }
	if _ := other.call(other_predicate, [method, name]) {
		panic('slot-exists? accepted another VM native object')
	} else {
		if !err.msg().contains('another VM') { panic(err) }
	}
	child.free()
	native_exists_expect(mut vm, '(slot-exists? <integer> (quote name))', '#t')
}
