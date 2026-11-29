module scheme

import math

#include "native_vectors_test.h"
fn C.vile_native_test_fault_invoke(voidptr, &C.VileNativeValue, &C.VileNativeHostApi, &C.VileNativeValue)

fn test_native_vector_conversion_preserves_false_nil_unspecified_and_payload_bits() {
	mut vm := new_with_options(Options{max_steps: 0, max_frames: 0})!
	vm.eval('(define (read-value v) (vector-ref v 0))
 (define (write-value v x) (vector-set! v 0 x) (vector-ref v 0))')!
	values := [boolean(false), boolean(true), nil_value(), unspecified(),
		integer(0), integer(exact_min), integer(exact_max), vm.eval('-0.0')!,
		vm.eval('+nan.0')!, vector([integer(42)]), bytevector([u8(42)]),
		vm.eval("'#(42)")!, vm.eval("'#u8(42)")!]
	cell := vector([integer(1)])
	vm.with_native_execution(fn [values, cell] (mut vm VM) !Value {
		for value in values {
			written := vm.call(vm.lookup('write-value')!, [cell, value])!
			read := vm.call(vm.lookup('read-value')!, [cell])!
			for result in [written, read] {
				assert result.tag == value.tag
				if value.tag in [.vector, .bytevector] { assert result.read_only == value.read_only }
				if value.tag == .real {
					assert math.f64_bits(result.floating()) == math.f64_bits(value.floating())
				} else { assert eqv(result, value) }
			}
		}
		hits, deopts := vm.native_execution_stats()
		assert hits == u64(2 * values.len) && deopts == 0
		return unspecified()
	})!
}

fn test_native_vectors_refresh_globals_captures_aliases_and_real_elements() {
	mut vm := new_with_options(Options{max_steps: 0, max_frames: 0})!
	vm.eval('(define scale 2) (define state (vector 1 (vector 2.5)))
 (define (work v) (vector-set! v 0 (+ (vector-ref v 0) scale))
  (vector-set! (vector-ref v 1) 0 (+ (vector-ref (vector-ref v 1) 0) 0.25))
  (+ (vector-ref v 0) (vector-ref (vector-ref v 1) 0)))
 (define (make v) (lambda(n)(vector-set! v 0 n) (vector-ref v 0)))
 (define a (make (vector 0))) (define b (make (vector 0)))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		state := vm.lookup('state')!
		assert vm.call(vm.lookup('work')!, [state])!.floating() == 5.75
		vm.eval('(set! scale 7)')!
		assert vm.call(vm.lookup('work')!, [state])!.floating() == 13.0
		assert vm.call(vm.lookup('a')!, [integer(42)])!.whole() == 42
		assert vm.call(vm.lookup('b')!, [integer(77)])!.whole() == 77
		assert vm.call(vm.lookup('a')!, [integer(13)])!.whole() == 13
		hits, deopts := vm.native_execution_stats()
		assert hits >= 5 && deopts == 0
		return unspecified()
	})!
	assert write(vm.lookup('state')!)! == '#(10 #(3.0))'
}

fn test_native_vectors_return_existing_handles_and_preserve_readonly_children() {
	mut vm := new_with_options(Options{max_steps: 0, max_frames: 0})!
	vm.eval('(define (keep v)(vector-set! v 0 42) v)
 (define (child v)(vector-ref v 0)) (define (size v)(vector-length v))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		v := vector([integer(0)])
		assert vm.call(vm.lookup('keep')!, [v])!.pointer() == v.pointer()
		literal := vm.eval("'#(#(1))")!
		child := vm.call(vm.lookup('child')!, [literal])!
		assert child.read_only && child.pointer() == literal.vector_pointer().items[0].pointer()
		assert vm.call(vm.lookup('size')!, [child])!.whole() == 1
		if _ := vm.call(vm.lookup('keep')!, [child]) { return error('native modified readonly child') }
		assert write(child)! == '#(1)'
		hits, _ := vm.native_execution_stats()
		assert hits >= 3
		return unspecified()
	})!
}

fn test_native_vector_rollback_before_promoted_result_and_late_errors() {
	mut vm := new_with_options(Options{max_steps: 0, max_frames: 0})!
	vm.eval('(define (overflow v) (vector-set! v 0 (+ (vector-ref v 0) 1))
 (vector-set! v 0 (+ (vector-ref v 0) 1)) (+ 9223372036854775807 1))
 (define (bad-index v) (vector-set! v 0 (+ (vector-ref v 0) 1)) (vector-ref v 99))
 (define (bad-write v) (vector-set! v 0 (+ (vector-ref v 0) 1)) (vector-set! v 99 1))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		v := vector([integer(0)])
		assert vm.call(vm.lookup('overflow')!, [v])!.tag == .big_integer
		assert v.vector_pointer().items[0].whole() == 2
		for name in ['bad-index','bad-write'] {
			if _ := vm.call(vm.lookup(name)!, [v]) { return error('invalid vector access accepted') }
		}
		assert v.vector_pointer().items[0].whole() == 4
		_, deopts := vm.native_execution_stats()
		assert deopts >= 3
		return unspecified()
	})!
}

fn test_native_vector_rollback_for_opaque_values_and_private_pair_escape() {
	mut vm := new_with_options(Options{max_steps: 0, max_frames: 0})!
	vm.eval('(define (opaque v) (vector-set! v 0 (+ (vector-ref v 0) 1)) (vector-ref v 1))
 (define (escape v) (vector-set! v 0 (+ (vector-ref v 0) 1)) (cons 7 (quote ())))
 (define (store-pair v) (vector-set! v 0 (+ (vector-ref v 0) 1))
  (vector-set! v 1 (cons 8 (quote ()))) (vector-ref v 0))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		// Text is now a supported borrowed result. A symbol remains opaque to
		// native code and still exercises rollback before VM replay.
		opaque := vm.eval("'retained")!
		v := vector([integer(0),opaque])
		assert vm.call(vm.lookup('opaque')!, [v])!.pointer() == opaque.pointer()
		assert v.vector_pointer().items[0].whole() == 1
		assert write(vm.call(vm.lookup('escape')!, [v])!)! == '(7)'
		assert v.vector_pointer().items[0].whole() == 2
		assert vm.call(vm.lookup('store-pair')!, [v])!.whole() == 3
		assert write(v.vector_pointer().items[1])! == '(8)'
		_, deopts := vm.native_execution_stats()
		assert deopts >= 3
		return unspecified()
	})!
}

fn test_native_vector_journal_deduplicates_writes_and_resets_epoch() {
	mut vm := new_with_options(Options{max_steps: 0, max_frames: 0})!
	vm.eval('(define (repeat v n) (if (= n 0) (vector-ref v 0)
 (begin (vector-set! v 0 (+ (vector-ref v 0) 1)) (repeat v (- n 1)))))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		v := vector([integer(0)])
		assert vm.call(vm.lookup('repeat')!, [v,integer(5000)])!.whole() == 5000
		mut scope := unsafe { &NativeScope(vm.native_execution_scope) }
		scope.vector_epoch = ~u64(0)
		assert vm.call(vm.lookup('repeat')!, [v,integer(2)])!.whole() == 5002
		hits, deopts := vm.native_execution_stats()
		assert hits == 2 && deopts == 0 && scope.vector_epoch == 1
		return unspecified()
	})!
}

fn test_native_vector_journal_capacity_falls_back_after_restoring_all_cells() {
	mut vm := new_with_options(Options{max_steps: 0, max_frames: 0})!
	vm.eval('(define (fill v n) (if (= n 0) (vector-ref v 0)
 (begin (vector-set! v (- n 1) (+ (vector-ref v (- n 1)) 1)) (fill v (- n 1)))))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		v := vector([]Value{len: 1025, init: integer(0)})
		assert vm.call(vm.lookup('fill')!, [v,integer(1025)])!.whole() == 1
		for item in v.vector_pointer().items { assert item.whole() == 1 }
		_, deopts := vm.native_execution_stats()
		assert deopts > 0
		return unspecified()
	})!
}

fn test_native_vector_rollback_survives_private_pair_pool_exhaustion() {
	mut vm := new_with_options(Options{max_steps: 0, max_frames: 0})!
	vm.eval('(define (build n xs) (if (= n 0) (car xs) (build (- n 1) (cons n xs))))
 (define (work v) (vector-set! v 0 (+ (vector-ref v 0) 1)) (build 5000 (quote ())))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		v := vector([integer(0)])
		assert vm.call(vm.lookup('work')!, [v])!.whole() == 1
		assert v.vector_pointer().items[0].whole() == 1
		_, deopts := vm.native_execution_stats()
		assert deopts >= 1
		return unspecified()
	})!
}

// Exercise the actual C stack journal while collecting after the last ordinary
// reference to a nested value is overwritten. The fault entry is a test fixture;
// production vector callbacks never allocate or collect during generated code.
fn native_vector_gc_fault(args &C.VileNativeValue, api &C.VileNativeHostApi, journal &C.VileNativeVectorJournal, out &C.VileNativeValue) {
	mut values := [3]C.VileNativeValue{}
	values[0] = unsafe { args[0] }
	values[1] = C.VileNativeValue{ x: 0, k: 1 }
	values[2] = C.VileNativeValue{ x: 0, k: 1 }
	api.vector(api.context, journal, 2, &values[0], 3, out)
	$if gcboehm ? { gc_collect() }
	unsafe { *out = C.VileNativeValue{ k: 6 } }
}

fn native_vector_gc_container() Value {
	return vector([vector([string_value('alive after rollback')])])
}

fn test_native_vector_journal_keeps_overwritten_payloads_visible_to_collection() {
	v := native_vector_gc_container()
	mut scope := NativeScope{}
	scope.begin_vector_transaction()
	api := C.VileNativeHostApi{context: voidptr(&scope), vector: native_vector_io, finish: native_vector_finish}
	scalar := native_scalar(v)
	assert scalar.k != 0
	mut args := [C.VileNativeValue{x: scalar.x,k: scalar.k}]
	mut out := C.VileNativeValue{}
	unsafe { C.vile_native_test_fault_invoke(voidptr(native_vector_gc_fault), &args[0], &api, &out) }
	assert out.k == 6
	assert write(v)! == '#(#("alive after rollback"))'
}
