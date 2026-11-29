module scheme

fn enumeration_syntax_text(mut vm VM, source string) string {
	return write(vm.eval(source) or { panic('${source}: ${err}') }) or { panic(err) }
}

fn test_enumeration_definition_hygiene_preserves_tags_and_generated_private_bindings() {
	mut vm := new()
	assert enumeration_syntax_text(mut vm, '(define-syntax introduce
	 (syntax-rules () ((_ exported)
	  (begin (define-enumeration private (red blue) private-set)
	   (define (exported) (private-set red blue))))))
	 (let ((red 1) (blue 2) (make-enumeration 3) (enum-set-constructor 4)
	       (define-enumeration 5) (private-set 6))
	  (let () (introduce get) (enum-set->list (get))))') == '(red blue)'
	assert enumeration_syntax_text(mut vm, '(introduce public) (enum-set->list (public))') == '(red blue)'
	for name in ['private', 'private-set'] {
		if _ := vm.lookup(name) {
			assert false, name
		}
	}
	assert enumeration_syntax_text(mut vm, '(define-syntax declare
	 (syntax-rules () ((_ type set (member ...))
	  (define-enumeration type (member ...) set))))
	 (define-syntax forward (syntax-rules () ((_ . args) (declare . args))))
	 (let ((red 99) (blue 98)) (forward shade shades (blue red))
	  (list (shade red) (enum-set->list (shades red blue))))') == '(red (blue red))'
}

fn test_enumeration_local_executions_redefinition_and_continuations_keep_distinct_types() {
	mut vm := new()
	enumeration_syntax_text(mut vm, '(define (factory)
	 (define-enumeration color (red blue) colors)
	 (list (colors red) (lambda () (colors blue))))
	 (define first (factory)) (define second (factory))')
	assert enumeration_syntax_text(mut vm, '(enum-set=? (car first) (car second))') == '#t'
	assert enumeration_syntax_text(mut vm, '(enum-set->list (enum-set-union (car first) ((cadr first))))') == '(red blue)'
	if _ := vm.eval('(enum-set-union (car first) (car second))') {
		assert false
	}
	assert enumeration_syntax_text(mut vm, '(define-enumeration same (a b) same-set)
	 (define old (same-set a)) (define old-maker (lambda () (same-set b)))
	 (define-enumeration same (a b) same-set) (define fresh (same-set a))
	 (enum-set=? old fresh)') == '#t'
	assert enumeration_syntax_text(mut vm, '(enum-set->list (enum-set-union old (old-maker)))') == '(a b)'
	if _ := vm.eval('(enum-set-union old fresh)') {
		assert false
	}
	assert enumeration_syntax_text(mut vm, '(define saved #f)
	 (define (capture)
	  (call/cc (lambda (k) (set! saved k) 0))
	  (define-enumeration color (red blue) colors)
	  (colors red))
	 (define first-pass (capture)) (enum-set->list first-pass)') == '(red)'
	// Reentry before the declaration executes it again, using a fresh type.
	vm.define('prior', vm.lookup('first-pass') or { panic(err) }) or { panic(err) }
	vm.call(vm.lookup('saved') or { panic(err) }, [integer(1)]) or { panic(err) }
	assert enumeration_syntax_text(mut vm, '(enum-set=? prior first-pass)') == '#t'
	if _ := vm.eval('(enum-set-union prior first-pass)') {
		assert false
	}
	enumeration_syntax_text(mut vm, '(define saved-after #f)
	 (define (capture-after)
	  (define-enumeration item (a b) items)
	  (call/cc (lambda (k) (set! saved-after k) 0)) (items a))
	 (define after-first (capture-after))')
	vm.define('prior-after', vm.lookup('after-first') or { panic(err) }) or { panic(err) }
	vm.call(vm.lookup('saved-after') or { panic(err) }, [integer(1)]) or { panic(err) }
	assert enumeration_syntax_text(mut vm, '(enum-set->list (enum-set-union prior-after after-first))') == '(a)'
	gc_collect()
	assert enumeration_syntax_text(mut vm, '(enum-set->list ((cadr first)))') == '(blue)'
}

fn test_enumeration_library_import_renaming_and_shadowing_retain_binding_locations() {
	mut vm := new()
	assert enumeration_syntax_text(mut vm, '(define-library (palette)
	 (export color colors make-red)
	 (import (scheme base) (rnrs enums))
	 (begin (define-enumeration color (red blue) colors)
	  (define (make-red) (colors red))))
	 (import (rename (palette) (color shade) (colors shades)))
	 (enum-set->list (enum-set-union (shades blue) (make-red)))') == '(red blue)'
	assert enumeration_syntax_text(mut vm, '(let ((red 77)) (shade red))') == 'red'
	assert enumeration_syntax_text(mut vm, '(import (prefix (vile enums) enum:))
	 (enum:enum-set->list (enum:make-enumeration (list (shade red))))') == '(red)'
	assert enumeration_syntax_text(mut vm, '(define colors +) (colors 20 22)') == '42'
	assert enumeration_syntax_text(mut vm, '(let ((define-enumeration +)) (define-enumeration 20 22))') == '42'
}

fn test_enumeration_vile_frontend_uses_existing_call_and_quoted_tuple_syntax() {
	mut vm := new()
	assert write(vm.eval_alt('define-enumeration(color,(red,blue),colors)\nenum-set->list(colors(blue,red))') or { panic(err) }) or { panic(err) } == '(red blue)'
	assert write(vm.eval_alt("e:=make-enumeration('(red,blue))\nc:=enum-set-constructor(e)\nenum-set->list(c('(blue,)))") or { panic(err) }) or { panic(err) } == '(blue)'
	assert write(vm.eval_alt('color(red)') or { panic(err) }) or { panic(err) } == 'red'
	assert write(vm.eval_alt('define-enumeration(empty,(),empties)\nenum-set->list(empties())') or { panic(err) }) or { panic(err) } == '()'
}
