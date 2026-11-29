module scheme

import arena

fn test_plain_configuration_and_callbacks_keep_goops_deferred() {
	mut vm := new()
	assert vm.goops.deferred && !vm.goops.protocols_ready && vm.goops.classes.len == 0
	vm.eval('(define (counter n) (lambda () (set! n (+ n 1)) n)) (define on-key (counter 41))')!
	old := vm.lookup('on-key')!
	assert vm.call(old, [])!.whole() == 42
	vm.eval('(define on-key (counter 100))')!
	assert vm.call(old, [])!.whole() == 43
	assert vm.call(vm.lookup('on-key')!, [])!.whole() == 101
	assert vm.eval('(let* ((v (vector 1)) (at (make-procedure-with-setter vector-ref vector-set!))) (set! (at v 0) 9) (at v 0))')!.whole() == 9
	assert vm.eval_alt('x := 40\nx + 2')!.whole() == 42
	assert vm.goops.deferred && vm.goops.classes.len == 0
}

fn test_first_goops_use_preserves_earlier_core_rebindings_and_pristine_imports() {
	mut vm := new()
	plus := vm.lookup('+')!
	vm.eval('(define + (lambda args 999))')!
	assert vm.goops.deferred
	class_of := vm.lookup('class-of')!
	assert vm.goops.protocols_ready && !vm.goops.deferred
	assert vm.eval('(+ 1 2)')!.whole() == 999
	assert vm.call(plus, [integer(20), integer(22)])!.whole() == 42
	assert vm.call(class_of, [integer(1)])!.tag == .goops_class
	assert vm.lookup_in(vm.report_environment(5)!, '+')! == plus
}

fn test_rebinding_deferred_names_retains_original_standard_values() {
	mut vm := new()
	report := vm.report_environment(5)!
	vm.define('class-of', integer(7))!
	assert vm.lookup('class-of')!.whole() == 7
	original := vm.lookup_in(report, 'class-of')!
	assert vm.call(original, [integer(1)])!.tag == .goops_class
	assert vm.goops.protocols_ready
}

fn test_deferred_bootstrap_ignores_and_preserves_user_syntax_shadowing() {
	mut vm := new()
	vm.eval('(define-syntax cons (syntax-rules () ((_ a b) 73)))')!
	assert vm.goops.deferred
	_ := vm.lookup('class-of')!
	assert vm.eval('(cons 1 2)')!.whole() == 73
	vm.eval('(define-syntax class-of (syntax-rules () ((_ x) 81)))')!
	assert vm.eval('(class-of 1)')!.whole() == 81
}

fn test_deferred_heap_bootstrap_does_not_borrow_a_host_arena() {
	mut vm := new()
	mut temporary := arena.new()
	temporary.push()
	class_of := vm.lookup('class-of')!
	assert temporary.is_current() && !temporary.owns(class_of.pointer())
	assert !temporary.owns(vm.goops.top)
	temporary.pop()
	temporary.free()
	gc_collect()
	assert vm.eval('(class-name (class-of 1))')!.text() == '<integer>'
}

fn test_goops_syntax_and_library_import_initialize_the_full_protocols() {
	mut first := new()
	assert first.eval('(define-class <lazy> () (x #:init-value 7)) (slot-ref (make <lazy>) (quote x))')!.whole() == 7
	assert first.goops.protocols_ready
	mut second := new()
	assert second.eval('(import (vile goops)) (class-name (class-of 1))')!.text() == '<integer>'
	assert second.goops.protocols_ready
}

fn test_deferred_goops_in_an_uncalled_body_and_rebound_fixnum_limits() {
	mut vm := new()
	vm.eval('(define (later) (define-class <late> () (x #:init-value 19)) (slot-ref (make <late>) (quote x)))')!
	assert vm.goops.deferred
	assert vm.call(vm.lookup('later')!, [])!.whole() == 19
	mut other := new()
	assert other.lookup('min-fixnum')!.whole() == exact_min
	assert other.goops.deferred
	other.eval('(set! min-fixnum 7)')!
	assert other.lookup('min-fixnum')!.whole() == 7
	assert other.lookup_in(other.report_environment(5)!, 'min-fixnum')!.whole() == exact_min
}
