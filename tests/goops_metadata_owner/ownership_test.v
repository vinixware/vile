module main

import arena
import scheme

// Explicit checks keep these ownership regressions active under -prod too.
fn require(ok bool, message string) {
	if !ok { panic(message) }
}

fn invoke(mut vm scheme.VM, name string, args []scheme.Value) !scheme.Value {
	return vm.call(vm.lookup(name)!, args)
}

fn named(name string) scheme.Value {
	return scheme.symbol(name) or { panic(err) }
}

fn same(mut vm scheme.VM, a scheme.Value, b scheme.Value) bool {
	return (invoke(mut vm, 'eq?', [a, b]) or { panic(err) }).is_true()
}

fn field(mut vm scheme.VM, value scheme.Value, name string) scheme.Value {
	return invoke(mut vm, 'slot-ref', [value, named(name)]) or { panic(err) }
}

fn expect(mut vm scheme.VM, source string, expected string) {
	actual := scheme.write(vm.eval(source) or { panic('${source}: ${err}') }) or { panic(err) }
	require(actual == expected, 'expected ${expected}, got ${actual}: ${source}')
}

fn rejected(mut vm scheme.VM, name string, args []scheme.Value) {
	if _ := invoke(mut vm, name, args) {
		panic('${name} accepted metadata mutation across an arena boundary')
	} else {
		require(err.msg().contains('metaobject mutation crosses an arena boundary'), err.msg())
	}
}

fn test_static_accessor_mutation_rejects_borrowed_definition_but_keeps_reads() {
	mut owner := arena.new()
	owner.push()
	mut vm := scheme.new()
	class := vm.lookup('<class>') or { panic(err) }
	definition := invoke(mut vm, 'class-slot-definition', [class, named('name')]) or { panic(err) }
	// Same-owner rebuilding remains supported, including escaped getter aliases.
	old := field(mut vm, definition, 'slot-ref/raw')
	invoke(mut vm, 'compute-get-n-set', [class, definition]) or { panic(err) }
	current := field(mut vm, definition, 'slot-ref/raw')
	checked := field(mut vm, definition, 'slot-ref')
	setter := field(mut vm, definition, 'slot-set!')
	require(!same(mut vm, old, current), 'same-owner protocol must rebuild accessors')
	mut child := arena.new(chunk_size: 4096)
	child.push()
	rejected(mut vm, 'slot-set!', [definition, named('slot-ref/raw'), current])
	rejected(mut vm, 'compute-get-n-set', [class, definition])
	require(same(mut vm, current, field(mut vm, definition, 'slot-ref/raw')), 'rejection replaced getter')
	require(same(mut vm, checked, field(mut vm, definition, 'slot-ref')), 'rejection replaced checked getter')
	require(same(mut vm, setter, field(mut vm, definition, 'slot-set!')), 'rejection replaced setter')
	before := invoke(mut vm, 'class-name', [class]) or { panic(err) }
	require(same(mut vm, vm.call(old, [class]) or { panic(err) }, before), 'older alias stopped reading')
	require(same(mut vm, vm.call(current, [class]) or { panic(err) }, before), 'borrowed getter stopped reading')
	expect(mut vm, '(+ 20 22)', '42')
	child.pop()
	child.free()
	owner.pop()
	owner.free()
}

fn test_effective_definitions_preflight_first_and_later_invalid_targets() {
	for invalid_first in [true, false] {
		mut owner := arena.new()
		owner.push()
		mut vm := scheme.new()
		older := vm.eval('(make <slot> #:name (quote older))') or { panic(err) }
		mut child := arena.new(chunk_size: 4096)
		child.push()
		anchor := vm.eval('(make-class (quote ()) (quote ((x #:init-value 1))))') or { panic(err) }
		valid := invoke(mut vm, 'class-slot-definition', [anchor, named('x')]) or { panic(err) }
		target := vm.eval('(make-class (quote ()) (quote ()))') or { panic(err) }
		definitions := if invalid_first { [older, valid] } else { [valid, older] }
		rejected(mut vm, 'slot-set!', [target, named('slots'), scheme.list(definitions)])
		after := invoke(mut vm, 'class-slots', [target]) or { panic(err) }
		require((after.list_items() or { panic(err) }).len == 0, 'rejection published target slots')
		// This observes the original class backing through the public instance API.
		// Retargeting valid before rejecting a later element would detach it from
		// that backing and make this subsequent metadata update ineffective.
		invoke(mut vm, 'slot-set!', [valid, named('init-value'), scheme.integer(7)]) or { panic(err) }
		object := invoke(mut vm, 'make', [anchor]) or { panic(err) }
		require((field(mut vm, object, 'x').as_integer() or { panic(err) }) == 7, 'rejection retargeted earlier valid definition')
		require(same(mut vm, valid, invoke(mut vm, 'class-slot-definition', [anchor, named('x')]) or { panic(err) }), 'anchor definition changed identity')
		expect(mut vm, '(+ 20 22)', '42')
		child.pop()
		child.free()
		owner.pop()
		owner.free()
	}
}

fn test_same_owner_effective_definition_publication_and_getter_alias() {
	mut owner := arena.new()
	owner.push()
	mut vm := scheme.new()
	expect(mut vm, '(define c (make-class (quote ()) (quote ((x #:init-value 9)))))
 (define d (class-slot-definition c (quote x)))
 (define raw (slot-ref d (quote slot-ref/raw)))
 (slot-set! c (quote slots) (list d))
 (list (eq? d (class-slot-definition c (quote x)))
       (raw (make c)) ((slot-ref d (quote slot-ref/raw)) (make c)))', '(#t 9 9)')
	owner.pop()
	owner.free()
}

fn test_shared_and_inherited_accessor_writes_check_target_but_allow_ancestor_source() {
	mut owner := arena.new()
	owner.push()
	mut vm := scheme.new()
	expect(mut vm, '(define-class base () (s #:allocation #:class #:init-value 11))
 (define-class derived (base))
 (define base-slot (class-slot-definition base (quote s)))
 (define derived-slot (class-slot-definition derived (quote s)))
 (class-slot-set! base (quote s) 23)
 (compute-get-n-set base base-slot)
 (class-slot-set! base (quote s) 31)
 (define-class alias-base () (x #:init-value 13 #:accessor read-x))
 (define-class alias-child (alias-base))
 (define alias-object (make alias-child))
 (read-x alias-object)', '13')
	base := vm.lookup('base') or { panic(err) }
	derived := vm.lookup('derived') or { panic(err) }
	base_slot := vm.lookup('base-slot') or { panic(err) }
	derived_slot := vm.lookup('derived-slot') or { panic(err) }
	base_raw := field(mut vm, base_slot, 'slot-ref/raw')
	derived_raw := field(mut vm, derived_slot, 'slot-ref/raw')
	mut child := arena.new(chunk_size: 4096)
	child.push()
	rejected(mut vm, 'compute-get-n-set', [base, base_slot])
	rejected(mut vm, 'compute-get-n-set', [derived, derived_slot])
	require(same(mut vm, base_raw, field(mut vm, base_slot, 'slot-ref/raw')), 'share rejection replaced getter')
	require(same(mut vm, derived_raw, field(mut vm, derived_slot, 'slot-ref/raw')), 'inherit rejection replaced getter')
	// base now owns a distinct cell holding 31; derived still shares the older
	// cell holding 23. A rejected share/inherit must not reset or rebind either.
	// The new effective definition belongs to child. Its inherited shared cell
	// belongs to owner, which outlives child: only the write target needs guarding.
	expect(mut vm, '(define-class borrowed (base))
 (define from-old (make-class (quote ()) (list base-slot)))
 (list (class-slot-ref base (quote s)) (class-slot-ref derived (quote s))
       (class-slot-ref borrowed (quote s)) (slot-ref (make borrowed) (quote s))
       (read-x alias-object)
       (eq? base-slot (car (class-direct-slots from-old)))
       (class-slot-ref from-old (quote s)))', '(31 23 31 31 13 #t 11)')
	child.pop()
	child.free()
	owner.pop()
	owner.free()
}

fn test_custom_effective_definition_cannot_install_into_older_metadata() {
	mut owner := arena.new()
	owner.push()
	mut vm := scheme.new()
	expect(mut vm, '(define old-slot (make <slot> #:name (quote x) #:init-thunk (lambda () 17)))
 (define-class custom-meta (<class>))
 (define-method (compute-effective-slot-definition (c custom-meta) slot) old-slot)
 (slot-ref old-slot (quote index))', '#f')
	definition := vm.lookup('old-slot') or { panic(err) }
	before_raw := field(mut vm, definition, 'slot-ref/raw')
	mut child := arena.new(chunk_size: 4096)
	child.push()
	if _ := vm.eval('(make-class (quote ()) (quote (x)) #:metaclass custom-meta)') {
		panic('custom protocol installed accessors into an older definition')
	} else {
		require(err.msg().contains('metaobject mutation crosses an arena boundary'), err.msg())
	}
	require(same(mut vm, before_raw, field(mut vm, definition, 'slot-ref/raw')), 'install rejection replaced getter')
	require(!field(mut vm, definition, 'index').is_true(), 'install rejection changed index')
	expect(mut vm, '(+ 20 22)', '42')
	child.pop()
	// The identical protocol is legal in the definition's own mutation domain.
	expect(mut vm, '(define c (make-class (quote ()) (quote (x)) #:metaclass custom-meta))
 (list (eq? old-slot (class-slot-definition c (quote x))) (slot-ref (make c) (quote x)))', '(#t 17)')
	child.free()
	owner.pop()
	owner.free()
}
