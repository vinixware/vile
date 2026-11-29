module scheme

fn test_imported_callbacks_and_macros_retain_names_after_nested_transform_cleanup() {
	mut vm := new()
	vm.eval('(define-library (temporary imports)
	 (export make-counter get) (import (scheme base))
	 (begin
	  (define (make-counter n) (lambda () (set! n (+ n 1)) n))
	  (define-syntax get (syntax-rules () ((_ p) (p))))))
	 (import (rename (only (prefix (temporary imports) p:) p:make-counter p:get)
	  (p:make-counter make-saved) (p:get invoke-saved)))
	 (define saved (make-saved 40))')!
	callback := vm.lookup('saved')!
	gc_collect()
	assert vm.eval('(invoke-saved saved)')!.whole() == 41
	assert vm.call(callback, [])!.whole() == 42
	vm.eval('(define saved (make-saved 100))')!
	gc_collect()
	assert vm.call(callback, [])!.whole() == 43
	assert vm.eval('(invoke-saved saved)')!.whole() == 101
}

fn test_import_collision_diagnostics_survive_cleanup_and_do_not_poison_later_imports() {
	mut vm := new()
	mut message := ''
	if _ := vm.eval('(import (rename (only (vile base) + -) (+ collision-name) (- collision-name)))') {
		panic('conflicting imports accepted')
	} else {
		message = err.msg()
	}
	gc_collect()
	assert message.contains('conflicting imports for collision-name'), message
	assert vm.eval('(import (rename (only (vile base) +) (+ sum-after-error)))
	 (sum-after-error 20 22)')!.whole() == 42
	assert vm.goops.deferred
}

fn test_many_duplicate_exports_preserve_one_location_and_keep_payloads_alive() {
	mut vm := new()
	vm.eval('(define-library (repeated exports) (export ${'value '.repeat(1024)})
	 (import (only (scheme base) define)) (begin (define value 42)))
	 (import (repeated exports))')!
	first := vm.lookup('value')!
	gc_collect()
	assert first.whole() == 42
	assert vm.eval('(import (rename (repeated exports) (value other-value)))
	 (list value other-value)')!.tag == .pair
	assert vm.lookup('other-value')! == first
	assert vm.eval('(free-identifier=? (syntax value) (syntax other-value))')!.is_true()
}

fn test_report_name_reservation_filters_root_aliases_before_the_first_report() {
	mut vm := new()
	interaction := vm.interaction_environment()!
	vm.import_bindings(interaction, interaction, {'+': 'introduced-alias'})!
	report := vm.report_environment(5)!
	space := vm.environment_space(report)!
	assert space.bindings.len == vm.standard_count
	assert 'introduced-alias' !in space.bindings
	plus := vm.lookup_in(report, '+')!
	assert vm.call(plus, [integer(20), integer(22)])!.whole() == 42
	assert vm.eval('(introduced-alias 20 22)')!.whole() == 42
}
