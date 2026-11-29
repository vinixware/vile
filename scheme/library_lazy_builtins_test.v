module scheme

import arena

fn test_only_import_materializes_selected_builtin_locations_and_keeps_goops_deferred() {
	mut vm := new()
	before := vm.globals.len
	assert vm.eval('(import (only (vile base) +)) (+ 20 22)')!.whole() == 42
	assert vm.globals.len == before + 1 && vm.owner.report_slots.len == 1
	assert vm.goops.deferred
	vm.eval('(import (only (vile base) +))')!
	assert vm.globals.len == before + 1 && vm.owner.report_slots.len == 1
	assert vm.goops.deferred
}

fn test_full_builtin_imports_leave_unused_goops_available_without_initializing_it() {
	mut vm := new()
	assert vm.eval('(import (vile base)) (+ 20 22)')!.whole() == 42
	assert vm.goops.deferred && vm.goops.classes.len == 0
	count := vm.globals.len
	vm.eval('(import (vile base))')!
	assert vm.globals.len == count && vm.goops.deferred
	assert vm.eval('(define-class <lazy-import> () (x #:init-value 73))
	 (slot-ref (make <lazy-import>) (quote x))')!.whole() == 73
	assert vm.goops.protocols_ready
	for offset, name in goops_binding_names {
		canonical := vm.goops.deferred_start + offset
		assert vm.globals[canonical].tag != .uninitialized, name
		if imported := vm.owner.report_slots[canonical] {
			assert eqv(vm.globals[canonical], vm.globals[imported]), name
		}
	}
	if _ := vm.eval('(set! allocate-instance #f)') {
		panic('bootstrap lost import protection')
	} else {
		assert err.msg().contains('imported binding allocate-instance'), err.msg()
	}
}

fn test_prefixed_goops_imports_and_reexports_initialize_on_first_value_use() {
	mut vm := new()
	vm.eval('(define-library (lazy object-api)
	 (export type-of integer-class)
	 (import (rename (only (vile goops) class-of <integer>)
	  (class-of type-of) (<integer> integer-class))))
	 (import (prefix (lazy object-api) api:))')!
	assert vm.goops.deferred
	assert vm.eval('(eq? (api:type-of 1) api:integer-class)')!.is_true()
	assert vm.goops.protocols_ready
	report := vm.report_environment(5)!
	assert vm.lookup('api:type-of')! == vm.lookup_in(report, 'class-of')!
	gc_collect()
	assert vm.eval('(eq? (api:type-of 2) api:integer-class)')!.is_true()
}

fn test_root_import_renaming_over_a_goops_name_preserves_the_import_and_pristine_core() {
	mut vm := new()
	vm.eval('(import (rename (only (scheme base) +) (+ class-of)))')!
	assert vm.eval('(class-of 20 22)')!.whole() == 42
	_ := vm.lookup('<top>')!
	assert vm.eval('(class-of 20 22)')!.whole() == 42
	plus := vm.lookup_in(vm.report_environment(5)!, '+')!
	assert vm.call(plus, [integer(20), integer(22)])!.whole() == 42
}

fn test_changed_core_imports_bootstrap_before_replacing_an_original_or_imported_alias() {
	for imported_first in [false, true] {
		mut vm := new()
		if imported_first { vm.eval('(import (only (scheme base) cons))')! }
		vm.eval('(define-library (replacement)
		 (export fake-cons) (import (scheme base))
		 (begin (define (fake-cons a b) 99)))
		 (import (rename (replacement) (fake-cons cons)))')!
		assert vm.eval('(cons 1 2)')!.whole() == 99
		assert vm.eval('(class-name (class-of 1))')!.text() == '<integer>'
		assert vm.eval('(cons 1 2)')!.whole() == 99
		original := vm.lookup_in(vm.report_environment(5)!, 'cons')!
		assert vm.call(original, [integer(20), integer(22)])!.tag == .pair
	}
}

fn test_lazy_imported_goops_preserves_report_identifier_identity_and_borrowed_arena_lifetime() {
	mut vm := new()
	vm.eval('(import (prefix (only (vile goops) class-of) g:))')!
	assert vm.goops.deferred
	report := vm.report_environment(5)!
	first := vm.eval_in('(syntax class-of)', report)!
	second := vm.eval('(syntax g:class-of)')!
	assert free_syntax_identifier_equal(first, second)!
	assert vm.goops.deferred
	mut temporary := arena.new()
	temporary.push()
	class_of := vm.lookup('g:class-of')!
	assert temporary.is_current() && !temporary.owns(class_of.pointer())
	temporary.pop()
	temporary.free()
	gc_collect()
	assert vm.call(class_of, [integer(1)])!.tag == .goops_class
}

fn test_selected_record_and_io_catalogs_keep_pristine_aliases_without_unused_locations() {
	mut vm := new()
	before := vm.owner.report_slots.len
	assert vm.eval('(import (only (rnrs io ports) bytevector->string utf-8-codec make-transcoder))
	 (bytevector->string #u8(65 66) (make-transcoder (utf-8-codec)))')!.text() == 'AB'
	assert vm.owner.report_slots.len == before + 3
	vm.eval('(import (only (rnrs records procedural) make-record-type-descriptor))')!
	assert vm.owner.report_slots.len == before + 4
	assert vm.goops.deferred
}

fn test_compact_catalog_transforms_keep_cross_library_identity_and_failure_atomicity() {
	mut vm := new()
	if _ := vm.eval('(import (rename (only (vile base) +) (+ same))
	 (rename (only (scheme base) -) (- same)))') {
		panic('conflicting builtin locations accepted')
	} else {
		assert err.msg().contains('conflicting imports'), err.msg()
	}
	assert vm.goops.deferred && vm.owner.report_slots.len == 0
	assert vm.eval('(import (rename (only (vile base) +) (+ same))
	 (rename (only (scheme base) +) (+ same))) (same 20 22)')!.whole() == 42
	assert vm.owner.report_slots.len == 1 && vm.goops.deferred
	assert vm.eval_alt('import((vile,base))\nx := 40\nx + 2')!.whole() == 42
	assert vm.goops.deferred
	assert vm.eval_alt('class-name(class-of(1))')!.text() == '<integer>'
}

fn test_selected_builtin_imports_keep_arena_vm_locations_compact() {
	mut region := arena.new()
	region.push()
	mut vm := new()
	before := vm.globals.len
	assert vm.eval('(import (only (vile base) +)) (+ 20 22)')!.whole() == 42
	assert vm.globals.len == before + 1 && vm.owner.report_slots.len == 1
	assert vm.goops.deferred && !vm.goops.protocols_ready
	class_of := vm.lookup('class-of')!
	assert vm.goops.protocols_ready
	assert vm.call(class_of, [integer(1)])!.tag == .goops_class
	assert vm.globals.len == before + 1 && vm.owner.report_slots.len == 1
	region.pop()
	region.free()
}
