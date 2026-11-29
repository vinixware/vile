module scheme

import math

fn native_not_root_enabled(vm &VM, name string) !bool {
	if isnil(vm.native_execution_scope) { return false }
	scope := unsafe { &NativeScope(vm.native_execution_scope) }
	root := vm.lookup(name)!.procedure_pointer().function
	return scope.plans.any(voidptr(it.root) == voidptr(root) && !it.disabled)
}

fn test_native_not_keeps_scheme_truth_for_scalar_and_sequence_handles() {
	mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
	vm.eval('(define(neg x)(not x))')!
	values := [boolean(false),boolean(true),integer(0),integer(-1),integer(exact_min),
		real(0.0),real(-0.0),real(math.f64_from_bits(u64(0x7ff8000000000000))),
		nil_value(),unspecified(),string_value(''),vm.eval('"λ"')!,
		character(`λ`)!,vector([integer(0)]),vm.eval("'#(1)")!,bytevector([u8(0)])]
	vm.with_native_execution(fn [values] (mut vm VM) !Value {
		for i,value in values {
			result := vm.call(vm.lookup('neg')!,[value])!
			assert result.tag == .boolean && result.is_true() == (i == 0)
			assert native_not_root_enabled(vm,'neg')!
		}
		hits,deopts := vm.native_execution_stats()
		assert hits == u64(values.len) && deopts == 0
		return unspecified()
	})!
}

fn test_native_not_opaque_values_and_pair_predicates_keep_vm_fallback() {
	mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
	vm.eval('(define(neg x)(not x))(define(identity x)x)')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		assert vm.call(vm.lookup('neg')!,[boolean(false)])!.is_true()
		for value in [vm.eval("'opaque")!,cons(integer(1),nil_value()),vm.lookup('identity')!,vm.lookup('+')!] {
			assert !vm.call(vm.lookup('neg')!,[value])!.is_true()
		}
		hits,deopts := vm.native_execution_stats()
		assert hits == 1 && deopts == 0
		scope := unsafe { &NativeScope(vm.native_execution_scope) }
		assert scope.pair_nodes_visited == 0
		return unspecified()
	})!
}

fn test_native_not_aliases_and_rebinding_use_actual_operators_in_both_syntaxes() {
	mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
	vm.eval('(define original-not not)(define(alias x)(original-not x))(define(neg x)(not x))')!
	vm.eval_alt('neg_alt := fn(x) { not(x) }')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		for name in ['alias','neg','neg_alt'] {
			assert vm.call(vm.lookup(name)!,[boolean(false)])!.is_true()
			assert native_not_root_enabled(vm,name)!
		}
		vm.eval('(set! not(lambda(x)x))')!
		assert vm.call(vm.lookup('alias')!,[boolean(false)])!.is_true()
		assert !vm.call(vm.lookup('neg')!,[boolean(false)])!.is_true()
		assert vm.call(vm.lookup('neg_alt')!,[integer(71)])!.whole() == 71
		return unspecified()
	})!
}

fn test_native_not_bad_arities_restore_effects_and_match_vm_errors() {
	for bad_call in ['(not)','(not #f #t)'] {
		source := '(define ticks #f)(define work(let((n 0))
 (set! ticks(lambda()n))
 (lambda(v bad)(set! n(+ n 1))(vector-set! v 0(+ 1(vector-ref v 0)))
  (if bad ${bad_call} (not #f)))))'
		mut reference := new_with_options(Options{max_steps: 0,max_frames: 0})!
		reference.eval(source)!
		original := vector([integer(0)])
		assert reference.call(reference.lookup('work')!,[original,boolean(false)])!.is_true()
		mut expected_error := ''
		if _ := reference.call(reference.lookup('work')!,[original,boolean(true)]) {
			assert false
		} else { expected_error = err.msg() }
		assert original.vector_pointer().items[0].whole() == 2
		assert reference.call(reference.lookup('ticks')!,[])!.whole() == 2
		mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
		vm.eval(source)!
		vm.with_native_execution(fn [expected_error] (mut vm VM) !Value {
			value := vector([integer(0)])
			assert vm.call(vm.lookup('work')!,[value,boolean(false)])!.is_true()
			assert native_not_root_enabled(vm,'work')!
			if _ := vm.call(vm.lookup('work')!,[value,boolean(true)]) {
				return error('invalid not arity accepted')
			} else { assert err.msg() == expected_error }
			assert value.vector_pointer().items[0].whole() == 2
			assert vm.call(vm.lookup('ticks')!,[])!.whole() == 2
			_,deopts := vm.native_execution_stats()
			assert deopts >= 1
			return unspecified()
		})!
	}
}

fn test_native_not_preserves_early_recursive_binding_errors() {
	for expression in ['(letrec((x(not x)))x)','(letrec*((x(not x)))x)'] {
		source := '(define(early)${expression})'
		mut reference := new_with_options(Options{max_steps: 0,max_frames: 0})!
		reference.eval(source)!
		mut expected_error := ''
		if _ := reference.call(reference.lookup('early')!,[]) {
			assert false
		} else { expected_error = err.msg() }
		mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
		vm.eval(source)!
		vm.with_native_execution(fn [expected_error] (mut vm VM) !Value {
			if _ := vm.call(vm.lookup('early')!,[]) {
				return error('native not accepted an uninitialized binding')
			} else { assert err.msg() == expected_error }
			return unspecified()
		})!
	}
}
